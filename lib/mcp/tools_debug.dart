// MCP tools for diagnostics: reading the on-device debug ring buffer, recent
// network results, last unhandled error, plugin diagnostics and memory use,
// and toggling the on-device debug mode (which also drives the TV overlay and
// logcat/app.log output).

import 'dart:io';

import '../debug.dart';
import '../log.dart';
import '../plugin/diagnostics.dart';
import '../state.dart';
import '../tv.dart';
import '../version.dart';
import 'tool_registry.dart';

String _str(Map<String, Object?> args, String key) {
  final v = args[key];
  return v is String ? v.trim() : '';
}

int _int(Map<String, Object?> args, String key, int fallback) {
  final v = args[key];
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim()) ?? fallback;
  return fallback;
}

bool _asBool(Object? v, String name) {
  if (v is bool) return v;
  if (v is String) {
    switch (v.trim().toLowerCase()) {
      case 'true':
      case 'on':
      case '1':
        return true;
      case 'false':
      case 'off':
      case '0':
        return false;
    }
  }
  throw ArgumentError('"$name" must be a boolean (true/false).');
}

String _pad2(int n) => n.toString().padLeft(2, '0');

String _fmtTime(DateTime at) =>
    '${_pad2(at.hour)}:${_pad2(at.minute)}:${_pad2(at.second)}';

double _mb(int bytes) => (bytes / (1024 * 1024) * 10).round() / 10;

List<McpTool> buildDebugTools() => [
  McpTool(
    name: 'get_debug_info',
    category: 'debug',
    readOnly: true,
    idempotent: true,
    description:
        'Collect diagnostics for troubleshooting: debug mode flag and log file path, the tail of the in-memory debug '
        'log ring, recent network results, last unhandled error, app/playback state, process memory and per-plugin '
        'diagnostics (console output, lifecycle events, failed ops). Works even when debug mode is off (only the last '
        'error and always-on state are kept then).',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'lines': {
          'type': 'integer',
          'minimum': 0,
          'maximum': 500,
          'default': 60,
          'description':
              'How many tail lines of the debug ring and per-plugin diagnostics to include (0 omits log lines).',
        },
        'includeNet': {
          'type': 'boolean',
          'default': true,
          'description': 'Include recent network request results.',
        },
        'includePlugins': {
          'type': 'boolean',
          'default': true,
          'description': 'Include per-plugin diagnostics.',
        },
        'source': {
          'type': 'string',
          'description':
              'Restrict plugin diagnostics to one plugin/source id (e.g. "youradoptyd.netease").',
        },
      },
      'additionalProperties': false,
    },
    handler: (args, ctx) async {
      final app = ctx.app;
      final n = _int(args, 'lines', 60).clamp(0, 500);
      final includeNet = args['includeNet'] != false;
      final includePlugins = args['includePlugins'] != false;
      final source = _str(args, 'source');

      final ring = debugRing;
      final logLines = n == 0
          ? const <String>[]
          : [for (final e in ring.skip(ring.length > n ? ring.length - n : 0)) e.line];

      final pluginDiag = <Map<String, Object?>>[];
      if (includePlugins) {
        for (final s in app.plugins) {
          if (source.isNotEmpty && s.id != source) continue;
          final diag = app.existingPluginDiagnostics(s.dir);
          final entries = diag?.entries ?? const [];
          final take = n == 0 ? 0 : (n > 100 ? n : 100);
          final tail = entries.skip(entries.length > take ? entries.length - take : 0);
          pluginDiag.add({
            'id': s.id,
            'name': s.info.name,
            'dir': s.dir,
            'running': s.stopped == null,
            if (s.stopped != null) 'stopped': s.stopped,
            'entryCount': entries.length,
            'diagnostics': [
              for (final e in tail)
                PluginDiagnostics.entryText(e, _fmtTime).trimRight(),
            ],
          });
        }
        if (source.isNotEmpty && pluginDiag.isEmpty) {
          // Source may be disabled or failed to load; report it from the error map.
          final disabled = app.disabledPlugins.values.where((m) => m.id == source);
          if (disabled.isEmpty && !app.pluginErrors.containsKey(source)) {
            throw ArgumentError(
              'Unknown plugin source "$source". Known: ${[
                for (final s in app.plugins) s.id,
                for (final m in app.disabledPlugins.values) m.id,
              ].join(', ')}.',
            );
          }
        }
      }

      final err = lastError;
      final stack = lastErrorStack;
      final memory = <String, Object?>{};
      try {
        memory['rssMB'] = _mb(ProcessInfo.currentRss);
        memory['maxRssMB'] = _mb(ProcessInfo.maxRss);
      } catch (_) {}

      return {
        'ok': true,
        'debugEnabled': debugEnabled,
        'logFile': debugLogFilePath,
        'appLogPath': AppLog.path,
        'appLogDir': AppLog.dir,
        'app': {
          'version': appVersion,
          'path': app.path,
          'nowPlaying': app.npOpen,
          'npTab': app.npTab.name,
          'playing': app.playing,
          'volume': app.volume,
          'activeSource': app.sourceId,
          'tvLayout': tvLayout,
        },
        if (memory.isNotEmpty) 'memory': memory,
        'ringSize': ring.length,
        'ringCapacity': debugRingCapacity,
        'lastError': err == null
            ? null
            : {
                'message': err,
                'at': lastErrorAt?.toIso8601String(),
                if (stack != null && stack.isNotEmpty)
                  'stack': stack.length > 4000
                      ? '…${stack.substring(stack.length - 4000)}'
                      : stack,
              },
        if (includeNet) 'net': debugNetRecent,
        if (includeNet) 'inflight': debugInflight,
        'pluginErrors': app.pluginErrors,
        'log': logLines,
        if (includePlugins) 'plugins': pluginDiag,
      };
    },
  ),
  McpTool(
    name: 'set_debug_mode',
    category: 'debug',
    readOnly: false,
    idempotent: true,
    mutatesData: true,
    description:
        'Turn the on-device debug mode on or off. When on, the app writes verbose logs to the ring buffer, logcat '
        '(YPM_DEBUG), app.log and debug-log.txt, and the debug overlay becomes available (also toggled on the TV with '
        'F12 / INFO, double MENU or long MENU). Persisted across restarts.',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'enabled': {
          'type': 'boolean',
          'description': 'true to enable debug mode, false to disable.',
        },
      },
      'required': ['enabled'],
      'additionalProperties': false,
    },
    handler: (args, ctx) async {
      final on = _asBool(args['enabled'], 'enabled');
      setDebugEnabled(on, supportDir: AppState.supportDir());
      return {
        'ok': true,
        'debugEnabled': debugEnabled,
        'logFile': debugLogFilePath,
      };
    },
  ),
];
