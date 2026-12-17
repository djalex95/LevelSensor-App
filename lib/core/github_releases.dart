import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../ui/dev_mode.dart';

/// App-wide settings. Installation always needs explicit confirmation.
class FirmwareChannels {
  static bool _stable = true;
  static bool _preview = false;
  static bool get preview => DevMode.on && _preview;
  static set preview(bool value) => _preview = value;
  static bool get stable => !preview || _stable;
  static set stable(bool value) => _stable = value;
  static bool automatic = true;

  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    preview = prefs.getBool('fw.preview') ?? false;
    stable = !_preview || (prefs.getBool('fw.stable') ?? true);
    automatic = prefs.getBool('fw.automatic') ?? true;
  }

  static Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('fw.stable', _stable);
    await prefs.setBool('fw.preview', _preview);
    await prefs.setBool('fw.automatic', automatic);
  }
}

/// Timeouts für die GitHub-Zugriffe: ohne sie hängt der (nicht schließbare)
/// Ladedialog bei zäher Verbindung beliebig lange.
const Duration _apiTimeout = Duration(seconds: 15);
const Duration _downloadTimeout = Duration(seconds: 120);

/// true, wenn Version [a] neuer ist als [b] (semantischer Vergleich x.y.z).
/// Tolerant gegenüber Suffixen wie "-dev": je Segment zählen die führenden
/// Ziffern ("1.2.4-dev" == 1.2.4).
bool isNewerVersion(String a, String b) {
  int seg(String s) {
    final m = RegExp(r'^\d+').firstMatch(s.trim());
    return m != null ? int.parse(m.group(0)!) : 0;
  }

  final pa = a.split('.').map(seg).toList();
  final pb = b.split('.').map(seg).toList();
  for (var i = 0; i < 3; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x > y;
  }
  final rc = RegExp(r'-rc\.([1-9]\d*)$');
  final left = rc.firstMatch(a);
  final right = rc.firstMatch(b);
  if (right == null) return false;
  return left == null || int.parse(left[1]!) > int.parse(right[1]!);
}

/// Eine herunterladbare Firmware-Datei (.bin) aus einem GitHub-Release.
class FirmwareAsset {
  final bool preview;
  bool get enabled =>
      preview == version.contains('-rc.') &&
      (preview ? FirmwareChannels.preview : FirmwareChannels.stable);

  final String version; // z. B. "1.2.0" (aus Tag/Dateiname extrahiert)
  final String releaseName; // Anzeigename bzw. Tag des Releases
  final String assetName; // Dateiname der .bin
  final String url; // direkter Download-Link
  final int size; // Bytes
  final DateTime? published;
  final int? hwVariant; // aus "_hwv1003" im Dateinamen; null = Release
  // der V1-Linie (bis v1.2.9), deren Dateinamen keine Kennung tragen

  final String? digest;
  void verify(List<int> bytes) {
    if (size != bytes.length || digest != 'sha256:${sha256.convert(bytes)}') {
      throw const FormatException('Dateigröße oder SHA-256 des Release-Pakets stimmt nicht.');
    }
  }

  FirmwareAsset({
    this.digest,
    this.preview = false,
    required this.version,
    required this.releaseName,
    required this.assetName,
    required this.url,
    required this.size,
    this.published,
    this.hwVariant,
  });

  /// Kurze Anzeige, z. B. "V 1.2.0".
  String get label => preview ? 'Testversion $version' : 'V $version';
}

/// Newest first within the chosen hardware and channel. Stable wins over
/// every RC of the same version, regardless of repository listing order.
int compareFirmwareAssets(FirmwareAsset a, FirmwareAsset b) {
  if (isNewerVersion(a.version, b.version)) return -1;
  if (isNewerVersion(b.version, a.version)) return 1;
  if (a.preview != b.preview) return a.preview ? 1 : -1;
  return 0;
}

/// Hardware-Variante aus einem Asset-Dateinamen, z. B.
/// "Fuellstandsensor_v1.2.10_hwv1003.bin" -> 1003. null, wenn der Name
/// keine hwv-Kennung traegt (Releases der V1-Linie bis v1.2.9).
int? hwvFromAssetName(String name) {
  final m = RegExp(r'hwv(\d+)', caseSensitive: false).firstMatch(name);
  return m == null ? null : int.tryParse(m.group(1)!);
}

