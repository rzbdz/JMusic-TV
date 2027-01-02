// Download/install orchestration tests: no network, no platform channel.
// Injects a fake downloader (writes bytes into a temp dir) and a fake
// installer so the state machine can be exercised on any host.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/update/update_check.dart';
import 'package:yesplaymusic/update/update_installer.dart';

const _info = UpdateInfo(
  version: '0.1.6',
  tag: 'v0.1.6',
  apkUrl: 'https://example.com/app-release.apk',
  htmlUrl: 'https://github.com/rzbdz/JMusic-TV/releases/tag/v0.1.6',
);

void main() {
  late Directory cache;
  setUp(() => cache = Directory.systemTemp.createTempSync('update_installer_'));
  tearDown(() {
    try {
      cache.deleteSync(recursive: true);
    } catch (_) {}
  });

  UpdateInstaller make({
    int downloads = 1,
    bool installOk = true,
    List<int>? progress,
  }) {
    var n = 0;
    return UpdateInstaller(
      cacheDir: () async => cache,
      download: (url, {onProgress}) async {
        n++;
        final f = File(p.join(cache.path, 'jmusic-${_info.version}.apk'));
        await f.writeAsBytes(List.filled(100, 7));
        onProgress?.call(100, 100);
        progress?.add(n);
        return f.path;
      },
      install: (path) async => installOk,
    );
  }

  test('downloads once, then opens the installer', () async {
    final progress = <int>[];
    String? installedPath;
    final inst = UpdateInstaller(
      cacheDir: () async => cache,
      download: (url, {onProgress}) async {
        expect(url.toString(), _info.apkUrl);
        final f = File(p.join(cache.path, 'a.apk'));
        await f.writeAsBytes([1, 2, 3]);
        onProgress?.call(50, 100);
        onProgress?.call(100, 100);
        progress.add(1);
        return f.path;
      },
      install: (path) async {
        installedPath = path;
        return true;
      },
    );
    final r = await inst.downloadAndInstall(_info);
    expect(r, UpdateInstallResult.installerOpened);
    expect(progress, [1]);
    expect(installedPath, isNotNull);
    expect(inst.progress, 1.0);
    expect(inst.busy, isFalse);
    expect(inst.error, isNull);
  });

  test('installer returning false reports needsPermission', () async {
    final inst = make(installOk: false);
    expect(
      await inst.downloadAndInstall(_info),
      UpdateInstallResult.needsPermission,
    );
  });

  test(
    'a failed download reports failed and never calls the installer',
    () async {
      var called = false;
      final inst = UpdateInstaller(
        cacheDir: () async => cache,
        download: (url, {onProgress}) async => null,
        install: (path) async {
          called = true;
          return true;
        },
      );
      expect(await inst.downloadAndInstall(_info), UpdateInstallResult.failed);
      expect(called, isFalse);
      expect(inst.error, isNotNull);
    },
  );

  test('no APK URL is reported without downloading', () async {
    const noApk = UpdateInfo(version: '1.0', tag: 'v1.0', apkUrl: '');
    final inst = make();
    expect(await inst.downloadAndInstall(noApk), UpdateInstallResult.noApk);
  });

  test('reuses an already downloaded APK on retry (e.g. after the permission page)', () async {
    var downloads = 0;
    final inst = UpdateInstaller(
      cacheDir: () async => cache,
      download: (url, {onProgress}) async {
        downloads++;
        final f = File(p.join(cache.path, 'a.apk'));
        await f.writeAsBytes([1]);
        return f.path;
      },
      install: (path) async => false,
    );
    expect(
      await inst.downloadAndInstall(_info),
      UpdateInstallResult.needsPermission,
    );
    expect(
      await inst.downloadAndInstall(_info),
      UpdateInstallResult.needsPermission,
    );
    expect(downloads, 1);
  });
}
