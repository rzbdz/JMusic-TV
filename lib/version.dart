/// Upstream JMusic version, same as version in pubspec.yaml (checked by
/// test/version_test.dart).
const upstreamVersion = '3.1.2';

/// Version injected by TV builds (`--dart-define=APP_VERSION=v1.0.0`).
/// Flutter also passes `--build-name` as `FLUTTER_BUILD_NAME`.
const buildVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: String.fromEnvironment('FLUTTER_BUILD_NAME'),
);

/// The version shown across the app (About card, logs, MCP): the injected
/// build version when present, otherwise the upstream version.
const appVersion = buildVersion != '' ? buildVersion : upstreamVersion;

/// Host version reported to plugins for their `minAppVersion` checks: the
/// upstream JMusic version line (3.x). Plugin manifests target JMusic /
/// YesPlayMusic, not the TV build's own `v1.0.0` release line, so the two
/// version lines are kept separate on purpose.
const pluginHostVersion = upstreamVersion;

/// Normalised installed version without a leading `v` (e.g. `1.0.0`), used
/// against GitHub Release tags (e.g. `v1.0.0`).
String get installedAppVersion =>
    appVersion.startsWith('v') || appVersion.startsWith('V')
    ? appVersion.substring(1)
    : appVersion;

/// Human label for the about card, e.g. `v1.0.0`.
String get appVersionLabel =>
    appVersion.startsWith('v') || appVersion.startsWith('V')
    ? appVersion
    : 'v$appVersion';

/// Compares two x.y.z versions: positive if a is newer than b, 0 if equal, negative if older.
/// Missing segments count as 0; suffixes like -beta are ignored.
int compareVersions(String a, String b) {
  List<int> parts(String v) => [
    for (final s
        in v
            .trim()
            .replaceFirst(RegExp(r'^v'), '')
            .split(RegExp(r'[-+]'))
            .first
            .split('.'))
      int.tryParse(s) ?? 0,
  ];
  final x = parts(a), y = parts(b);
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}
