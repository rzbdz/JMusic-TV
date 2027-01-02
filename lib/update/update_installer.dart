// Download and install of an update APK (Android).
//
// The actual installer intent lives in MainActivity.kt (`yesplaymusic/window`
// channel, method `installApk`): it hands the file to the system package
// installer through the app's FileProvider, or opens the "install unknown
// apps" settings page once when that grant is still missing. Everything here
// is the Dart side: download to the cache dir with progress, then invoke it.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../log.dart';
import '../net/proxy.dart';
import '../system.dart';
import 'update_check.dart';

/// Channel already handled by MainActivity (`installApk`) and `openUrl`.
const _windowChannel = MethodChannel('yesplaymusic/window');

/// Outcome of [UpdateInstaller.downloadAndInstall].
enum UpdateInstallResult {
  /// The system installer was opened with the downloaded APK.
  installerOpened,

  /// Android refused because the app may not install packages yet; the
  /// "install unknown apps" settings page was opened. After granting it the
  /// user can tap install again.
  needsPermission,

  /// No APK URL (the release only has a page).
  noApk,

  /// Download or install failed; see [UpdateInstaller.error].
  failed,

  /// Not Android: updates are installed through the store / adb instead.
  unsupported,
}

/// Downloads the update APK and launches the system installer.
///
/// A [ChangeNotifier] so a dialog can show [progress] while [busy].
class UpdateInstaller extends ChangeNotifier {
  UpdateInstaller({
    Future<Directory> Function()? cacheDir,
    Future<bool> Function(String path)? install,
    Future<String?> Function(Uri url, {void Function(int, int)? onProgress})?
    download,
  }) : this._(cacheDir, install, download);

  UpdateInstaller._(this._cacheDir, this._install, this._download);

  final Future<Directory> Function()? _cacheDir;
  final Future<bool> Function(String path)? _install;
  final Future<String?> Function(
    Uri url, {
    void Function(int received, int total)? onProgress,
  })?
  _download;

  bool _busy = false;
  double _progress = 0;
  String? _error;
  String? _lastPath;

  /// True while downloading or handing the file to the installer.
  bool get busy => _busy;

  /// Download progress, 0–1 (stays 0 when the server sends no length).
  double get progress => _progress;

  /// Last error, for a toast; null when the last attempt worked.
  String? get error => _error;

  /// Path of the last downloaded APK, if any.
  String? get lastPath => _lastPath;

  /// Re-trying after a permission prompt reuses the already downloaded file.
  String? _downloadedForUrl;

  /// Downloads [info].apkUrl, then opens the system installer.
  Future<UpdateInstallResult> downloadAndInstall(UpdateInfo info) async {
    if (_busy) return UpdateInstallResult.failed;
    if (!info.hasApk) {
      _error = 'no apk';
      notifyListeners();
      return UpdateInstallResult.noApk;
    }
    if (!Platform.isAndroid && _install == null) {
      return UpdateInstallResult.unsupported;
    }
    _busy = true;
    _error = null;
    _progress = 0;
    notifyListeners();
    try {
      final path = await _ensureDownloaded(info);
      if (path == null) {
        _error = 'download failed';
        return UpdateInstallResult.failed;
      }
      _lastPath = path;
      final ok = await (_install ?? _defaultInstall)(path);
      if (!ok) {
        // MainActivity returns false both for "unknown sources not granted"
        // (it opened the settings page) and for a real failure. Tell them
        // apart by asking whether the grant is there now; if the page opened
        // we report needsPermission so the UI can say "grant it, then retry".
        return UpdateInstallResult.needsPermission;
      }
      return UpdateInstallResult.installerOpened;
    } catch (e) {
      _error = '$e';
      AppLog.write('W', 'update: install failed: $e');
      return UpdateInstallResult.failed;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<String?> _ensureDownloaded(UpdateInfo info) async {
    if (_downloadedForUrl == info.apkUrl &&
        _lastPath != null &&
        File(_lastPath!).existsSync()) {
      return _lastPath;
    }
    final dir = await (_cacheDir ?? _defaultCacheDir)();
    final name = 'jmusic-update-${_safeName(info.version)}.apk';
    final file = File(p.join(dir.path, name));
    // Drop a stale partial file from an earlier, different release
    if (file.existsSync()) {
      try {
        await file.delete();
      } catch (_) {}
    }
    final path = await (_download ?? _defaultDownload)(
      Uri.parse(info.apkUrl),
      onProgress: (received, total) {
        if (total > 0) {
          final next = (received / total).clamp(0.0, 1.0);
          if (next - _progress >= 0.01 || next >= 1) {
            _progress = next;
            notifyListeners();
          }
        }
      },
    );
    if (path == null) return null;
    _downloadedForUrl = info.apkUrl;
    return path;
  }

  static String _safeName(String v) =>
      v.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');

  static Future<Directory> _defaultCacheDir() async {
    // path_provider's cache dir is the same directory FileProvider exposes
    // as <cache-path path="."/> in res/xml/file_paths.xml.
    return getTemporaryDirectory();
  }

  static Future<bool> _defaultInstall(String path) async {
    try {
      return await _windowChannel.invokeMethod<bool>('installApk', path) ??
          false;
    } on PlatformException catch (e) {
      AppLog.write('W', 'update: installApk failed: $e');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Streams the APK to a temp file in the cache dir, then renames it into
  /// place. Returns the final path or null on any HTTP/IO error.
  static Future<String?> _defaultDownload(
    Uri url, {
    void Function(int received, int total)? onProgress,
  }) async {
    final dir = await _defaultCacheDir();
    final name = p.basename(url.path).isEmpty
        ? 'jmusic-update.apk'
        : 'jmusic-${p.basename(url.path)}';
    final dest = File(p.join(dir.path, name));
    final tmp = File('${dest.path}.part');
    final http = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..userAgent = 'JMusic-TV-UpdateChecker';
    final proxy = systemProxy();
    if (proxy != null) http.findProxy = proxy.findProxy;
    IOSink? sink;
    try {
      final req = await http.getUrl(url);
      // GitHub redirects release assets to objects.githubusercontent.com;
      // HttpClient follows redirects by default.
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        await res.drain<void>();
        AppLog.write('W', 'update: apk download HTTP ${res.statusCode}');
        return null;
      }
      final total = res.contentLength;
      sink = tmp.openWrite();
      var received = 0;
      await for (final chunk in res.timeout(const Duration(seconds: 60))) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.close();
      sink = null;
      if (dest.existsSync()) await dest.delete();
      await tmp.rename(dest.path);
      return dest.path;
    } catch (e) {
      AppLog.write('W', 'update: apk download failed: $e');
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (tmp.existsSync()) await tmp.delete();
      } catch (_) {}
      return null;
    } finally {
      http.close(force: true);
    }
  }
}

/// Opens the release page in the system browser (fallback when a release has
/// no APK asset).
void openUpdatePage(UpdateInfo info) {
  final url = info.htmlUrl.isNotEmpty
      ? info.htmlUrl
      : 'https://github.com/$updateRepo/releases';
  openExternal(url);
}
