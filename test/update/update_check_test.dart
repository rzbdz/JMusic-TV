import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/update/update_check.dart';
import 'package:yesplaymusic/update/update_prefs.dart';

/// A release payload shaped like GitHub's `/releases/latest` response.
String releaseJson({
  String tag = 'v0.1.5',
  List<Map<String, Object?>>? assets,
  String body = 'Release notes',
  String htmlUrl = 'https://github.com/rzbdz/JMusic-TV/releases/tag/v0.1.5',
}) => releaseJsonRaw(tag: tag, assets: assets, body: body, htmlUrl: htmlUrl);

String releaseJsonRaw({
  String tag = 'v0.1.5',
  List<Map<String, Object?>>? assets,
  String body = 'Release notes',
  String htmlUrl = 'https://github.com/rzbdz/JMusic-TV/releases/tag/v0.1.5',
}) {
  final a =
      assets ??
      [
        {
          'name': 'app-release.apk',
          'browser_download_url': 'https://github.com/rzbdz/JMusic-TV/releases/download/v0.1.5/app-release.apk',
        },
      ];
  final assetStr = a
      .map(
        (x) =>
            '{"name": "${x['name']}", "browser_download_url": "${x['browser_download_url']}"}',
      )
      .join(', ');
  return '{"tag_name": "$tag", "body": "$body", "html_url": "$htmlUrl", "assets": [$assetStr]}';
}

