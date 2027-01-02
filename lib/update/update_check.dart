// In-app update check: compares the installed version against the latest
// GitHub Release of the JMusic TV repo and picks the APK asset to install.
//
// Pure and network-free at its core: [checkForUpdate] takes an injected
// [UpdateFetcher], so tests and callers can supply their own transport.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../log.dart';
import '../net/proxy.dart';
import 'update_prefs.dart';

/// Public repository the TV builds publish their releases to.
const updateRepo = 'rzbdz/JMusic-TV';

/// Version injected at build time (e.g. `--build-name=r9` or
/// `--dart-define=APP_VERSION=r9`). Flutter passes `--build-name` to Dart as
/// the `FLUTTER_BUILD_NAME` define, so that is the fallback. Empty when the
/// build provided neither.
const buildVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: String.fromEnvironment('FLUTTER_BUILD_NAME'),
);

/// Fallback when no build-time version was injected; mirrors `appVersion` in
/// `lib/version.dart` (the upstream app version).
const fallbackAppVersion = '3.1.2';

/// Installed version: the build-time name when present, otherwise the
/// version in `lib/version.dart`.
String installedVersion() =>
    buildVersion.trim().isNotEmpty ? buildVersion.trim() : fallbackAppVersion;

/// A newer release found on GitHub.
class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.tag,
    required this.apkUrl,
    this.notes = '',
    this.htmlUrl = '',
  });

  /// Normalised version (tag without a leading `v`), e.g. `0.1.5` or `r9`.
  final String version;

  /// The raw release tag, e.g. `v0.1.5`.
  final String tag;

  /// Direct download URL of the APK asset; empty when the release has none.
  final String apkUrl;

  /// Release notes (GitHub release body).
  final String notes;

  /// Release page, opened in the browser when there is no APK to install.
  final String htmlUrl;

  bool get hasApk => apkUrl.isNotEmpty;

  @override
  String toString() => 'UpdateInfo($version, $tag, $apkUrl)';
}

/// Returns the release JSON body, or null when there is no usable release
/// (404, non-200, offline, malformed...). Implementations must not throw for
/// network failures; [checkForUpdate] also catches anyway.
typedef UpdateFetcher = Future<String?> Function(Uri url);

/// The production fetcher: plain HTTPS via [HttpClient], with the system proxy
/// when there is one, sane timeouts, a User-Agent GitHub accepts, and null on
/// any failure (non-200, rate limit, timeout, no network).
Future<String?> fetchLatestRelease(Uri url) async {
  final http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = 'JMusic-TV-UpdateChecker';
  final proxy = systemProxy();
  if (proxy != null) http.findProxy = proxy.findProxy;
  try {
    final req = await http.getUrl(url);
    req.headers.set('Accept', 'application/vnd.github+json');
    final res = await req.close().timeout(const Duration(seconds: 20));
    // 403/429: GitHub rate limit (60 unauthenticated requests per hour).
    // 404: the repo has no releases yet. Any other non-200: give up quietly.
    if (res.statusCode != 200) {
      await res.drain<void>();
      AppLog.write('W', 'update: release check HTTP ${res.statusCode}');
      return null;
    }
    return await res
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 20));
  } catch (e) {
    AppLog.write('W', 'update: release check failed: $e');
    return null;
  } finally {
    http.close(force: true);
  }
}

/// Numeric segments of a version string.
///
/// Both `x.y.z` and the TV's `rN` tags are understood, so a release tagged
/// `v0.1.10` beats `v0.1.9`, `1.2` beats `1.1.9`, and `r9` beats `r7`.
/// Missing segments count as 0; a leading `v`/`V` and suffixes after `-`/`+`
/// are ignored. A segment with no digits counts as 0; digits inside a segment
/// are taken (`r9` → 9).
List<int> versionParts(String v) {
  var s = v.trim();
  if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
  s = s.split(RegExp(r'[-+]')).first;
  final out = <int>[];
  for (final raw in s.split('.')) {
    final m = RegExp(r'\d+').firstMatch(raw);
    out.add(m == null ? 0 : (int.tryParse(m.group(0)!) ?? 0));
  }
  return out;
}

/// Whether [a] is strictly newer than [b].
///
/// `v0.1.10` > `v0.1.9`, `1.2` > `1.1.9`, `r9` > `r7`, `v2` > `v1.9.9`.
/// Equal versions (with or without a `v`) are not newer.
bool isNewerVersion(String a, String b) => compareVersionStrings(a, b) > 0;

/// Three-way comparison behind [isNewerVersion]: >0 when [a] is newer, 0 when
/// equal, <0 when older.
///
/// Semver-style pre-release ordering on top of the numeric comparison:
/// `1.0.0-rc.2` > `1.0.0-rc.1`, `1.0.0-rc.10` > `1.0.0-rc.9` (numeric
/// identifiers compare numerically), and a final release beats any
/// pre-release of the same version (`1.0.0` > `1.0.0-rc.10`). Build metadata
/// (`+7`) is ignored. Legacy TV tags (`r9`, `r10`) still compare numerically
/// among themselves and sort below `1.0.0-rc.1` (they are pre-1.0 builds).
int compareVersionStrings(String a, String b) {
  final x = _compareParts(a), y = _compareParts(b);
  final n = x.length > y.length ? x.length : y.length;
  for (var i = 0; i < n; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  final pa = _preRelease(a), pb = _preRelease(b);
  if (pa.isEmpty && pb.isEmpty) return 0;
  if (pa.isEmpty) return 1;
  if (pb.isEmpty) return -1;
  final m = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < m; i++) {
    if (i >= pa.length) return -1;
    if (i >= pb.length) return 1;
    final ia = pa[i], ib = pb[i];
    final na = int.tryParse(ia), nb = int.tryParse(ib);
    if (na != null && nb != null) {
      if (na != nb) return na - nb;
    } else if (na != null) {
      return -1; // numeric identifiers sort before alphanumeric ones
    } else if (nb != null) {
      return 1;
    } else {
      final c = ia.compareTo(ib);
      if (c != 0) return c;
    }
  }
  return 0;
}

