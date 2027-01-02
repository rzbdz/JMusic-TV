// Plugins shipped inside the APK, installed into the plugin directory on first launch.
//
// The TV build can't rely on the user pasting GitHub links or picking local folders
// (and the TV may not reach GitHub at all), so dev builds carry an online music source
// and a no-login fallback source in the APK. On start-up each bundled plugin is
// installed only when it is missing; a newer or equal version already on disk is left
// alone, an older one is upgraded only when it asks for no new permissions, and a
// plugin the user uninstalled stays uninstalled. The first bundled plugin that is
// present becomes the music source of a fresh install (no `source` in prefs.json yet).
//
// To build without bundled plugins (nothing is installed from the APK; plugins already
// provisioned in app data are kept and keep loading):
//
//   flutter build apk --release --dart-define=YPM_BUNDLE_PLUGINS=false

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'plugin/installer.dart';
import 'plugin/manifest.dart';
import 'tv.dart';
import 'version.dart';

/// A plugin bundled in `assets/bundled_plugins/<assetDir>/`.
class BundledPlugin {
  const BundledPlugin(this.assetDir, this.id);

  /// Directory under [bundledPluginAssetRoot].
  final String assetDir;

  /// The plugin id, which is also its music source id.
  final String id;
}

const bundledPluginAssetRoot = 'assets/bundled_plugins/';

/// Whether the APK's bundled plugins are installed on start-up.
///
/// Defaults to true so existing builds keep working. Build with
/// `--dart-define=YPM_BUNDLE_PLUGINS=false` to disable bundled installation;
/// plugins already present in app data are left untouched and keep loading.
const bool kBundlePlugins = bool.fromEnvironment(
  'YPM_BUNDLE_PLUGINS',
  defaultValue: true,
);

// The primary bundled plugin's asset directory and id. The id is persisted in
// prefs.json and in the plugin data directory, so it must not change.
const _primaryAssetDir = 'netease';
const _primaryPluginId = 'youradoptyd.netease';

/// Bundled plugins in priority order: the login-capable online music source first,
/// the no-login multi-source fallback second.
const bundledPlugins = [
  BundledPlugin(_primaryAssetDir, _primaryPluginId),
  BundledPlugin('all-music', 'zhuzhengjun.jm-plugin-all-music'),
];

/// The pref key under which the versions this installer put on disk are remembered.
const bundledPluginsPref = 'bundledPlugins';

class BundledPluginsResult {
  const BundledPluginsResult({
    required this.installed,
    required this.kept,
    required this.failed,
    this.defaultSource,
  });

  /// Plugin ids installed or upgraded in this run.
  final List<String> installed;

  /// Plugin ids already on disk at the bundled version or newer, left untouched.
  final List<String> kept;

  /// Asset directory → why it couldn't be installed.
  final Map<String, String> failed;

  /// The music source seeded as the default for a fresh install, if any.
  final String? defaultSource;
}

/// Installs the bundled plugins into `<supportDir>/plugins` and, on a fresh install,
/// seeds `prefs.json` so the app opens on the first available bundled source.
///
/// Call before the app state is created (it reads `prefs.json` at construction).
/// Does nothing when [enabled] (default [kBundlePlugins]) is false.
/// Returns without throwing for per-plugin failures; they are reported in [result].
Future<BundledPluginsResult> installBundledPlugins({
  required String supportDir,
  AssetBundle? bundle,
  List<BundledPlugin> plugins = bundledPlugins,
  bool seedDefaultSource = true,
  bool enabled = kBundlePlugins,
}) async {
  // Flag off: install nothing and touch neither the plugin directory nor prefs.json,
  // so plugins already provisioned in app data stay exactly as they are.
  if (!enabled) {
    return const BundledPluginsResult(installed: [], kept: [], failed: {});
  }
  final b = bundle ?? rootBundle;
  final pluginsRoot = p.join(supportDir, 'plugins');
  Directory(pluginsRoot).createSync(recursive: true);
  final assets = (await AssetManifest.loadFromAssetBundle(b))
      .listAssets()
      .toList();
  final prefsFile = File(p.join(supportDir, 'prefs.json'));
  final prefs = _readPrefs(prefsFile);
  final recorded = <String, String>{
    for (final e in ((prefs?[bundledPluginsPref] as Map?) ?? const {}).entries)
      '${e.key}': '${e.value}',
  };

  final installed = <String>[];
  final kept = <String>[];
  final failed = <String, String>{};
  final present = <String>[];
  var prefsChanged = false;

  for (final bp in plugins) {
    final prefix = '$bundledPluginAssetRoot${bp.assetDir}/';
    final keys = assets.where((k) => k.startsWith(prefix)).toList()..sort();
    if (keys.isEmpty) continue;
    try {
      final manifest = PluginManifest.parse(
        utf8.decode(await _bytes(b, '${prefix}plugin.json')),
      );
      final id = manifest.id;
      if (id != bp.id) {
        failed[bp.assetDir] = 'plugin id "$id" is not the bundled "${bp.id}"';
        continue;
      }
      final dir = p.join(pluginsRoot, id);
      final dirExists = Directory(dir).existsSync();
      final existing = dirExists
          ? _tryManifest(File(p.join(dir, 'plugin.json')))
          : null;
      if (existing == null) {
        // The user uninstalled a plugin this installer put there before: leave it out.
        if (!dirExists && recorded.containsKey(id)) continue;
      } else {
        final was = recorded[id];
        final untouched =
            compareVersions(existing.info.version, manifest.info.version) >=
                0 ||
            // Already installed this bundled version, or the update asks for more permissions.
            (was != null && compareVersions(was, manifest.info.version) >= 0) ||
            permissionsGrow(existing, manifest);
        if (untouched) {
          kept.add(id);
          present.add(id);
          continue;
        }
      }
      await _install(
        b,
        prefix,
        keys,
        pluginsRoot: pluginsRoot,
        manifest: manifest,
        replace: dirExists ? dir : null,
      );
      recorded[id] = manifest.info.version;
      prefsChanged = true;
      installed.add(id);
      present.add(id);
    } catch (e) {
      failed[bp.assetDir] = '$e';
    }
  }

  String? defaultSource;
  if (prefs != null) {
    if (seedDefaultSource && prefs['source'] == null && present.isNotEmpty) {
      defaultSource = present.first;
      prefs['source'] = defaultSource;
      prefsChanged = true;
    }
    if (prefsChanged) {
      prefs[bundledPluginsPref] = recorded;
      try {
        prefsFile.parent.createSync(recursive: true);
        prefsFile.writeAsStringSync(jsonEncode(prefs));
      } on FileSystemException {
        // A read-only data dir just means bundled plugins are installed again next launch.
      }
    }
  }
  return BundledPluginsResult(
    installed: installed,
    kept: kept,
    failed: failed,
    defaultSource: defaultSource,
  );
}

