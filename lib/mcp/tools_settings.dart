// MCP tools for reading and changing app settings: appearance, TV mode,
// playback options, equalizer, audio buffer tuning, cache, sleep timer,
// MCP server config and plugin settings (including NetEase audio quality).

import '../debug.dart';
import '../l10n/l10n.dart';
import '../motion.dart';
import '../music/eq.dart';
import '../music/models.dart' show Account, Setting;
import '../music/replay_gain.dart';
import '../plugin/manifest.dart';
import '../plugin/plugin_source.dart';
import '../state.dart';
import '../theme.dart' show swatchKeys;
import '../tv.dart';
import '../ui/frame_clock.dart';
import '../version.dart';
import 'tool_registry.dart';

String _str(Map<String, Object?> args, String key) {
  final v = args[key];
  return v is String ? v.trim() : '';
}

String _asString(Object? v, String name) {
  if (v is String) return v.trim();
  throw ArgumentError('"$name" must be a string.');
}

T? _firstWhereOrNull<T>(Iterable<T> it, bool Function(T) test) {
  for (final x in it) {
    if (test(x)) return x;
  }
  return null;
}

bool _asBool(Object? v, String name) {
  if (v is bool) return v;
  if (v is num) {
    if (v == 1) return true;
    if (v == 0) return false;
  }
  if (v is String) {
    switch (v.trim().toLowerCase()) {
      case 'true':
      case 'on':
      case 'yes':
      case '1':
        return true;
      case 'false':
      case 'off':
      case 'no':
      case '0':
        return false;
    }
  }
  throw ArgumentError('"$name" must be a boolean (true/false).');
}

num _asNum(Object? v, String name) {
  if (v is num) return v;
  if (v is String) {
    final n = num.tryParse(v.trim());
    if (n != null) return n;
  }
  throw ArgumentError('"$name" must be a number.');
}

int _asInt(Object? v, String name) {
  final n = _asNum(v, name);
  if (n != n.roundToDouble()) {
    throw ArgumentError('"$name" must be an integer.');
  }
  return n.toInt();
}

Map<String, Object?> _mcpSummary(AppState app) {
  final c = app.mcp.config;
  final counts = app.mcp.toolCounts;
  return {
    'enabled': c.enabled,
    'port': c.port,
    'lan': c.lan,
    'lazyLoading': c.lazyLoading,
    'readOnly': c.readOnly,
    'requireAuth': c.requireAuth,
    'running': app.mcp.running,
    'error': app.mcp.error,
    'sessions': app.mcp.sessionCount,
    'toolCounts': {
      'core': counts.core,
      'lazy': counts.lazy,
      'total': counts.total,
    },
  };
}

Map<String, Object?> _eqSummary(EqSettings eq) => {
  'enabled': eq.enabled,
  'preset': eq.preset.name,
  'presets': [for (final p in EqPreset.values) p.name],
  'custom': eq.custom,
  'gains': eq.gains,
  'active': eq.active,
};

Map<String, Object?>? _accountSummary(Account? a) =>
    a == null ? null : {'id': a.id, 'name': a.name};

String _describeSettingValue(Setting d, String value) =>
    d.type == 'password' && value.isNotEmpty ? '***' : value;

Map<String, Object?> _settingSchema(Setting d, String value) => {
  'key': d.key,
  'label': d.label,
  'type': d.type,
  'help': d.help,
  if (d.link.isNotEmpty) 'link': d.link,
  'default': _describeSettingValue(d, d.defaultValue),
  'value': _describeSettingValue(d, value),
  if (d.options.isNotEmpty)
    'options': [
      for (final o in d.options) {'value': o.value, 'label': o.label},
    ],
  if (d.op.isNotEmpty) 'op': d.op,
};

