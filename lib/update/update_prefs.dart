// Small self-contained preference store for the in-app updater.
//
// It lives in its own `update_prefs.json` under the app support directory, so
// the updater does not need a key in AppState's prefs.json (which the rest of
// the app owns). Missing file or malformed JSON falls back to the defaults.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

const updatePrefsFileName = 'update_prefs.json';

/// Auto-check setting; on by default.
bool readAutoCheck(String supportDir) {
  try {
    final j = jsonDecode(
      File(p.join(supportDir, updatePrefsFileName)).readAsStringSync(),
    );
    if (j is Map && j['autoCheck'] is bool) return j['autoCheck'] as bool;
  } catch (_) {
    // No file yet or unreadable: default
  }
  return true;
}

/// Persists the auto-check setting; failures are ignored (the toggle still
/// works for this session).
Future<void> writeAutoCheck(String supportDir, bool value) async {
  try {
    await Directory(supportDir).create(recursive: true);
    await File(p.join(supportDir, updatePrefsFileName))
        .writeAsString(jsonEncode({'autoCheck': value}));
  } catch (_) {}
}