/// TV builds default the bundled online music source to lossless FLAC.
///
/// Runs before the plugins load (and before [installBundledPlugins]) so the
/// first start already picks the setting up. Only a missing `quality` key is
/// seeded: an explicit choice, including the empty "follow the player" value,
/// is left alone. Also resolves [tvLayout] for the rest of start-up.
Future<void> seedTvPluginDefaults({required String supportDir}) async {
  final prefs = _readPrefs(File(p.join(supportDir, 'prefs.json'))) ?? const {};
  final mode = prefs['tv_mode'];
  await initTvLayout(mode is String ? mode : null);
  await seedLosslessPluginDefault(supportDir: supportDir);
}

/// The lossless default itself, also re-run after provisioning or a runtime
/// TV mode switch turned the TV layout on.
Future<void> seedLosslessPluginDefault({required String supportDir}) async {
  if (!tvLayout) return;
  const id = _primaryPluginId;
  final file = File(p.join(supportDir, 'plugin-data', id, 'settings.json'));
  Map<String, Object?> current = {};
  if (file.existsSync()) {
    try {
      final old = jsonDecode(file.readAsStringSync());
      if (old is Map) {
        current = {for (final e in old.entries) '${e.key}': e.value};
      }
    } catch (_) {}
  }
  if (current.containsKey('quality')) return;
  current['quality'] = 'lossless';
  try {
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(jsonEncode(current));
  } on FileSystemException {
    // A read-only data dir just means the setting falls back to the plugin default.
  }
}

Future<void> _install(
  AssetBundle b,
  String prefix,
  List<String> keys, {
  required String pluginsRoot,
  required PluginManifest manifest,
  String? replace,
}) async {
  final tmp = Directory.systemTemp.createTempSync('ypm-bundled-');
  try {
    for (final key in keys) {
      final file = File(p.join(tmp.path, key.substring(prefix.length)));
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(await _bytes(b, key));
    }
    final pkg = await fetchPluginFromFolder(tmp.path, pluginsRoot: pluginsRoot);
    try {
      if (pkg.manifest.id != manifest.id) {
        throw InstallError('plugin id changed while unpacking');
      }
      if (pkg.blocked != null) throw InstallError(pkg.blocked!);
      await installPlugin(pkg, pluginsRoot: pluginsRoot, replace: replace);
    } catch (_) {
      await pkg.discard();
      rethrow;
    }
  } finally {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  }
}

Future<Uint8List> _bytes(AssetBundle b, String key) async {
  final data = await b.load(key);
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

PluginManifest? _tryManifest(File file) {
  try {
    return PluginManifest.parse(file.readAsStringSync());
  } catch (_) {
    return null;
  }
}

/// The prefs as a mutable map; null when the file exists but can't be read, so it is
/// never overwritten with a half-read copy.
Map<String, Object?>? _readPrefs(File file) {
  if (!file.existsSync()) return {};
  try {
    final v = jsonDecode(file.readAsStringSync());
    if (v is Map) return {for (final e in v.entries) '${e.key}': e.value};
  } catch (_) {}
  return null;
}