({String id, PluginSource? running, PluginManifest manifest}) _findPlugin(
  AppState app,
  String id,
) {
  for (final s in app.plugins) {
    if (s.id == id) return (id: id, running: s, manifest: s.manifest);
  }
  for (final m in app.disabledPlugins.values) {
    if (m.id == id) return (id: id, running: null, manifest: m);
  }
  final known = [
    for (final s in app.plugins) s.id,
    for (final m in app.disabledPlugins.values) m.id,
  ];
  throw ArgumentError(
    'Unknown plugin "$id". Known plugins: ${known.isEmpty ? '(none)' : known.join(', ')}.',
  );
}

String _coerceSettingValue(Setting d, Object? raw) {
  final String v;
  if (raw == null) {
    throw ArgumentError('Value for "${d.key}" must not be null.');
  } else if (raw is bool) {
    v = raw ? 'true' : 'false';
  } else if (raw is num) {
    v = raw.toString();
  } else if (raw is String) {
    v = raw;
  } else {
    throw ArgumentError('Value for "${d.key}" must be a string or boolean.');
  }
  if (d.type == 'boolean' && v != 'true' && v != 'false') {
    throw ArgumentError(
      'Setting "${d.key}" is boolean: pass true or false (as string or boolean).',
    );
  }
  if (d.type == 'select' &&
      d.options.isNotEmpty &&
      !d.options.any((o) => o.value == v)) {
    final allowed = d.options
        .map((o) => '"${o.value}" (${o.label})')
        .join(', ');
    throw ArgumentError(
      'Invalid value "$v" for "${d.key}". Allowed: $allowed.',
    );
  }
  return v;
}