/// Filtert Release-Assets auf die zum Sensor passende Hardware-Variante.
///
/// Regeln:
/// - Asset MIT hwv-Kennung: nur anbieten, wenn sie exakt der vom Sensor
///   gemeldeten Variante entspricht.
/// - Asset OHNE Kennung (V1-Linie bis v1.2.9): nur fuer Sensoren der
///   Variante 1000 oder ohne HWV-Meldung (alte V1-Firmware) anbieten.
///
/// So bekommt ein Sensor nie eine Firmware der falschen Variante
/// angeboten - bei 1001 gegen 1003 fiele die nicht als Fehler auf,
/// sondern nur als zehnfach falscher Fuellstand.
List<FirmwareAsset> assetsForVariant(
    List<FirmwareAsset> assets, int? sensorHwVariant) {
  final legacySensor = sensorHwVariant == null || sensorHwVariant == 1000;
  final matching = assets
      .where((a) =>
          a.hwVariant == null ? legacySensor : a.hwVariant == sensorHwVariant)
      .toList();
  return matching..sort(compareFirmwareAssets);
}

/// Liest die Releases eines öffentlichen GitHub-Repos und liefert deren
/// .bin-Assets. Ohne Token (Rate-Limit 60/h pro IP – für den Zweck genug).
class GithubReleases {
  final String owner;
  final String repo;

  const GithubReleases(this.owner, this.repo);

  Future<List<FirmwareAsset>> fetchBinAssets({bool refresh=false}) => fetchAssets('.bin',refresh:refresh);

  /// Wie [fetchBinAssets], für Dateien mit der Endung [extension]
  /// (z. B. '.ldimg'), neueste Releases zuerst.
  static final _cache = <String, (DateTime, String?, List<dynamic>)>{};
  static final _inFlight = <String, Future<List<dynamic>>>{};
  Future<List<FirmwareAsset>> fetchAssets(String extension, {bool refresh=false}) async {
    final key = '$owner/$repo';
    final cached = _cache[key];
    if (!refresh && cached != null &&
        DateTime.now().difference(cached.$1) < const Duration(minutes: 15)) {
      return parseAssets(cached.$3, extension);
    }
    final data = await (_inFlight[key] ??= _fetch(key).whenComplete(() { _inFlight.remove(key); }));
    return parseAssets(data, extension);
  }

  Future<List<dynamic>> _fetch(String key) async {
    final cached = _cache[key];
    final uri = Uri.parse(
        'https://api.github.com/repos/$owner/$repo/releases?per_page=100');
    final resp = await http.get(uri, headers: {
      'Accept': 'application/vnd.github+json',
      if (cached?.$2 != null) 'If-None-Match': cached!.$2!,
    }).timeout(_apiTimeout);
    if (resp.statusCode == 304 && cached != null) {
      _cache[key] = (DateTime.now(), cached.$2, cached.$3);
      return cached.$3;
    }
    if (resp.statusCode != 200) throw Exception('GitHub-API HTTP ${resp.statusCode}');
    final data = jsonDecode(resp.body) as List<dynamic>;
    _cache[key] = (DateTime.now(), resp.headers['etag'], data);
    return data;
  }

