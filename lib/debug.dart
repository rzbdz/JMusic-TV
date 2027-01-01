// Toggleable on-device debug mode for TV / adb debugging.
//
// Off by default. While off, debugLog / debugNet* return on the first line, the
// overlay is not mounted and nothing is printed. The switch is saved in
// prefs.json ("debug_enabled") and can be flipped from the remote (see
// debug_overlay.dart: F12 / INFO key, or MENU twice / hold MENU) or by calling
// toggleDebug() from the settings UI.
//
// Outputs while on:
//  - a ring buffer of the last [debugRingCapacity] lines shown in the overlay
//  - logcat (tag "flutter"), each line prefixed with "YPM_DEBUG"
//  - app.log, through AppLog.write, so the regular log file has them too
//  - <support dir>/debug-log.txt, rewritten on toggle, on errors and every few seconds
//
// The last unhandled error is always kept (even when off) and printed to logcat.

// print() is deliberate: on Android it goes to logcat under the "flutter" tag,
// and dart:developer log() does not reach logcat in a release build.
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'log.dart';

/// How many lines the in-memory ring keeps.
const int debugRingCapacity = 500;

/// Prefix of every debug line printed to logcat (`adb logcat -s flutter`).
const String debugLogcatPrefix = 'YPM_DEBUG';

class DebugLogEntry {
  DebugLogEntry(this.at, this.tag, this.level, this.message);

  final DateTime at;
  final String tag, level, message;

  String get line {
    final t = at.toIso8601String();
    // HH:MM:SS.mmm
    final hms = t.length >= 23 ? t.substring(11, 23) : t;
    return '$hms $level [$tag] $message';
  }
}

/// Whether debug mode is on. Read this before building expensive debug strings,
/// or simply call [debugLog] which returns immediately when off.
bool get debugEnabled => _enabled;

/// Listenable so the overlay (and a settings switch, later) can react to toggles.
final ValueNotifier<bool> debugEnabledNotifier = ValueNotifier<bool>(false);

/// Last unhandled error, kept even when debug mode is off.
String? lastError;
DateTime? lastErrorAt;
String? lastErrorStack;

bool _enabled = false;
String? _supportDir;
Timer? _flushTimer;
int _sinceFlush = 0;
final List<DebugLogEntry> _ring = <DebugLogEntry>[];

/// Requests currently in flight (Dart HttpClient), for the overlay.
int debugInflight = 0;

/// Recent network results, newest last, for the overlay.
final List<String> _netRecent = <String>[];
List<String> get debugNetRecent => List.unmodifiable(_netRecent);

/// Snapshot of the ring, oldest first.
List<DebugLogEntry> get debugRing => List.unmodifiable(_ring);

/// Where the exported log is written, null before [initDebug] or when the
/// support directory is unknown.
String? get debugLogFilePath =>
    _supportDir == null ? null : p.join(_supportDir!, 'debug-log.txt');

/// Loads the saved switch. Call once at start-up, after AppLog.init and with
/// the app's support directory (AppState.supportDir()).
void initDebug({String? supportDir}) {
  _supportDir = supportDir;
  final saved = _readPrefBool('debug_enabled');
  _enabled = saved;
  debugEnabledNotifier.value = saved;
  if (saved) {
    _startFlushTimer();
    debugLog('DEBUG', 'debug mode ON (restored from prefs)');
  }
}

/// Switches debug mode on/off and saves the choice.
void setDebugEnabled(bool on, {String? supportDir}) {
  if (supportDir != null) _supportDir = supportDir;
  if (_enabled == on) {
    debugEnabledNotifier.value = on;
    return;
  }
  if (on) {
    _ring.clear();
    _netRecent.clear();
    debugInflight = 0;
    _enabled = true;
    _writePrefBool('debug_enabled', true);
    _startFlushTimer();
    debugLog('DEBUG', 'debug mode ON');
    exportDebugLog();
  } else {
    // Keep the tail of the session on disk before the buffer stops growing.
    exportDebugLog();
    _enabled = false;
    _stopFlushTimer();
    _writePrefBool('debug_enabled', false);
    print('$debugLogcatPrefix debug mode OFF');
  }
  debugEnabledNotifier.value = on;
}

void toggleDebug({String? supportDir}) =>
    setDebugEnabled(!_enabled, supportDir: supportDir);

/// Adds one line to the ring and, while on, also to logcat and the log files.
/// Cheap no-op when debug mode is off.
void debugLog(String tag, String message, {String level = 'I'}) {
  if (!_enabled) return;
  final entry = DebugLogEntry(
    DateTime.now(),
    tag,
    level,
    AppLog.redact(message),
  );
  _add(entry);
  if (++_sinceFlush >= 20) exportDebugLog();
  // logcat: print() goes to Android's log with the "flutter" tag in release too.
  print('$debugLogcatPrefix ${entry.line}');
  // app.log: file only; does not call back into debugNoteAppLog (no loop).
  AppLog.write(level, '[debug $tag] ${entry.message}');
  if (level == 'E') {
    lastError = entry.message;
    lastErrorAt = entry.at;
    exportDebugLog();
  }
}