void main() {
  group('version comparison', () {
    test('v0.1.10 is newer than v0.1.9 (numeric, not lexical)', () {
      expect(isNewerVersion('v0.1.10', 'v0.1.9'), isTrue);
      expect(isNewerVersion('0.1.10', '0.1.9'), isTrue);
      expect(isNewerVersion('v0.1.9', 'v0.1.10'), isFalse);
    });

    test('1.2 is newer than 1.1.9 (missing segments count as 0)', () {
      expect(isNewerVersion('1.2', '1.1.9'), isTrue);
      expect(isNewerVersion('v1.2', '1.1.9'), isTrue);
    });

    test('rN TV tags compare numerically', () {
      expect(isNewerVersion('r9', 'r7'), isTrue);
      expect(isNewerVersion('r10', 'r9'), isTrue);
      expect(isNewerVersion('r7', 'r9'), isFalse);
      expect(isNewerVersion('vr9', 'r7'), isTrue);
    });

    test('equal versions are not newer, with or without a v', () {
      expect(isNewerVersion('1.2.3', '1.2.3'), isFalse);
      expect(isNewerVersion('v1.2.3', '1.2.3'), isFalse);
      expect(isNewerVersion('1.2.3', 'v1.2.3'), isFalse);
      expect(isNewerVersion('v1.2', '1.2.0'), isFalse);
      expect(compareVersionStrings('v1.2.0', '1.2'), 0);
    });

    test('older is not newer', () {
      expect(isNewerVersion('1.0.0', '1.0.1'), isFalse);
      expect(isNewerVersion('v0.1.5', '0.2.0'), isFalse);
      expect(compareVersionStrings('1.0.1', '1.0.0'), greaterThan(0));
      expect(compareVersionStrings('1.0.0', '1.0.1'), lessThan(0));
    });

    test('suffixes and whitespace are ignored', () {
      expect(isNewerVersion(' 1.0.0-beta.1 ', '1.0.0'), isFalse);
      expect(isNewerVersion('v1.0.0+7', '1.0.0'), isFalse);
      expect(isNewerVersion('1.1.0-beta', '1.0.9'), isTrue);
    });

    test('versionParts parses a leading v and rN', () {
      expect(versionParts('v0.1.10'), [0, 1, 10]);
      expect(versionParts('r9'), [9]);
      expect(versionParts('V2'), [2]);
    });

    test('rc pre-releases order numerically and final beats rc', () {
      expect(isNewerVersion('v1.0.0-rc.2', '1.0.0-rc.1'), isTrue);
      expect(isNewerVersion('1.0.0-rc.1', '1.0.0-rc.2'), isFalse);
      expect(isNewerVersion('1.0.0-rc.10', '1.0.0-rc.9'), isTrue);
      expect(isNewerVersion('v1.0.0', '1.0.0-rc.10'), isTrue);
      expect(isNewerVersion('1.0.0-rc.10', '1.0.0'), isFalse);
      expect(compareVersionStrings('1.0.0-rc.3', 'v1.0.0-rc.3'), 0);
      // Legacy rN builds are pre-1.0: the first rc is newer than r10.
      expect(isNewerVersion('1.0.0-rc.1', 'r10'), isTrue);
      expect(isNewerVersion('r10', '1.0.0-rc.1'), isFalse);
      expect(isNewerVersion('1.0.0-rc.1', 'r9'), isTrue);
    });
  });

  group('asset selection', () {
    test('prefers app-release.apk over other apk assets', () {
      final url = pickApkUrl([
        {
          'name': 'JMusic-arm64.apk',
          'browser_download_url': 'https://example.com/arm64.apk',
        },
        {
          'name': 'app-release.apk',
          'browser_download_url': 'https://example.com/app-release.apk',
        },
        {
          'name': 'notes.txt',
          'browser_download_url': 'https://example.com/notes.txt',
        },
      ]);
      expect(url, 'https://example.com/app-release.apk');
    });

    test('falls back to the first .apk when there is no app-release.apk', () {
      final url = pickApkUrl([
        {
          'name': 'README.md',
          'browser_download_url': 'https://example.com/README.md',
        },
        {
          'name': 'jmusic-v0.1.6-armeabi-v7a.APK',
          'browser_download_url': 'https://example.com/a.apk',
        },
        {
          'name': 'app-release.apk',
          'browser_download_url': 'https://example.com/b.apk',
        },
      ]);
      // app-release.apk exists (case-insensitive), so it wins even though it
      // is listed later.
      expect(url, 'https://example.com/b.apk');
    });

    test('picks the first apk when no app-release.apk is present', () {
      final url = pickApkUrl([
        {
          'name': 'app-release-v2.apk',
          'browser_download_url': 'https://example.com/first.apk',
        },
        {
          'name': 'other.apk',
          'browser_download_url': 'https://example.com/second.apk',
        },
      ]);
      expect(url, 'https://example.com/first.apk');
    });

    test('no apk assets gives an empty URL', () {
      expect(
        pickApkUrl([
          {
            'name': 'source.zip',
            'browser_download_url': 'https://example.com/source.zip',
          },
        ]),
        '',
      );
      expect(pickApkUrl([]), '');
      expect(pickApkUrl(null), '');
      expect(
        pickApkUrl([
          {'name': 'app-release.apk'},
        ]),
        '',
      );
    });
  });

  group('release JSON parsing', () {
    test('parses tag, version, apkUrl, notes and htmlUrl', () {
      final info = parseRelease(releaseJson(tag: 'v0.1.5', body: 'Fixes'));
      expect(info, isNotNull);
      expect(info!.version, '0.1.5');
      expect(info.tag, 'v0.1.5');
      expect(
        info.apkUrl,
        'https://github.com/rzbdz/JMusic-TV/releases/download/v0.1.5/app-release.apk',
      );
      expect(info.notes, 'Fixes');
      expect(info.htmlUrl, contains('/releases/tag/v0.1.5'));
      expect(info.hasApk, isTrue);
    });

    test('keeps the rN tag as version', () {
      final info = parseRelease(releaseJson(tag: 'r9'));
      expect(info!.version, 'r9');
      expect(info.tag, 'r9');
    });

    test('a release without an APK still parses (page fallback)', () {
      final info = parseRelease(releaseJsonRaw(assets: []));
      expect(info, isNotNull);
      expect(info!.apkUrl, isEmpty);
      expect(info.hasApk, isFalse);
      expect(info.htmlUrl, isNotEmpty);
    });

    test('malformed or empty payloads return null', () {
      expect(parseRelease('not json'), isNull);
      expect(parseRelease('[]'), isNull);
      expect(parseRelease('{}'), isNull);
      expect(parseRelease('{"tag_name": ""}'), isNull);
      expect(parseRelease('null'), isNull);
      expect(parseRelease(''), isNull);
    });
  });

  group('checkForUpdate with an injected fetcher', () {
    test('returns UpdateInfo when the release is newer', () async {
      Uri? asked;
      final info = await checkForUpdate(
        currentVersion: '0.1.4',
        fetcher: (url) async {
          asked = url;
          return releaseJson(tag: 'v0.1.5');
        },
      );
      expect(asked.toString(), contains('/repos/$updateRepo/releases/latest'));
      expect(asked!.host, 'api.github.com');
      expect(info, isNotNull);
      expect(info!.version, '0.1.5');
      expect(info.hasApk, isTrue);
    });

    test(
      'returns null when the installed version is the same or newer',
      () async {
        expect(
          await checkForUpdate(
            currentVersion: '0.1.5',
            fetcher: (_) async => releaseJson(tag: 'v0.1.5'),
          ),
          isNull,
        );
        expect(
          await checkForUpdate(
            currentVersion: '0.2.0',
            fetcher: (_) async => releaseJson(tag: 'v0.1.5'),
          ),
          isNull,
        );
      },
    );

    test('rN tags: r9 release is newer than r7', () async {
      final info = await checkForUpdate(
        currentVersion: 'r7',
        fetcher: (_) async => releaseJson(tag: 'r9'),
      );
      expect(info?.version, 'r9');
    });

    test('404 / empty body (no releases yet) returns null', () async {
      expect(
        await checkForUpdate(
          currentVersion: '0.1.0',
          fetcher: (_) async => null,
        ),
        isNull,
      );
      expect(
        await checkForUpdate(currentVersion: '0.1.0', fetcher: (_) async => ''),
        isNull,
      );
    });

    test(
      'network error (throwing fetcher) returns null without crashing',
      () async {
        final info = await checkForUpdate(
          currentVersion: '0.1.0',
          fetcher: (_) async => throw const SocketException('offline'),
        );
        expect(info, isNull);
      },
    );

    test(
      'other exceptions, rate-limit bodies and garbage return null',
      () async {
        expect(
          await checkForUpdate(
            currentVersion: '0.1.0',
            fetcher: (_) async => throw Exception('HTTP 403 rate limit'),
          ),
          isNull,
        );
        // A rate-limit answer is a JSON object, not a release
        expect(
          await checkForUpdate(
            currentVersion: '0.1.0',
            fetcher: (_) async => '{"message": "API rate limit exceeded", "documentation_url": "x"}',
          ),
          isNull,
        );
        expect(
          await checkForUpdate(
            currentVersion: '0.1.0',
            fetcher: (_) async => '<html>Bad Gateway</html>',
          ),
          isNull,
        );
      },
    );

    test('empty current version skips the request', () async {
      var called = false;
      final info = await checkForUpdate(
        currentVersion: '   ',
        fetcher: (_) async {
          called = true;
          return releaseJson();
        },
      );
      expect(info, isNull);
      expect(called, isFalse);
    });

    test('a release with no APK and no page is ignored', () async {
      final info = await checkForUpdate(
        currentVersion: '0.1.0',
        fetcher: (_) async => '{"tag_name": "v9.9.9", "assets": []}',
      );
      expect(info, isNull);
    });

    test('repo override is used in the request URL', () async {
      Uri? asked;
      await checkForUpdate(
        currentVersion: '0.1.0',
        repo: 'someone/else',
        fetcher: (url) async {
          asked = url;
          return null;
        },
      );
      expect(asked!.path, '/repos/someone/else/releases/latest');
    });
  });

  group('update prefs', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('update_prefs_'));
    tearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('defaults to auto-check on when no file exists', () {
      expect(readAutoCheck(dir.path), isTrue);
      expect(readAutoCheckUpdate(dir.path), isTrue);
    });

    test('persists the toggle round-trip', () async {
      await writeAutoCheckUpdate(dir.path, false);
      expect(readAutoCheckUpdate(dir.path), isFalse);
      await writeAutoCheckUpdate(dir.path, true);
      expect(readAutoCheckUpdate(dir.path), isTrue);
      expect(File('${dir.path}/$updatePrefsFile').existsSync(), isTrue);
    });

    test('malformed prefs fall back to the default', () async {
      await File('${dir.path}/$updatePrefsFile').writeAsString('{oops');
      expect(readAutoCheck(dir.path), isTrue);
      await File('${dir.path}/$updatePrefsFile')
          .writeAsString('{"autoCheck": 1}');
      expect(readAutoCheck(dir.path), isTrue);
    });
  });
}