Future<Map<String, Object?>> _applySetting(
  AppState app,
  String key,
  Object? raw,
) async {
  switch (key) {
    case 'tvMode':
      final v = _asString(raw, key).toLowerCase();
      if (!const {'auto', 'on', 'off'}.contains(v)) {
        throw ArgumentError('tvMode must be auto, on or off.');
      }
      await app.setTvMode(v);
      return {'ok': true, 'key': key, 'value': app.tvMode};
    case 'reduceMotion':
      final String v;
      if (raw is bool) {
        v = raw ? kReduceMotionOn : kReduceMotionOff;
      } else {
        v = raw.toString().trim().toLowerCase();
      }
      if (!const {kReduceMotionAuto, kReduceMotionOn, kReduceMotionOff}.contains(v)) {
        throw ArgumentError('reduceMotion must be auto, on or off.');
      }
      setReduceMotionPref(v);
      FrameClock.instance.resync();
      app.update(() {});
      return {
        'ok': true,
        'key': key,
        'value': reduceMotionPref,
        'effective': reduceMotion,
      };
    case 'theme':
      final v = raw.toString().trim().toLowerCase();
      if (!const {'system', 'light', 'dark'}.contains(v)) {
        throw ArgumentError('theme must be system, light or dark.');
      }
      app.setThemeMode(v);
      return {
        'ok': true,
        'key': key,
        'value': app.themeMode,
        'dark': app.isDark,
      };
    case 'swatch':
      int index;
      if (raw is num && raw == raw.roundToDouble()) {
        index = raw.toInt();
      } else if (raw is String) {
        final s = raw.trim().toLowerCase();
        index = swatchKeys.indexOf(s);
        if (index < 0) index = int.tryParse(s) ?? -1;
      } else {
        index = -1;
      }
      if (index < 0 || index >= swatchKeys.length) {
        throw ArgumentError(
          'swatch must be an index 0..${swatchKeys.length - 1} or one of ${swatchKeys.join(', ')}.',
        );
      }
      app.setSwatch(index);
      return {
        'ok': true,
        'key': key,
        'value': app.swatch,
        'swatchKey': swatchKeys[app.swatch],
      };
    case 'language':
      final code = raw.toString().trim();
      final match = _firstWhereOrNull(AppLanguage.values, (l) => l.code == code);
      if (match == null) {
        throw ArgumentError(
          'Unsupported language "$code". Supported: ${AppLanguage.values.map((l) => l.code).join(', ')}.',
        );
      }
      app.setLang(match.code);
      return {'ok': true, 'key': key, 'value': app.lang};
    case 'debug':
      final on = _asBool(raw, key);
      setDebugEnabled(on, supportDir: AppState.supportDir());
      return {'ok': true, 'key': key, 'value': debugEnabled};
    case 'gainMode':
      final name = raw.toString().trim();
      final match = _firstWhereOrNull(GainMode.values, (g) => g.name == name);
      if (match == null) {
        throw ArgumentError(
          'gainMode must be one of ${GainMode.values.map((g) => g.name).join(', ')}.',
        );
      }
      app.setGainMode(match);
      return {'ok': true, 'key': key, 'value': app.gainMode.name};
    case 'eq':
      if (raw is! Map) {
        throw ArgumentError(
          'eq must be an object like {"enabled": true, "preset": "rock", "custom": [0,0,...]}.',
        );
      }
      final map = raw.cast<String, Object?>();
      final unknown = map.keys
          .where((k) => !const {'enabled', 'preset', 'custom'}.contains(k))
          .toList();
      if (unknown.isNotEmpty) {
        throw ArgumentError(
          'Unknown eq field(s): ${unknown.join(', ')}. Supported: enabled, preset, custom.',
        );
      }
      EqPreset? preset;
      if (map.containsKey('preset')) {
        final name = map['preset'].toString().trim();
        preset = _firstWhereOrNull(EqPreset.values, (p) => p.name == name);
        if (preset == null) {
          throw ArgumentError(
            'eq.preset must be one of ${EqPreset.values.map((p) => p.name).join(', ')}.',
          );
        }
      }
      List<double>? custom;
      if (map.containsKey('custom')) {
        final list = map['custom'];
        if (list is! List || list.length != eqBands.length) {
          throw ArgumentError(
            'eq.custom must be a list of ${eqBands.length} gains in dB (-$eqMaxDb..$eqMaxDb).',
          );
        }
        custom = [
          for (final g in list)
            _asNum(g, 'eq.custom').toDouble().clamp(-eqMaxDb, eqMaxDb),
        ];
      }
      final eq = app.eq.copyWith(
        enabled: map.containsKey('enabled')
            ? _asBool(map['enabled'], 'eq.enabled')
            : null,
        preset: preset,
        custom: custom,
      );
      app.setEq(eq);
      return {'ok': true, 'key': key, 'value': _eqSummary(app.eq)};
    case 'sleepTimerMinutes':
      final num minutes;
      if (raw == null || raw == false) {
        minutes = 0;
      } else if (raw is String && const {'off', 'none', 'cancel', ''}.contains(raw.trim().toLowerCase())) {
        minutes = 0;
      } else {
        minutes = _asNum(raw, key);
      }
      if (minutes < 0) {
        throw ArgumentError('sleepTimerMinutes must be >= 0 (0 turns it off).');
      }
      app.setSleepTimer(
        minutes == 0 ? null : Duration(milliseconds: (minutes * 60000).round()),
      );
      return {
        'ok': true,
        'key': key,
        'value': minutes == 0 ? null : minutes,
        'sleepOn': app.sleepOn,
        'sleepLeftSeconds': app.sleepLeft?.inSeconds,
      };
    case 'sleepAfterTrack':
      final on = _asBool(raw, key);
      if (on) {
        app.setSleepAfterTrack();
      } else {
        app.setSleepTimer(null);
      }
      return {
        'ok': true,
        'key': key,
        'value': app.sleepAfterTrack,
        'sleepOn': app.sleepOn,
      };
    case 'libraryDefaultTab':
      final name = raw.toString().trim();
      final match = _firstWhereOrNull(LibraryDefaultTab.values, (t) => t.name == name);
      if (match == null) {
        throw ArgumentError(
          'libraryDefaultTab must be one of ${LibraryDefaultTab.values.map((t) => t.name).join(', ')}.',
        );
      }
      app.setLibraryDefaultTab(match);
      return {'ok': true, 'key': key, 'value': app.libraryDefaultTab.name};
    case 'lyricTranslation':
      // Explicit translation choice for the current track only (true / false
      // / null = default: off for English, on for other languages). Not
      // saved anywhere; the next track resolves its own default.
      final v = raw == null ? null : _asBool(raw, key);
      app.setLyricTranslation(v);
      return {
        'ok': true,
        'key': key,
        'value': app.lyricTranslation,
        'effective': app.lyricTranslationForTrack,
      };
    case 'keepRunning':
      app.keepRunning = _asBool(raw, key);
      app.notifyListeners();
      return {'ok': true, 'key': key, 'value': app.keepRunning};
    case 'miniLyric':
      app.miniLyric = _asBool(raw, key);
      app.notifyListeners();
      return {'ok': true, 'key': key, 'value': app.miniLyric};
    case 'trackChangeNotification':
      app.setTrackChangeNotification(_asBool(raw, key));
      return {
        'ok': true,
        'key': key,
        'value': app.trackChangeNotification,
      };
    case 'audioPerf':
      if (raw is! Map) {
        throw ArgumentError(
          'audioPerf must be an object with any of: ${app.audioTuning.toJson().keys.join(', ')}.',
        );
      }
      final map = raw.cast<String, Object?>();
      final current = app.audioTuning;
      final allowed = current.toJson().keys.toSet();
      final unknown = map.keys.where((k) => !allowed.contains(k)).toList();
      if (unknown.isNotEmpty) {
        throw ArgumentError(
          'Unknown audioPerf field(s): ${unknown.join(', ')}. Supported: ${allowed.join(', ')}.',
        );
      }
      final next = current.copyWith(
        readAheadSecs: map.containsKey('readAheadSecs')
            ? _asInt(map['readAheadSecs'], 'readAheadSecs')
            : null,
        maxBufferMB: map.containsKey('maxBufferMB')
            ? _asInt(map['maxBufferMB'], 'maxBufferMB')
            : null,
        backBufferMB: map.containsKey('backBufferMB')
            ? _asInt(map['backBufferMB'], 'backBufferMB')
            : null,
        prefetchUrls: map.containsKey('prefetchUrls')
            ? _asInt(map['prefetchUrls'], 'prefetchUrls')
            : null,
        prefetchAudio: map.containsKey('prefetchAudio')
            ? _asInt(map['prefetchAudio'], 'prefetchAudio')
            : null,
        audioBufferMs: map.containsKey('audioBufferMs')
            ? _asInt(map['audioBufferMs'], 'audioBufferMs')
            : null,
        networkTimeoutSecs: map.containsKey('networkTimeoutSecs')
            ? _asInt(map['networkTimeoutSecs'], 'networkTimeoutSecs')
            : null,
        reconnect: map.containsKey('reconnect')
            ? _asBool(map['reconnect'], 'reconnect')
            : null,
      );
      app.setAudioTuning(next);
      return {'ok': true, 'key': key, 'value': app.audioTuning.toJson()};
    case 'cacheLimitMB':
      final mb = _asNum(raw, key);
      if (mb < 0) throw ArgumentError('cacheLimitMB must be >= 0 (0 = unlimited).');
      await app.setCacheLimitBytes((mb * 1024 * 1024).round());
      return {
        'ok': true,
        'key': key,
        'value': app.cacheLimitBytes,
        'limitBytes': app.cacheLimitBytes,
      };
    case 'cacheLimitBytes':
      final bytes = _asInt(raw, key);
      if (bytes < 0) throw ArgumentError('cacheLimitBytes must be >= 0 (0 = unlimited).');
      await app.setCacheLimitBytes(bytes);
      return {
        'ok': true,
        'key': key,
        'value': app.cacheLimitBytes,
        'limitBytes': app.cacheLimitBytes,
      };
    case 'mcp':
      if (raw is! Map) {
        throw ArgumentError(
          'mcp must be an object with any of: enabled, port, lazyLoading, readOnly, lan, requireAuth.',
        );
      }
      final map = raw.cast<String, Object?>();
      final allowed = const {
        'enabled',
        'port',
        'lazyLoading',
        'readOnly',
        'lan',
        'requireAuth',
      };
      final unknown = map.keys.where((k) => !allowed.contains(k)).toList();
      if (unknown.isNotEmpty) {
        throw ArgumentError(
          'Unknown mcp field(s): ${unknown.join(', ')}. Supported: ${allowed.join(', ')}.',
        );
      }
      final cur = app.mcpConfig;
      final next = cur.copyWith(
        enabled: map.containsKey('enabled')
            ? _asBool(map['enabled'], 'mcp.enabled')
            : null,
        port: map.containsKey('port') ? _asInt(map['port'], 'mcp.port') : null,
        lazyLoading: map.containsKey('lazyLoading')
            ? _asBool(map['lazyLoading'], 'mcp.lazyLoading')
            : null,
        readOnly: map.containsKey('readOnly')
            ? _asBool(map['readOnly'], 'mcp.readOnly')
            : null,
        lan: map.containsKey('lan') ? _asBool(map['lan'], 'mcp.lan') : null,
        requireAuth: map.containsKey('requireAuth')
            ? _asBool(map['requireAuth'], 'mcp.requireAuth')
            : null,
      );
      await app.updateMcpConfig(next);
      return {'ok': true, 'key': key, 'value': _mcpSummary(app)};
    default:
      throw ArgumentError(
        'Unknown setting "$key". Supported: tvMode, reduceMotion, theme, swatch, language, debug, '
        'gainMode, eq, sleepTimerMinutes, sleepAfterTrack, libraryDefaultTab, lyricTranslation, keepRunning, miniLyric, '
        'trackChangeNotification, audioPerf, cacheLimitMB, cacheLimitBytes, mcp.',
      );
  }
}

