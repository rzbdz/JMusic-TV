// First-run provisioning from a file dropped on shared storage.
//
// The TV has no easy way to type a long cookie with a remote, so the TV build picks up
// `<external files dir>/ypm-provision.json` on start-up:
//
//   {
//     "plugin": "youradoptyd.netease",          // optional: plugin settings to write
//     "settings": {"cookie": "MUSIC_U=..."},
//     "prefs": {"mcp": {"enabled": true, ...}}  // optional: pref keys merged into prefs.json
//   }
//
// The file is consumed (deleted) right after it is applied.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'log.dart';

const provisionFileName = 'ypm-provision.json';

/// Applies a provisioning file from [externalDir] (defaults to the app's external
/// files directory), if one is there. Returns the plugin id that was updated, or
/// null when nothing was applied.
Future<String?> applyProvisioning({
  required String supportDir,
  String? externalDir,
}) async {
  if (!Platform.isAndroid) return null;
  try {
    final dir = externalDir ?? (await getExternalStorageDirectory())?.path;
    if (dir == null) return null;
    final file = File(p.join(dir, provisionFileName));
    if (!file.existsSync()) return null;
    final raw = jsonDecode(file.readAsStringSync());
    if (raw is! Map) return null;
    var applied = false;

    final prefs = raw['prefs'];
    if (prefs is Map) {
      final target = File(p.join(supportDir, 'prefs.json'));
      Map<String, Object?> current = {};
      if (target.existsSync()) {
        try {
          final old = jsonDecode(target.readAsStringSync());
          if (old is Map) current = old.cast<String, Object?>();
        } catch (_) {}
      }
      for (final e in prefs.entries) {
        current['${e.key}'] = e.value;
      }
      final tmp = File('${target.path}.tmp');
      tmp.writeAsStringSync(jsonEncode(current));
      tmp.renameSync(target.path);
      applied = true;
    }

    final id = '${raw['plugin'] ?? ''}';
    final settings = raw['settings'];
    if (RegExp(r'^[a-zA-Z0-9._-]+$').hasMatch(id) && settings is Map) {
      final dataDir = p.join(supportDir, 'plugin-data', id);
      await Directory(dataDir).create(recursive: true);
      final target = File(p.join(dataDir, 'settings.json'));
      Map<String, Object?> current = {};
      if (target.existsSync()) {
        try {
          final old = jsonDecode(target.readAsStringSync());
          if (old is Map) current = old.cast<String, Object?>();
        } catch (_) {}
      }
      for (final e in settings.entries) {
        current['${e.key}'] = '${e.value}';
      }
      await target.writeAsString(jsonEncode(current));
      applied = true;
      AppLog.write('I', 'provisioning: applied settings for $id');
    } else if (applied) {
      AppLog.write('I', 'provisioning: applied prefs');
    }

    if (applied) file.deleteSync();
    return applied ? id : null;
  } catch (e) {
    AppLog.write('W', 'provisioning: $e');
    return null;
  }
}