/// Legacy TV iteration tag (`r9`, `vr10`): mapped to `0.N` for comparison so
/// every `1.x` version (including `1.0.0-rc.1`) is newer than it.
bool _isLegacyR(String v) {
  var s = v.trim();
  if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
  return RegExp(r'^r\d+$').hasMatch(s);
}

List<int> _compareParts(String v) =>
    _isLegacyR(v) ? [0, ...versionParts(v)] : versionParts(v);

/// Pre-release identifiers of [v]: the part after the first `-` (before any
/// `+` build metadata), split on `.`; empty for a final release or `rN`.
List<String> _preRelease(String v) {
  var s = v.trim();
  if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
  s = s.split('+').first;
  final i = s.indexOf('-');
  if (i < 0) return const [];
  final rest = s.substring(i + 1).trim();
  if (rest.isEmpty) return const [];
  return rest.split('.').where((p) => p.isNotEmpty).toList();
}

/// Picks the APK asset from a release's `assets` list: an asset named
/// `app-release.apk` first, otherwise the first `.apk` (case-insensitive).
String pickApkUrl(List<dynamic>? assets) {
  if (assets == null) return '';
  String urlOf(Object? a) =>
      a is Map ? '${a['browser_download_url'] ?? ''}'.trim() : '';
  for (final a in assets) {
    if (a is Map && '${a['name'] ?? ''}'.toLowerCase() == 'app-release.apk') {
      final u = urlOf(a);
      if (u.isNotEmpty) return u;
    }
  }
  for (final a in assets) {
    if (a is Map && '${a['name'] ?? ''}'.toLowerCase().endsWith('.apk')) {
      final u = urlOf(a);
      if (u.isNotEmpty) return u;
    }
  }
  return '';
}

/// Parses a GitHub "latest release" JSON payload. Returns null when the body
/// is not a release object or carries no tag; a release without an APK still
/// parses (with [UpdateInfo.apkUrl] empty) so the UI can open [htmlUrl].
UpdateInfo? parseRelease(String body) {
  Object? j;
  try {
    j = jsonDecode(body);
  } catch (_) {
    return null;
  }
  if (j is! Map) return null;
  final tag = '${j['tag_name'] ?? ''}'.trim();
  if (tag.isEmpty) return null;
  final version = tag.startsWith('v') || tag.startsWith('V')
      ? tag.substring(1)
      : tag;
  return UpdateInfo(
    version: version,
    tag: tag,
    apkUrl: pickApkUrl(j['assets'] as List?),
    notes: '${j['body'] ?? ''}',
    htmlUrl: '${j['html_url'] ?? ''}',
  );
}

/// Checks GitHub for a release newer than [currentVersion].
///
/// Returns null when up to date, when the repo has no release, when the
/// network fails, on rate limit or on any malformed response: callers never
/// need a try/catch around this.
Future<UpdateInfo?> checkForUpdate({
  required String currentVersion,
  String repo = updateRepo,
  UpdateFetcher fetcher = fetchLatestRelease,
}) async {
  if (currentVersion.trim().isEmpty) return null;
  final url = Uri.https('api.github.com', '/repos/$repo/releases/latest');
  try {
    final body = await fetcher(url);
    if (body == null || body.isEmpty) return null;
    final info = parseRelease(body);
    if (info == null) return null;
    if (!isNewerVersion(info.version, currentVersion)) return null;
    // Without an APK the release is still worth surfacing (opens htmlUrl),
    // but a release with neither an installable file nor a page is noise.
    if (!info.hasApk && info.htmlUrl.isEmpty) return null;
    return info;
  } catch (e) {
    AppLog.write('W', 'update: check failed: $e');
    return null;
  }
}

/// Convenience for [checkForUpdate] against the installed version.
Future<UpdateInfo?> checkInstalledVersionForUpdate({
  String? currentVersion,
  String repo = updateRepo,
  UpdateFetcher fetcher = fetchLatestRelease,
}) => checkForUpdate(
  currentVersion: currentVersion ?? installedVersion(),
  repo: repo,
  fetcher: fetcher,
);

/// The auto-check preference, re-exported so callers only need this file.
bool readAutoCheckUpdate(String supportDir) => readAutoCheck(supportDir);

/// Persists the auto-check preference, re-exported so callers only need this file.
Future<void> writeAutoCheckUpdate(String supportDir, bool value) =>
    writeAutoCheck(supportDir, value);

/// File name of the updater's own preference file under the support dir.
const updatePrefsFile = updatePrefsFileName;
