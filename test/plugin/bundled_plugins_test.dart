import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/bundled_plugins.dart';

const _netease = 'youradoptyd.netease';
const _fallback = 'zhuzhengjun.jm-plugin-all-music';

Map<String, Object?> _prefs(Directory root) =>
    jsonDecode(File(p.join(root.path, 'prefs.json')).readAsStringSync())
        as Map<String, Object?>;

/// A plausible already-installed plugin directory (only plugin.json is read).
void _fakeInstalled(
  Directory root,
  String id, {
  required String version,
  List<String> network = const [],
}) {
  final dir = Directory(p.join(root.path, 'plugins', id))
    ..createSync(recursive: true);
  File(p.join(dir.path, 'plugin.json')).writeAsStringSync(
    jsonEncode({
      'id': id,
      'name': id,
      'version': version,
      'main': 'index.js',
      'permissions': {'network': network},
    }),
  );
  File(p.join(dir.path, 'index.js'))
      .writeAsStringSync('export function search() {}\n');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('ypm-bundled-'));
  tearDown(() {
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  test(
    'fresh install installs both plugins and seeds the NetEase source',
    () async {
      final result = await installBundledPlugins(supportDir: root.path);
      expect(result.failed, isEmpty);
      expect(result.installed, [_netease, _fallback]);
      expect(result.defaultSource, _netease);
      expect(_prefs(root)['source'], _netease);
      expect((_prefs(root)[bundledPluginsPref] as Map)[_netease], '1.5.0');

      // Every asset of the bundled plugins landed on disk.
      for (final rel in [
        p.join(_netease, 'plugin.json'),
        p.join(_netease, 'index.js'),
        p.join(_netease, 'client.js'),
        p.join(_netease, 'locales', 'en.json'),
        p.join(_fallback, 'lib', 'netease.js'),
      ]) {
        expect(
          File(p.join(root.path, 'plugins', rel)).existsSync(),
          isTrue,
          reason: rel,
        );
      }
      final manifest = jsonDecode(
        File(p.join(root.path, 'plugins', _netease, 'plugin.json'))
            .readAsStringSync(),
      ) as Map<String, Object?>;
      expect(manifest['id'], _netease);

      // No staging or temp directories are left behind.
      final leftovers = Directory(p.join(root.path, 'plugins'))
          .listSync()
          .map((e) => p.basename(e.path))
          .where((n) => n.startsWith('.'))
          .toList();
      expect(leftovers, isEmpty);
    },
  );

  test('second launch changes nothing', () async {
    await installBundledPlugins(supportDir: root.path);
    final before = _prefs(root);
    final result = await installBundledPlugins(supportDir: root.path);
    expect(result.installed, isEmpty);
    expect(result.kept, [_netease, _fallback]);
    expect(result.defaultSource, isNull);
    expect(_prefs(root), before);
  });

  test('a plugin the user uninstalled is not put back', () async {
    await installBundledPlugins(supportDir: root.path);
    Directory(p.join(root.path, 'plugins', _netease))
        .deleteSync(recursive: true);

    final result = await installBundledPlugins(supportDir: root.path);
    expect(result.installed, isEmpty);
    expect(result.kept, [_fallback]);
    expect(result.defaultSource, isNull);
    expect(
      Directory(p.join(root.path, 'plugins', _netease)).existsSync(),
      isFalse,
    );
  });

  test('a newer version already on disk is left alone', () async {
    _fakeInstalled(root, _netease, version: '9.9.9');
    final result = await installBundledPlugins(supportDir: root.path);
    expect(result.installed, [_fallback]);
    expect(result.kept, [_netease]);
    final manifest = jsonDecode(
      File(p.join(root.path, 'plugins', _netease, 'plugin.json'))
          .readAsStringSync(),
    ) as Map<String, Object?>;
    expect(manifest['version'], '9.9.9');
  });

  test(
    'an older copy is upgraded only when it asks for no new permissions',
    () async {
      // The bundled NetEase plugin's exact host list.
      const neteaseHosts = [
        'interface.music.163.com',
        'music.163.com',
        'clientlog.music.163.com',
      ];

      // Same permissions: upgraded.
      _fakeInstalled(root, _netease, version: '0.1.0', network: neteaseHosts);
      File(p.join(root.path, 'prefs.json')).writeAsStringSync(
        jsonEncode({
          'source': 'local',
          bundledPluginsPref: {_netease: '0.1.0'},
        }),
      );
      var result = await installBundledPlugins(supportDir: root.path);
      expect(result.installed, [_netease, _fallback]);
      expect(result.kept, isEmpty);
      var manifest = jsonDecode(
        File(p.join(root.path, 'plugins', _netease, 'plugin.json'))
            .readAsStringSync(),
      ) as Map<String, Object?>;
      expect(manifest['version'], '1.5.0');
      // An existing source choice is never overwritten.
      expect(result.defaultSource, isNull);
      expect(_prefs(root)['source'], 'local');
    },
  );

  test(
    'an older copy that would gain network hosts is not auto-upgraded',
    () async {
      _fakeInstalled(
        root,
        _netease,
        version: '0.1.0',
        network: ['music.163.com'],
      );
      final result = await installBundledPlugins(supportDir: root.path);
      expect(result.installed, [_fallback]);
      expect(result.kept, [_netease]);
      final manifest = jsonDecode(
        File(p.join(root.path, 'plugins', _netease, 'plugin.json'))
            .readAsStringSync(),
      ) as Map<String, Object?>;
      expect(manifest['version'], '0.1.0');
    },
  );

  group('seedTvPluginDefaults', () {
    test('TV without a quality setting gets lossless', () async {
      File(p.join(root.path, 'prefs.json')).writeAsStringSync(
        jsonEncode({'tv_mode': 'on'}),
      );
      final settingsFile = File(
        p.join(root.path, 'plugin-data', _netease, 'settings.json'),
      )..createSync(recursive: true);
      settingsFile.writeAsStringSync(jsonEncode({'cookie': 'keep'}));
      await seedTvPluginDefaults(supportDir: root.path);
      final settings =
          jsonDecode(settingsFile.readAsStringSync()) as Map<String, Object?>;
      expect(settings['quality'], 'lossless');
      expect(settings['cookie'], 'keep');
    });

    test('an explicit choice is kept', () async {
      File(p.join(root.path, 'prefs.json')).writeAsStringSync(
        jsonEncode({'tv_mode': 'on'}),
      );
      final settingsFile = File(
        p.join(root.path, 'plugin-data', _netease, 'settings.json'),
      )..createSync(recursive: true);
      settingsFile.writeAsStringSync(jsonEncode({'quality': ''}));
      await seedTvPluginDefaults(supportDir: root.path);
      final settings =
          jsonDecode(settingsFile.readAsStringSync()) as Map<String, Object?>;
      expect(settings['quality'], '');
    });

    test('phones are untouched', () async {
      File(p.join(root.path, 'prefs.json')).writeAsStringSync(
        jsonEncode({'tv_mode': 'off'}),
      );
      await seedTvPluginDefaults(supportDir: root.path);
      expect(
        File(p.join(root.path, 'plugin-data', _netease, 'settings.json'))
            .existsSync(),
        isFalse,
      );
    });
  });
}
