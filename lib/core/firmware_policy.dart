import 'github_releases.dart';

// Exact device, current version, target and binary. Do not infer storage
// compatibility from semver, a successful upgrade or a bootloader accepting data.
typedef Rollback = ({String hardware, String from, String to, String digest});

const approvedRollbacks = <Rollback>{};

bool isRollback(String? current, String target) =>
    current != null && isNewerVersion(current, target);

List<FirmwareAsset> firmwareChoices(
  Iterable<FirmwareAsset> candidates,
  String hardware,
  String? current, {
  Set<Rollback> approved = approvedRollbacks,
}) {
  final enabled = candidates.where((a) => a.enabled);
  if (current == null || current.isEmpty || current == '0.0.0') {
    // Recovery has no reliable source version. Never list historical builds.
    final stable = enabled.where((a) => !a.preview);
    final latest = stable.firstOrNull?.version;
    return stable.where((a) => a.version == latest).toList();
  }
  if (!RegExp(r'^\d+\.\d+\.\d+(?:-rc\.[1-9]\d*|-dev)?$').hasMatch(current)) {
    return [];
  }
  return enabled.where((a) {
    if (!isRollback(current, a.version)) return true;
    final hash = a.digest;
    if (hash == null || !RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(hash)) {
      return false;
    }
    return approved.contains((
      hardware: hardware,
      from: current,
      to: a.version,
      digest: hash,
    ));
  }).toList();
}

List<FirmwareAsset> sensorChoices(
  List<FirmwareAsset> assets,
  int? variant,
  String? current,
) {
  if (variant == null) return [];
  return firmwareChoices(
    assetsForVariant(assets, variant),
    'levelsense/$variant',
    current,
  );
}