List<McpTool> buildSettingsTools() => [
  McpTool(
    name: 'get_settings',
    category: 'settings',
    readOnly: true,
    idempotent: true,
    description:
        'Read the current app settings: appearance (theme, swatch, language), TV layout mode, reduced motion, '
        'debug flag, playback (volume, shuffle, repeat, replay gain, equalizer, sleep timer), audio buffer tuning, '
        'UI options, cache usage and MCP server config. Secrets (MCP token, cookies) are never included.',
    inputSchema: const {
      'type': 'object',
      'properties': {},
      'additionalProperties': false,
    },
    handler: (args, ctx) async {
      final app = ctx.app;
      final sizes = await app.cacheSizes();
      final tuning = app.audioTuning;
      return {
        'ok': true,
        'app': {
          'version': appVersion,
          'path': app.path,
          'source': app.sourceId,
          'tvLayout': tvLayout,
          'tvMode': app.tvMode,
          'reduceMotion': {'pref': reduceMotionPref, 'effective': reduceMotion},
          'debugEnabled': debugEnabled,
          'theme': {
            'mode': app.themeMode,
            'dark': app.isDark,
            'swatch': app.swatch,
            'swatchKey': swatchKeys[app.swatch],
          },
          'language': app.lang,
        },
        'playback': {
          'volume': app.volume,
          'muted': app.muted,
          'shuffle': app.shuffle,
          'repeat': app.repeatMode.name,
          'repeats': [for (final r in LoopMode.values) r.name],
          'gainMode': app.gainMode.name,
          'gainModes': [for (final g in GainMode.values) g.name],
          'eq': _eqSummary(app.eq),
          'sleep': {
            'on': app.sleepOn,
            'afterTrack': app.sleepAfterTrack,
            'leftSeconds': app.sleepLeft?.inSeconds,
          },
        },
        'audioTuning': tuning.toJson(),
        'ui': {
          'libraryDefaultTab': app.libraryDefaultTab.name,
          'libraryDefaultTabs': [
            for (final t in LibraryDefaultTab.values) t.name,
          ],
          'lyricTranslation': app.lyricTranslationForTrack,
          'trackKey': app.track.key,
          'keepRunning': app.keepRunning,
          'miniLyric': app.miniLyric,
          'trackChangeNotification': app.trackChangeNotification,
        },
        'cache': {
          'limitBytes': app.cacheLimitBytes,
          'root': app.cacheRoot,
          'sizes': {
            'api': sizes.api,
            'images': sizes.images,
            'audio': sizes.audio,
            'coverColors': sizes.coverColors,
            'total': sizes.total,
          },
        },
        'mcp': _mcpSummary(app),
      };
    },
  ),
  McpTool(
    name: 'set_setting',
    category: 'settings',
    readOnly: false,
    idempotent: true,
    mutatesData: true,
    description:
        'Change one app setting. Keys: tvMode (auto|on|off), reduceMotion (auto|on|off), theme (system|light|dark), '
        'swatch (index or name: ${'lilac, sky, mint, sun, rose, flame'}), language (code: system, zh, zh_Hant, en, ja, ...), '
        'debug (bool), gainMode (off|track|album|smart), eq ({enabled, preset, custom[10]}), '
        'sleepTimerMinutes (number, 0/off cancels), sleepAfterTrack (bool), libraryDefaultTab (playlists|albums|artists|songs), '
        'lyricTranslation (true|false|null — explicit translation choice for the CURRENT track only), '
        'keepRunning (bool), miniLyric (bool), trackChangeNotification (bool), '
        'audioPerf ({readAheadSecs, maxBufferMB, backBufferMB, prefetchUrls, prefetchAudio, audioBufferMs, networkTimeoutSecs, reconnect}), '
        'cacheLimitMB (number, 0 = unlimited), cacheLimitBytes (int), '
        'mcp ({enabled, port, lazyLoading, readOnly, lan, requireAuth}).',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'key': {
          'type': 'string',
          'description':
              'Setting key: tvMode, reduceMotion, theme, swatch, language, debug, gainMode, eq, '
              'sleepTimerMinutes, sleepAfterTrack, libraryDefaultTab, lyricTranslation, keepRunning, miniLyric, '
              'trackChangeNotification, audioPerf, cacheLimitMB, cacheLimitBytes, mcp.',
        },
        'value': {
          'description':
              'New value (string, number, boolean or object depending on the key).',
        },
      },
      'required': ['key'],
      'additionalProperties': false,
    },
    handler: (args, ctx) async {
      final key = _str(args, 'key');
      if (key.isEmpty) throw ArgumentError('key is required.');
      if (!args.containsKey('value')) {
        throw ArgumentError('value is required.');
      }
      return _applySetting(ctx.app, key, args['value']);
    },
  ),
  McpTool(
    name: 'clear_cache',
    category: 'settings',
    readOnly: false,
    idempotent: true,
    destructive: true,
    mutatesData: true,
    description:
        'Clear local disk caches (api responses, images, audio downloads, cover colors). Omit categories to clear all. '
        'Returns before/after cache sizes. Clearing audio may interrupt buffered playback.',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'categories': {
          'type': 'array',
          'items': {
            'type': 'string',
            'enum': ['api', 'images', 'audio', 'coverColors'],
          },
          'description':
              'Cache categories to clear; omit to clear all four. Accepts aliases: covers/cover_colors/covercolor → coverColors.',
        },
      },
      'additionalProperties': false,
    },
    handler: (args, ctx) async {
      final app = ctx.app;
      final raw = args['categories'];
      final names = <String>[];
      if (raw is List) {
        for (final x in raw) {
          names.add('$x'.trim());
        }
      } else if (raw is String && raw.trim().isNotEmpty) {
        names.addAll(raw.split(',').map((s) => s.trim()));
      }
      final selected = <CacheCategory>{};
      for (final n in names) {
        final lower = n.toLowerCase().replaceAll('_', '').replaceAll('-', '');
        final cat = switch (lower) {
          'api' => CacheCategory.api,
          'images' || 'image' => CacheCategory.images,
          'audio' || 'audiofiles' => CacheCategory.audio,
          'covercolors' || 'covers' || 'covercolor' || 'colors' => CacheCategory.coverColors,
          _ => null,
        };
        if (cat == null) {
          throw ArgumentError(
            'Unknown cache category "$n". Use api, images, audio, coverColors.',
          );
        }
        selected.add(cat);
      }
      final before = await app.cacheSizes();
      await app.clearCache(categories: selected.isEmpty ? null : selected);
      final after = await app.cacheSizes();
      final targets = selected.isEmpty ? CacheCategory.values.toSet() : selected;
      return {
        'ok': true,
        'cleared': [for (final c in targets) c.name],
        'before': {
          'api': before.api,
          'images': before.images,
          'audio': before.audio,
          'coverColors': before.coverColors,
          'total': before.total,
        },
        'after': {
          'api': after.api,
          'images': after.images,
          'audio': after.audio,
          'coverColors': after.coverColors,
          'total': after.total,
        },
        'freedBytes': before.total - after.total,
      };
    },
  ),
  McpTool(
    name: 'get_plugins',
    category: 'settings',
    readOnly: true,
    idempotent: true,
    description:
        'List installed plugins (music sources): running plugins with version, supported ops, logged-in account and '
        'settings count, plus disabled plugins and load errors.',
    inputSchema: const {
      'type': 'object',
      'properties': {},
      'additionalProperties': false,
    },
    handler: (args, ctx) async {
      final app = ctx.app;
      return {
        'ok': true,
        'activeSource': app.sourceId,
        'plugins': [
          for (final s in app.plugins)
            {
              'id': s.id,
              'name': s.info.name,
              'version': s.info.version,
              'dir': s.dir,
              'enabled': true,
              'running': s.stopped == null,
              if (s.stopped != null) 'stopped': s.stopped,
              'active': s.id == app.sourceId,
              'account': _accountSummary(app.accounts[s.id]),
              'ops': (s.ops.toList()..sort()),
              'settingsCount': s.info.settings.length,
            },
        ],
        'disabled': [
          for (final e in app.disabledPlugins.entries)
            {
              'id': e.value.id,
              'name': e.value.info.name,
              'version': e.value.info.version,
              'dir': e.key,
              'enabled': false,
              'settingsCount': e.value.info.settings.length,
            },
        ],
        'errors': app.pluginErrors,
      };
    },
  ),
  McpTool(
    name: 'set_plugin_enabled',
    category: 'settings',
    readOnly: false,
    idempotent: true,
    mutatesData: true,
    description:
        'Enable or disable an installed plugin by id. Disabling the active music source switches back to local music. '
        'Reloads plugins, so the call can take a moment.',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'id': {'type': 'string', 'description': 'Plugin id, e.g. "youradoptyd.netease".'},
        'enabled': {'type': 'boolean', 'description': 'true to enable, false to disable.'},
      },
      'required': ['id', 'enabled'],
      'additionalProperties': false,
    },
    handler: (args, ctx) async {
      final app = ctx.app;
      final id = _str(args, 'id');
      if (id.isEmpty) throw ArgumentError('id is required.');
      final enabled = _asBool(args['enabled'], 'enabled');
      _findPlugin(app, id);
      await app.setPluginEnabled(id, enabled);
      final exists = app.plugins.any((s) => s.id == id);
      final disabled = app.disabledPlugins.values.any((m) => m.id == id);
      return {
        'ok': true,
        'id': id,
        'enabled': enabled,
        'loaded': exists,
        'disabled': disabled,
        'activeSource': app.sourceId,
      };
    },
  ),
  McpTool(
    name: 'get_plugin_settings',
    category: 'settings',
    readOnly: true,
    idempotent: true,
    description:
        'Read the settings schema and current values of a plugin (defaults to the active source, e.g. the NetEase plugin: '
        'audio quality, login method, scrobble, lyric translation, tabs). Password values are masked as "***".',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'source': {
          'type': 'string',
          'description': 'Plugin/source id; defaults to the active music source.',
        },
      },
      'additionalProperties': false,
    },
    handler: (args, ctx) async {
      final app = ctx.app;
      var id = _str(args, 'source');
      if (id.isEmpty) id = app.sourceId;
      final found = _findPlugin(app, id);
      final info = found.manifest.info;
      final running = found.running;
      return {
        'ok': true,
        'source': id,
        'name': info.name,
        'version': info.version,
        'active': id == app.sourceId,
        'enabled': running != null,
        'running': running != null && running.stopped == null,
        if (running?.stopped != null) 'stopped': running!.stopped,
        'settings': [
          for (final d in info.settings)
            _settingSchema(d, running?.setting(d.key) ?? d.defaultValue),
        ],
      };
    },
  ),
  McpTool(
    name: 'set_plugin_setting',
    category: 'settings',
    readOnly: false,
    idempotent: true,
    mutatesData: true,
    description:
        'Change one or more settings of a running plugin. Examples: set the NetEase audio quality with '
        'source:"youradoptyd.netease", key:"quality", value:"lossless" (or standard/higher/exhigh/hires/jyeffect/sky/dolby/jymaster, '
        'or "" to follow the player); enable comments with key:"showComments", value:true. '
        'Pass either key+value or settings:{key:value,...}. Settings apply immediately.',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'source': {
          'type': 'string',
          'description': 'Plugin/source id; defaults to the active music source.',
        },
        'key': {'type': 'string', 'description': 'Setting key (when setting a single value).'},
        'value': {
          'description': 'New value: string, boolean or number.',
        },
        'settings': {
          'type': 'object',
          'description': 'Map of key → value to change several settings at once.',
          'additionalProperties': true,
        },
      },
      'additionalProperties': false,
    },
    handler: (args, ctx) async {
      final app = ctx.app;
      var id = _str(args, 'source');
      if (id.isEmpty) id = app.sourceId;
      final found = _findPlugin(app, id);
      final running = found.running;
      if (running == null) {
        throw ArgumentError(
          'Plugin "$id" is disabled. Enable it first with set_plugin_enabled(id:"$id", enabled:true).',
        );
      }
      if (running.stopped != null) {
        throw ArgumentError(
          'Plugin "$id" is not running (${running.stopped}). Re-enable it or restart the app.',
        );
      }
      final info = running.info;
      final raw = <String, Object?>{};
      final map = args['settings'];
      if (map is Map) {
        for (final e in map.entries) {
          raw['${e.key}'] = e.value;
        }
      }
      final singleKey = _str(args, 'key');
      if (singleKey.isNotEmpty) {
        if (!args.containsKey('value')) {
          throw ArgumentError('value is required when key is given.');
        }
        raw[singleKey] = args['value'];
      }
      if (raw.isEmpty) {
        throw ArgumentError('Provide key + value, or settings:{...}.');
      }
      final known = {for (final d in info.settings) d.key: d};
      final values = <String, String>{};
      for (final e in raw.entries) {
        final d = known[e.key];
        if (d == null) {
          throw ArgumentError(
            'Plugin "$id" has no setting "${e.key}". Available: ${known.isEmpty ? '(none)' : known.keys.join(', ')}.',
          );
        }
        values[d.key] = _coerceSettingValue(d, e.value);
      }
      await app.setPluginSettings(running, values);
      return {
        'ok': true,
        'source': id,
        'applied': {
          for (final e in values.entries)
            e.key: _describeSettingValue(known[e.key]!, running.setting(e.key)),
        },
        'current': {
          for (final k in values.keys)
            k: _describeSettingValue(known[k]!, running.setting(k)),
        },
      };
    },
  ),
];
