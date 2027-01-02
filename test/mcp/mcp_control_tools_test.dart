import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/mcp/config.dart';
import 'package:yesplaymusic/mcp/tool_registry.dart';
import 'package:yesplaymusic/mcp/tools_core.dart';
import 'package:yesplaymusic/mcp/tools_source.dart';
import 'package:yesplaymusic/music/eq.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/music/source.dart';
import 'package:yesplaymusic/state.dart';
import 'package:yesplaymusic/version.dart';

class _FakeSource extends Source {
  _FakeSource({required this.ops})
    : info = const m.SourceInfo(id: 'fake', name: 'Fake Music');

  @override
  final m.SourceInfo info;

  @override
  final Set<String> ops;
}

Future<({Map<String, Object?> json, bool isError})> _call(
  McpToolRegistry reg,
  String name,
  Map<String, Object?> args,
  AppState app,
  McpConfig config,
  McpSession session,
) async {
  final res = await reg.callTool(name, args, app, config, session);
  final text = ((res['content'] as List).first as Map)['text'] as String;
  final decoded = jsonDecode(text);
  return (
    json: decoded is Map ? decoded.cast<String, Object?>() : {'value': decoded},
    isError: res['isError'] == true,
  );
}

List<String> _names(Map<String, Object?> json) => [
  for (final t in json['tools'] as List) (t as Map)['name'] as String,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppState app;
  late McpConfig lazyConfig;
  late McpToolRegistry reg;

  setUp(() {
    app = AppState();
    app.sources.add(
      _FakeSource(
        ops: {
          Op.search,
          Op.lyrics,
          Op.playlists,
          Op.createPlaylist,
          Op.deletePlaylist,
        },
      ),
    );
    app.setSource('fake');
    lazyConfig = const McpConfig(enabled: false, lazyLoading: true);
    reg = McpToolRegistry([...buildCoreTools(), ...buildLazyTools()]);
  });

  tearDown(() => app.dispose());

  test('core tools include press_key/get_ui_state/navigate_to; control tools are lazy', () {
    final tools = reg.listTools(app, lazyConfig, McpSession('s'));
    final names = [for (final t in tools) t['name'] as String];
    expect(
      names,
      containsAll([
        'get_now_playing',
        'control_playback',
        'search_music',
        'play_tracks',
        'manage_queue',
        'ypm_discover_tools',
        'ypm_call_tool',
        'navigate_to',
        'press_key',
        'get_ui_state',
      ]),
    );
    for (final lazy in [
      'input_text',
      'dismiss_overlay',
      'get_settings',
      'set_setting',
      'clear_cache',
      'get_plugins',
      'set_plugin_enabled',
      'get_plugin_settings',
      'set_plugin_setting',
      'get_debug_info',
      'set_debug_mode',
      'get_lyrics',
    ]) {
      expect(names, isNot(contains(lazy)), reason: '$lazy must stay lazy');
    }

    final full = reg.listTools(
      app,
      lazyConfig.copyWith(lazyLoading: false),
      McpSession('s'),
    );
    final fullNames = [for (final t in full) t['name'] as String];
    expect(
      fullNames,
      containsAll([
        'press_key',
        'input_text',
        'get_settings',
        'set_setting',
        'get_debug_info',
        'set_plugin_setting',
        'get_lyrics',
      ]),
    );
    expect(fullNames, isNot(contains('ypm_discover_tools')));
    expect(fullNames, isNot(contains('ypm_call_tool')));
  });

  test('default discover returns collapsed catalog by category without unlocking', () {
    final session = McpSession('s');
    final json = reg.discoverTools(app, lazyConfig, session);
    expect(json['collapsed'], true);
    expect(json['verbose'], 'brief');
    expect(json['matchedCount'], 0);
    expect(json.containsKey('tools'), isFalse);
    expect(json.containsKey('unlockedInSession'), isFalse);
    expect(session.enabledTools, isEmpty);
    expect(session.enabledCategories, isEmpty);

    final cats = (json['categories'] as Map).cast<String, int>();
    expect(cats['core'], 5);
    expect(cats['ui'], 4);
    expect(cats['settings'], 7);
    expect(cats['debug'], 2);
    expect(cats['navigation'], 1);
    expect(cats['lyrics'], 1);

    expect(
      json['coreTools'],
      containsAll([
        'get_now_playing',
        'control_playback',
        'search_music',
        'play_tracks',
        'manage_queue',
        'navigate_to',
        'press_key',
        'get_ui_state',
      ]),
    );
    expect((json['aliases'] as Map)['playing'], 'core');
    expect((json['aliases'] as Map)['setting'], 'settings');
    expect((json['aliases'] as Map)['dev'], 'debug');
    expect(json['usage'], contains('Catalog collapsed'));
  });

  test('discover accepts category aliases, returns schemas and unlocks lazy tools', () {
    final session = McpSession('s');

    final playing = reg.discoverTools(app, lazyConfig, session, category: 'playing');
    expect(playing['matchedCount'], 5);
    expect(playing['unlockedInSession'], true);
    expect(
      _names(playing),
      unorderedEquals([
        'get_now_playing',
        'control_playback',
        'search_music',
        'play_tracks',
        'manage_queue',
      ]),
    );
    final first = (playing['tools'] as List).first as Map;
    expect(first.containsKey('inputSchema'), true);
    // Core tools are already exposed; only the category alias is remembered.
    expect(session.enabledCategories, contains('core'));
    expect(session.enabledTools, isEmpty);

    final ui = reg.discoverTools(app, lazyConfig, session, category: 'ui');
    expect(
      _names(ui),
      unorderedEquals([
        'press_key',
        'get_ui_state',
        'input_text',
        'dismiss_overlay',
      ]),
    );
    expect(session.enabledCategories, contains('ui'));
    expect(session.enabledTools, {'input_text', 'dismiss_overlay'});
    final listed = [
      for (final t in reg.listTools(app, lazyConfig, session)) t['name'],
    ];
    expect(listed, containsAll(['press_key', 'input_text', 'dismiss_overlay']));
    expect(listed, isNot(contains('get_settings')));

    final settings = reg.discoverTools(
      app,
      lazyConfig,
      session,
      category: 'setting',
    );
    expect(
      _names(settings),
      unorderedEquals([
        'get_settings',
        'set_setting',
        'clear_cache',
        'get_plugins',
        'set_plugin_enabled',
        'get_plugin_settings',
        'set_plugin_setting',
      ]),
    );
    expect(session.enabledCategories, contains('settings'));
    expect(session.enabledTools, contains('set_setting'));

    final byQuery = reg.discoverTools(
      app,
      lazyConfig,
      McpSession('q'),
      query: 'cache',
    );
    expect(_names(byQuery), contains('clear_cache'));
  });

  test('verbose levels: full summaries, dev annotations, debug internals', () {
    final session = McpSession('s');
    final full = reg.discoverTools(
      app,
      lazyConfig,
      session,
      verbose: 'full',
    );
    expect(full['verbose'], 'full');
    expect(full['collapsed'], false);
    final cats = (full['categories'] as Map).cast<String, int>();
    final availableCount = cats.values.fold<int>(0, (a, b) => a + b);
    expect(full['matchedCount'], availableCount);
    final fullTools = full['tools'] as List;
    expect(fullTools.length, availableCount);
    final summary = fullTools.firstWhere(
      (t) => (t as Map)['name'] == 'get_lyrics',
    ) as Map;
    expect(summary.containsKey('inputSchema'), isFalse);
    expect(summary['category'], 'lyrics');
    expect(session.enabledTools, isEmpty);
    expect(session.enabledCategories, isEmpty);
    expect(full.containsKey('unlockedInSession'), isFalse);
    // Unlocking is still opt-in for unfiltered listings.
    final unlocked = reg.discoverTools(
      app,
      lazyConfig,
      McpSession('u'),
      verbose: true,
      enable: true,
      query: 'lyrics',
    );
    expect(unlocked['unlockedInSession'], true);

    final dev = reg.discoverTools(app, lazyConfig, McpSession('d'), verbose: 'dev');
    final devTools = dev['tools'] as List;
    final setSetting = devTools.firstWhere(
      (t) => (t as Map)['name'] == 'set_setting',
    ) as Map;
    expect(setSetting['category'], 'settings');
    expect(setSetting['mutatesData'], true);
    expect(setSetting['readOnly'], false);
    expect((setSetting['inputSchema'] as Map).containsKey('properties'), true);
    expect((setSetting['annotations'] as Map)['readOnlyHint'], false);

    final debug = reg.discoverTools(
      app,
      lazyConfig,
      McpSession('x'),
      verbose: 'debug',
    );
    expect(debug['verbose'], 'debug');
    final registry = debug['registry'] as Map;
    expect(registry['core'], greaterThanOrEqualTo(8));
    expect(registry['meta'], 2);
    expect(registry['readOnlyMode'], false);
    final debugTools = debug['tools'] as List;
    final comments = debugTools.firstWhere(
      (t) => (t as Map)['name'] == 'get_comments',
    ) as Map;
    expect(comments['available'], false);
    expect(comments['requiredOp'], Op.comments);
    final lyrics = debugTools.firstWhere(
      (t) => (t as Map)['name'] == 'get_lyrics',
    ) as Map;
    expect(lyrics['available'], true);
    expect(lyrics['requiredOp'], Op.lyrics);

    expect(
      () => reg.discoverTools(app, lazyConfig, McpSession('y'), verbose: 'wat'),
      throwsArgumentError,
    );
  });

  test('read-only mode hides mutating settings and UI tools', () {
    final ro = lazyConfig.copyWith(readOnly: true);
    expect(reg.isAvailable(reg['set_setting']!, app, ro), isFalse);
    expect(reg.isAvailable(reg['clear_cache']!, app, ro), isFalse);
    expect(reg.isAvailable(reg['set_plugin_enabled']!, app, ro), isFalse);
    expect(reg.isAvailable(reg['set_plugin_setting']!, app, ro), isFalse);
    expect(reg.isAvailable(reg['set_debug_mode']!, app, ro), isFalse);
    expect(reg.isAvailable(reg['get_settings']!, app, ro), isTrue);
    expect(reg.isAvailable(reg['get_debug_info']!, app, ro), isTrue);
    expect(reg.isAvailable(reg['press_key']!, app, ro), isTrue);

    final settings = reg.discoverTools(
      app,
      ro,
      McpSession('s'),
      category: 'settings',
    );
    expect(
      _names(settings),
      unorderedEquals(['get_settings', 'get_plugins', 'get_plugin_settings']),
    );
    final debug = reg.discoverTools(
      app,
      ro,
      McpSession('d'),
      query: 'set_setting',
      verbose: 'debug',
    );
    final entry = (debug['tools'] as List).cast<Map>().single;
    expect(entry['available'], false);

    final counts = reg.counts(app, ro);
    expect(counts.core, greaterThanOrEqualTo(8));
    expect(counts.total, counts.core + counts.lazy);
  });

  test('get_ui_state and get_settings report state without secrets', () async {
    final session = McpSession('s');
    final ui = await _call(reg, 'get_ui_state', {}, app, lazyConfig, session);
    expect(ui.isError, false);
    expect(ui.json['ok'], true);
    expect(ui.json['focus'], isA<Map>());
    expect(ui.json['tvLayout'], isA<bool>());
    expect(ui.json['mcp'], isA<Map>());
    expect((ui.json['mcp'] as Map).containsKey('error'), true);

    final settings = await _call(
      reg,
      'get_settings',
      {},
      app,
      lazyConfig,
      session,
    );
    expect(settings.isError, false);
    expect(settings.json['ok'], true);
    final a = settings.json['app'] as Map;
    expect(a['version'], appVersion);
    expect((a['theme'] as Map).containsKey('swatchKey'), true);
    final playback = settings.json['playback'] as Map;
    expect(playback.containsKey('volume'), true);
    expect(playback.containsKey('eq'), true);
    expect((settings.json['audioTuning'] as Map).containsKey('readAheadSecs'), true);
    expect((settings.json['cache'] as Map).containsKey('sizes'), true);
    final mcp = settings.json['mcp'] as Map;
    expect(mcp.containsKey('token'), isFalse);
    expect(mcp.containsKey('running'), true);
  });

  test('set_setting applies values and rejects bad input', () async {
    final session = McpSession('s');

    Future<({Map<String, Object?> json, bool isError})> set(
      String key,
      Object? value,
    ) => _call(reg, 'set_setting', {'key': key, 'value': value}, app, lazyConfig, session);

    final theme = await set('theme', 'dark');
    expect(theme.isError, false);
    expect(theme.json['value'], 'dark');
    expect(app.themeMode, 'dark');
    expect((await set('theme', 'system')).json['value'], 'system');
    expect((await set('theme', 'sepia')).isError, true);

    final swatch = await set('swatch', 'mint');
    expect(swatch.json['swatchKey'], 'mint');
    expect(app.swatch, 2);
    expect((await set('swatch', 99)).isError, true);

    final lang = await set('language', 'ja');
    expect(lang.json['value'], 'ja');
    expect(app.lang, 'ja');
    expect((await set('language', 'xx')).isError, true);

    final gain = await set('gainMode', 'album');
    expect(gain.json['value'], 'album');
    expect(app.gainMode.name, 'album');
    expect((await set('gainMode', 'loud')).isError, true);

    final eq = await set('eq', {
      'enabled': true,
      'preset': 'rock',
    });
    expect(eq.isError, false);
    expect(app.eq.enabled, true);
    expect(app.eq.preset, EqPreset.rock);
    expect((await set('eq', {'preset': 'nope'})).isError, true);
    expect((await set('eq', {'custom': [1, 2]})).isError, true);

    final tuning = await set('audioPerf', {'maxBufferMB': 999, 'reconnect': false});
    expect(tuning.isError, false);
    expect(app.audioTuning.maxBufferMB, 256);
    expect(app.audioTuning.reconnect, false);
    expect((await set('audioPerf', {'bogus': 1})).isError, true);

    // Default library page: 歌单 first; every tab accepted, junk rejected.
    expect(app.libraryDefaultTab, LibraryDefaultTab.playlists);
    final tab = await set('libraryDefaultTab', 'albums');
    expect(tab.json['value'], 'albums');
    expect(app.libraryDefaultTab, LibraryDefaultTab.albums);
    expect((await set('libraryDefaultTab', 'artists')).json['value'], 'artists');
    expect((await set('libraryDefaultTab', 'playlists')).json['value'], 'playlists');
    expect((await set('libraryDefaultTab', 'songs')).json['value'], 'songs');
    expect((await set('libraryDefaultTab', 'nope')).isError, true);
    await set('libraryDefaultTab', 'albums');

    // Lyric translation: explicit per-track override via MCP; null clears it.
    expect((await set('lyricTranslation', true)).json['value'], true);
    expect(app.lyricTranslation, true);
    expect(app.lyricTranslationForTrack, true);
    expect((await set('lyricTranslation', false)).json['value'], false);
    expect(app.lyricTranslationForTrack, false);
    expect((await set('lyricTranslation', null)).json['value'], isNull);
    expect(app.lyricTranslationForTrack, isNull);
    // Garbage that is not a boolean is rejected and leaves the choice alone.
    expect((await set('lyricTranslation', ['x'])).isError, true);
    expect(app.lyricTranslationForTrack, isNull);
    expect((await set('trackChangeNotification', false)).json['value'], false);
    expect((await set('keepRunning', false)).json['value'], false);
    expect((await set('miniLyric', true)).json['value'], true);

    final reduce = await set('reduceMotion', 'on');
    expect(reduce.json['value'], 'on');
    expect(reduce.json['effective'], true);
    await set('reduceMotion', 'auto');

    final sleep = await set('sleepTimerMinutes', 30);
    expect(sleep.json['sleepOn'], true);
    expect(app.sleepOn, true);
    final sleepOff = await set('sleepTimerMinutes', 0);
    expect(sleepOff.json['sleepOn'], false);
    expect(app.sleepOn, false);
    final afterTrack = await set('sleepAfterTrack', true);
    expect(afterTrack.json['value'], true);
    expect(app.sleepAfterTrack, true);
    await set('sleepAfterTrack', false);

    final mcp = await set('mcp', {'lazyLoading': false});
    expect(mcp.isError, false);
    expect(app.mcpConfig.lazyLoading, false);
    expect((mcp.json['value'] as Map).containsKey('token'), isFalse);
    expect((await set('mcp', {'token': 'x'})).isError, true);

    final unknown = await set('nope', 1);
    expect(unknown.isError, true);
    expect(unknown.json['error'], contains('Unknown setting'));

    final missing = await _call(
      reg,
      'set_setting',
      {'key': 'theme'},
      app,
      lazyConfig,
      session,
    );
    expect(missing.isError, true);
  });

  test('clear_cache validates categories and clears selected caches', () async {
    final session = McpSession('s');
    final bad = await _call(
      reg,
      'clear_cache',
      {
        'categories': ['bogus'],
      },
      app,
      lazyConfig,
      session,
    );
    expect(bad.isError, true);
    expect(bad.json['error'], contains('Unknown cache category'));

    final ok = await _call(
      reg,
      'clear_cache',
      {
        'categories': ['images', 'cover_colors'],
      },
      app,
      lazyConfig,
      session,
    );
    expect(ok.isError, false);
    expect(ok.json['cleared'], ['images', 'coverColors']);
    expect(ok.json['freedBytes'], isA<int>());
  });

  test('plugin tools validate ids and expose settings schemas', () async {
    final session = McpSession('s');
    final plugins = await _call(reg, 'get_plugins', {}, app, lazyConfig, session);
    expect(plugins.isError, false);
    expect(plugins.json['ok'], true);
    expect(plugins.json['plugins'], isA<List>());
    expect(plugins.json['disabled'], isA<List>());

    final missing = await _call(
      reg,
      'get_plugin_settings',
      {'source': 'nope'},
      app,
      lazyConfig,
      session,
    );
    expect(missing.isError, true);
    expect(missing.json['error'], contains('Unknown plugin'));

    final enableBad = await _call(
      reg,
      'set_plugin_enabled',
      {'id': 'nope', 'enabled': true},
      app,
      lazyConfig,
      session,
    );
    expect(enableBad.isError, true);

    final setBad = await _call(
      reg,
      'set_plugin_setting',
      {'source': 'nope', 'key': 'quality', 'value': 'lossless'},
      app,
      lazyConfig,
      session,
    );
    expect(setBad.isError, true);
  });

  test('debug mode tools toggle and report diagnostics', () async {
    final session = McpSession('s');
    final before = await _call(reg, 'get_debug_info', {}, app, lazyConfig, session);
    expect(before.isError, false);
    expect(before.json['ok'], true);
    expect(before.json['ringCapacity'], 500);
    expect(before.json['memory'], isA<Map>());

    try {
      final on = await _call(
        reg,
        'set_debug_mode',
        {'enabled': true},
        app,
        lazyConfig,
        session,
      );
      expect(on.isError, false);
      expect(on.json['debugEnabled'], true);
      final info = await _call(
        reg,
        'get_debug_info',
        {'lines': 20, 'includeNet': true},
        app,
        lazyConfig,
        session,
      );
      expect(info.isError, false);
      expect(info.json['debugEnabled'], true);
      expect(info.json['logFile'], contains('debug-log.txt'));
      expect(info.json['log'], isA<List>());
      expect((info.json['log'] as List), isNotEmpty);
    } finally {
      final off = await _call(
        reg,
        'set_debug_mode',
        {'enabled': false},
        app,
        lazyConfig,
        session,
      );
      expect(off.json['debugEnabled'], false);
    }
  });

  testWidgets('press_key moves focus, activates items and reports via get_ui_state', (
    tester,
  ) async {
    final focusA = FocusNode(debugLabel: 'itemA');
    final focusB = FocusNode(debugLabel: 'itemB');
    addTearDown(focusA.dispose);
    addTearDown(focusB.dispose);
    var activations = 0;
    KeyEventResult onKey(FocusNode node, KeyEvent event) {
      if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.select) {
        activations++;
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFF000000),
        builder: (context, child) => child ?? const SizedBox.shrink(),
        pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) =>
            PageRouteBuilder<T>(
              settings: settings,
              pageBuilder: (context, animation, secondaryAnimation) =>
                  builder(context),
            ),
        home: Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: [
              Focus(
                focusNode: focusA,
                autofocus: true,
                onKeyEvent: onKey,
                child: const SizedBox(width: 200, height: 60),
              ),
              const SizedBox(height: 40),
              Focus(
                focusNode: focusB,
                onKeyEvent: onKey,
                child: const SizedBox(width: 200, height: 60),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(focusA.hasFocus, true);

    final session = McpSession('s');
    final down = await _call(
      reg,
      'press_key',
      {'key': 'down'},
      app,
      lazyConfig,
      session,
    );
    expect(down.isError, false);
    expect(down.json['ok'], true);
    expect(focusB.hasFocus, true);

    final state = await _call(reg, 'get_ui_state', {}, app, lazyConfig, session);
    final focus = state.json['focus'] as Map;
    expect(focus['debugLabel'], 'itemB');
    expect(focus['focused'], true);

    final ok = await _call(
      reg,
      'press_key',
      {'key': 'ok'},
      app,
      lazyConfig,
      session,
    );
    expect(ok.json['focus'], isA<Map>());
    expect(activations, 1);

    await _call(reg, 'press_key', {'key': 'up'}, app, lazyConfig, session);
    expect(focusA.hasFocus, true);

    final bad = await _call(
      reg,
      'press_key',
      {'key': 'nope'},
      app,
      lazyConfig,
      session,
    );
    expect(bad.isError, true);
  });

  testWidgets('input_text fills the visible text field and submits it', (
    tester,
  ) async {
    final controller = TextEditingController();
    final focusNode = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focusNode.dispose);
    String? submitted;
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFF000000),
        builder: (context, child) => child ?? const SizedBox.shrink(),
        pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) =>
            PageRouteBuilder<T>(
              settings: settings,
              pageBuilder: (context, animation, secondaryAnimation) =>
                  builder(context),
            ),
        home: EditableText(
          controller: controller,
          focusNode: focusNode,
          style: const TextStyle(color: Color(0xFF000000), fontSize: 16),
          cursorColor: const Color(0xFF000000),
          backgroundCursorColor: const Color(0xFF888888),
          textInputAction: TextInputAction.search,
          onSubmitted: (v) => submitted = v,
        ),
      ),
    );
    final session = McpSession('s');
    final res = await _call(
      reg,
      'input_text',
      {'text': 'yorushika'},
      app,
      lazyConfig,
      session,
    );
    expect(res.isError, false);
    expect(res.json['fieldFound'], true);
    expect(res.json['text'], 'yorushika');
    expect(res.json['submitted'], true);
    expect(controller.text, 'yorushika');
    await tester.pump();
    expect(submitted, 'yorushika');

    final fillOnly = await _call(
      reg,
      'input_text',
      {'text': 'hello', 'submit': false},
      app,
      lazyConfig,
      session,
    );
    expect(fillOnly.json['submitted'], false);
    expect(controller.text, 'hello');

    final missing = await _call(
      reg,
      'input_text',
      {'submit': true},
      app,
      lazyConfig,
      session,
    );
    expect(missing.isError, true);
  });

  testWidgets('dismiss_overlay reports nothing open and press_key back pops', (
    tester,
  ) async {
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFF000000),
        builder: (context, child) => child ?? const SizedBox.shrink(),
        pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) =>
            PageRouteBuilder<T>(
              settings: settings,
              pageBuilder: (context, animation, secondaryAnimation) =>
                  builder(context),
            ),
        home: const Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(),
        ),
      ),
    );
    final session = McpSession('s');
    final res = await _call(
      reg,
      'dismiss_overlay',
      {},
      app,
      lazyConfig,
      session,
    );
    expect(res.isError, false);
    expect(res.json['closed'], isEmpty);
    expect(res.json['dismissed'], false);

    app.go('/settings');
    final back = await _call(
      reg,
      'press_key',
      {'key': 'back'},
      app,
      lazyConfig,
      session,
    );
    expect(back.json['actions'], ['page']);
    expect(app.canBack, false);
  });
}
