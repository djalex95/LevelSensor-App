import 'package:crypto/crypto.dart';

import '../../core/github_releases.dart';
import 'local_images.dart';
import 'protocol.dart';

String? checkedSensorImage(
  List<int> data,
  String name, {
  FirmwareAsset? asset,
  required bool recovery,
  int? variant,
  String? current,
}) {
  final m = RegExp(
    r'^Fuellstandsensor_v(\d+\.\d+\.\d+(?:-rc\.[1-9]\d*)?)_hwv(1000|1001|1003)\.(bin|lsrc)$',
  ).firstMatch(name);
  if (m == null) return null;
  final version = m[1]!;
  if (!recovery &&
      (variant != int.parse(m[2]!) || current == null || current.isEmpty)) {
    return null;
  }
  if (asset != null) {
    if (!asset.enabled ||
        asset.assetName != name ||
        asset.version != version ||
        !asset.url.startsWith(
          'https://github.com/djalex95/LevelsensorV1/releases/download/v$version/',
        )) {
      return null;
    }
    try {
      asset.verify(data);
    } on FormatException {
      return null;
    }
  } else {
    final pinned = localImages[name];
    if (pinned == null ||
        data.length != pinned.$1 ||
        sha256.convert(data).toString() != pinned.$2) {
      return null;
    }
  }
  if ((recovery || supportsSensorFieldPin(current)) &&
      !supportsSensorFieldPin(version)) {
    return null;
  }
  if (!String.fromCharCodes(data).contains(version) ||
      !sensorUpdateKeepsPinFormat(recovery ? '2.3.1' : current, data)) {
    return null;
  }
  return version;
}