void _add(DebugLogEntry entry) {
  _ring.add(entry);
  if (_ring.length > debugRingCapacity) {
    _ring.removeRange(0, _ring.length - debugRingCapacity);
  }
}

/// Records an uncaught error. Always kept (even when off) and always printed to
/// logcat, so a crash on the TV is visible over adb without enabling anything.
void debugRecordError(Object error, {StackTrace? stack}) {
  final text = AppLog.redact(error.toString());
  final now = DateTime.now();
  lastError = text;
  lastErrorAt = now;
  if (stack != null) lastErrorStack = stack.toString();
  final entry = DebugLogEntry(now, 'ERR', 'E', text);
  _add(entry);
  print('$debugLogcatPrefix ${entry.line}');
  if (_enabled) exportDebugLog();
}

/// Called by AppLog for every debugPrint line (plugin console output, warnings).
/// Already printed by debugPrint, so only stored in the ring.
void debugNoteAppLog(String level, String message) {
  if (!_enabled || message.isEmpty) return;
  final tag = message.startsWith('[plugin ') ? 'PLUGIN' : 'PRINT';
  final entry = DebugLogEntry(
    DateTime.now(),
    tag,
    level,
    AppLog.redact(message),
  );
  _add(entry);
  if (level == 'E') {
    lastError = entry.message;
    lastErrorAt = entry.at;
    exportDebugLog();
  }
}

// ───── Network (used by debug_net.dart) ─────

/// Trims a URL for display: redacts credentials, drops a huge query and keeps
/// the host + path.
String debugShortUrl(Uri url) {
  final raw = url.toString();
  final s = raw.length > 220 ? '${raw.substring(0, 200)}…(${raw.length})' : raw;
  return AppLog.redact(s);
}

void debugNetStart(String method, Uri url) {
  if (!_enabled) return;
  debugInflight++;
  final entry = DebugLogEntry(
    DateTime.now(),
    'NET',
    'I',
    '→ $method ${debugShortUrl(url)}',
  );
  _add(entry);
  print('$debugLogcatPrefix ${entry.line}');
}

void debugNetEnd(
  String method,
  Uri url,
  int ms, {
  int? status,
  String? error,
  int? bytes,
}) {
  if (!_enabled) return;
  if (debugInflight > 0) debugInflight--;
  final outcome = error != null ? 'ERR $error' : '${status ?? '?'}';
  final size = bytes != null && bytes >= 0 ? ' $bytes B' : '';
  final line = '← $method ${debugShortUrl(url)} $outcome ${ms}ms$size';
  _netRecent.add(line);
  if (_netRecent.length > 20) _netRecent.removeAt(0);
  debugLog('NET', line, level: error != null ? 'E' : 'I');
}

// ───── Export ─────

/// Writes the ring buffer and the last error to debug-log.txt right now.
void exportDebugLog() {
  _sinceFlush = 0;
  final path = debugLogFilePath;
  if (path == null) return;
  try {
    final b = StringBuffer();
    b.writeln('# JMusic debug log ${DateTime.now().toIso8601String()}');
    for (final e in _ring) {
      b.writeln(e.line);
    }
    if (lastError != null) {
      b.writeln(
        '# last error ${lastErrorAt?.toIso8601String() ?? ''}: $lastError',
      );
      if (lastErrorStack != null) b.writeln(lastErrorStack);
    }
    final f = File(path);
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(b.toString());
  } catch (e) {
    debugPrint('debug: write log: $e');
  }
}

void _startFlushTimer() {
  _flushTimer?.cancel();
  _flushTimer = Timer.periodic(
    const Duration(seconds: 10),
    (_) => exportDebugLog(),
  );
}

void _stopFlushTimer() {
  _flushTimer?.cancel();
  _flushTimer = null;
}

// ───── Prefs (own read-modify-write of prefs.json so state.dart stays untouched) ─────

bool _readPrefBool(String key) {
  final dir = _supportDir;
  if (dir == null) return false;
  try {
    final f = File(p.join(dir, 'prefs.json'));
    if (!f.existsSync()) return false;
    final v = jsonDecode(f.readAsStringSync());
    return v is Map && v[key] == true;
  } catch (_) {
    return false;
  }
}

void _writePrefBool(String key, bool value) {
  final dir = _supportDir;
  if (dir == null) return;
  try {
    final f = File(p.join(dir, 'prefs.json'));
    final prefs = <String, Object?>{};
    if (f.existsSync()) {
      try {
        final v = jsonDecode(f.readAsStringSync());
        if (v is Map) prefs.addAll(v.cast<String, Object?>());
      } catch (_) {}
    }
    prefs[key] = value;
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(jsonEncode(prefs));
  } catch (e) {
    debugPrint('debug: prefs: $e');
  }
}

/// Resets every piece of module state; for tests only.
@visibleForTesting
void resetDebugForTest() {
  _stopFlushTimer();
  _enabled = false;
  _supportDir = null;
  _ring.clear();
  _netRecent.clear();
  debugInflight = 0;
  lastError = null;
  lastErrorAt = null;
  lastErrorStack = null;
  debugEnabledNotifier.value = false;
}