  static List<FirmwareAsset> parseAssets(List<dynamic> data, String extension) {
    final verRe = RegExp(r'\d+\.\d+\.\d+(?:-rc\.[1-9]\d*)?');
    final result = <FirmwareAsset>[];
    for (final rel in data) {
      if (rel['draft'] == true) continue;
      final tag = rel['tag_name'] as String? ?? '';
      final rc = RegExp(r'^v(\d+\.\d+\.\d+-rc\.[1-9]\d*)$').firstMatch(tag);
      // Titles may mention an older RC. The release tag identifies the build.
      final stableTag = RegExp(r'^v?(\d+\.\d+\.\d+)$').firstMatch(tag);
      final preview = rel['prerelease'] == true;
      if (!preview && tag.contains('-rc.')) continue;
      if (preview != (rc != null) ||
          (preview ? !FirmwareChannels.preview : !FirmwareChannels.stable)) {
        continue;
      }
      final relName = (rel['name'] as String?)?.trim().isNotEmpty == true
          ? rel['name'] as String
          : (rel['tag_name'] as String? ?? '');
      final published = DateTime.tryParse(rel['published_at'] as String? ?? '');
      final assets = (rel['assets'] as List<dynamic>?) ?? const [];
      for (final a in assets) {
        final name = a['name'] as String? ?? '';
        if (preview && extension == '.bin') {
          final sensor = RegExp(
                  r'^Fuellstandsensor_v(\d+\.\d+\.\d+-rc\.[1-9]\d*)_hwv(\d{4})\.lsrc$')
              .firstMatch(name);
          if (sensor == null || sensor[1] != rc![1]) continue;
        } else if (!name.toLowerCase().endsWith(extension) ||
            (!preview && name.contains('-rc.'))) {
          continue;
        }
        {
          final version = rc?[1] ??
              stableTag?[1] ??
              verRe.firstMatch(name)?.group(0) ??
              verRe.firstMatch(relName)?.group(0) ??
              relName;
          if (extension == '.bin' && stableTag != null) {
            final fileVersion = RegExp(r'^Fuellstandsensor_v(\d+\.\d+\.\d+)_hwv').firstMatch(name);
            if (fileVersion != null && fileVersion[1] != version) continue;
          }
          if (!RegExp(r'^\d+\.\d+\.\d+(?:-rc\.[1-9]\d*)?$').hasMatch(version) ||
              preview != version.contains('-rc.')) {
            continue;
          }
          result.add(FirmwareAsset(
            digest: a['digest'] as String?,
            preview: preview,
            version: version,
            releaseName: relName,
            assetName: name,
            url: a['browser_download_url'] as String? ?? '',
            size: (a['size'] as num?)?.toInt() ?? 0,
            published: published,
            hwVariant: hwvFromAssetName(name),
          ));
        }
      }
    }
    result.sort(compareFirmwareAssets);
    return result;
  }

  /// Lädt eine Datei herunter (folgt Weiterleitungen des CDN).
  static Future<Uint8List> download(String url) async {
    final resp = await http.get(Uri.parse(url)).timeout(_downloadTimeout);
    if (resp.statusCode != 200) {
      throw Exception('Download HTTP ${resp.statusCode}');
    }
    return resp.bodyBytes;
  }
}

/// Info über die neueste App-Version (APK) im GitHub-Release.
class AppUpdateInfo {
  final String version; // z. B. "1.3.5"
  final String apkUrl;
  final int size;
  const AppUpdateInfo(
      {required this.version, required this.apkUrl, required this.size});
}

/// Fragt das neueste Release des App-Repos ab und liefert dessen APK.
class GithubAppUpdate {
  final String owner;
  final String repo;

  const GithubAppUpdate(this.owner, this.repo);

  Future<AppUpdateInfo?> fetchLatest() async {
    final uri =
        Uri.parse('https://api.github.com/repos/$owner/$repo/releases/latest');
    final resp = await http.get(uri, headers: {
      'Accept': 'application/vnd.github+json',
    }).timeout(_apiTimeout);
    if (resp.statusCode != 200) return null;
    final rel = jsonDecode(resp.body) as Map<String, dynamic>;
    final tag = (rel['tag_name'] as String?) ?? (rel['name'] as String?) ?? '';
    final ver = RegExp(r'\d+\.\d+\.\d+').firstMatch(tag)?.group(0) ?? tag;
    final assets = (rel['assets'] as List<dynamic>?) ?? const [];
    for (final a in assets) {
      final name = (a['name'] as String?) ?? '';
      if (name.toLowerCase().endsWith('.apk')) {
        return AppUpdateInfo(
          version: ver,
          apkUrl: a['browser_download_url'] as String? ?? '',
          size: (a['size'] as num?)?.toInt() ?? 0,
        );
      }
    }
    return null;
  }
}
