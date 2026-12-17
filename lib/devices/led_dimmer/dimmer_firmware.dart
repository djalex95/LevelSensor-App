import '../../core/github_releases.dart';

// GitHub liefert beide Varianten im selben Release und in beliebiger Reihenfolge.
final _imageName = RegExp(
    r'^LED_Dimmer_(?:hw061_)?app_v(\d+\.\d+\.\d+(?:-rc\.[1-9]\d*)?)(-dev)?\.ldimg$',
    caseSensitive: false);

bool isDimmerDebugName(String name) =>
    RegExp(r'[-_](dev|debug)\.ldimg$', caseSensitive: false).hasMatch(name);

/// Unbekannte Dateinamen nicht als reguläre Updates anbieten. Releases sind
/// immer die erste Wahl, auch wenn GitHub das Debug-Image zuerst liefert.
List<FirmwareAsset> dimmerFirmwareOptions(Iterable<FirmwareAsset> assets,
    {required bool developer, bool hw061 = false}) {
  final releases = <FirmwareAsset>[];
  final debug = <FirmwareAsset>[];
  for (final asset in assets) {
    final match = _imageName.firstMatch(asset.assetName);
    if (match == null || match[1] != asset.version || asset.preview != asset.version.contains('-rc.')) continue;
    if (asset.assetName.toLowerCase().contains('_hw061_') != hw061) continue;
    if (match[2] == null) {
      releases.add(asset);
    } else if (developer) {
      debug.add(asset);
    }
  }
  return [...releases, ...debug];
}
