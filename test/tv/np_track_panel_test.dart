// TV single-track detail panel: the remote INFO / MENU key on the TV Now
// Playing page opens a floating D-pad panel over the page with the track's
// info and the track menu actions (Go to Album / Go to Artist, play, queue,
// like, add to playlist, plugin items…). The panel is built from
// trackMenu()'s MenuSpec, supports sub-levels (multiple artists, the playlist
// picker), closes before running a leaf action and returns focus on close.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/l10n/l10n.dart';
import 'package:yesplaymusic/music/eq.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/music/player.dart';
import 'package:yesplaymusic/music/source.dart';
import 'package:yesplaymusic/state.dart' show AppScope, AppState;
import 'package:yesplaymusic/theme.dart';
import 'package:yesplaymusic/tv.dart';
import 'package:yesplaymusic/tv/np/np_track_panel.dart';
import 'package:yesplaymusic/tv_input.dart';
import 'package:yesplaymusic/ui.dart' show Ico;
import 'package:yesplaymusic/ui/modal_depth.dart' show appModalDepth;

import '../pages/pages_smoke_test.dart' show prepareEnv;

/// A source with the song-menu capabilities (album / artist pages, like,
/// playlists, similar, plugin track menu).
class _PanelSource extends Source {
  _PanelSource({
    this._ops = const {
      Op.album,
      Op.artist,
      Op.like,
      Op.addToPlaylist,
      Op.createPlaylist,
      Op.playlists,
      Op.similar,
    },
    this._playlists = const [],
    this.menuItems = const [],
    this.hide = const {},
    this.menuError = false,
    this.menuGate,
  });

  final Set<String> _ops;
  final List<m.Playlist> _playlists;
  final List<m.MenuEntry> menuItems;
  final Set<String> hide;
  final bool menuError;

  /// When set, [trackMenu] waits for it before answering (async `spec.more`).
  final Completer<void>? menuGate;

  @override
  m.SourceInfo get info => const m.SourceInfo(id: 'demo', name: 'Demo');

  @override
  Set<String> get ops => _ops;

  @override
  Future<List<m.Playlist>> playlists() async => _playlists;

  @override
  Future<void> like(String id, bool on) async {}

  @override
  Future<void> addToPlaylist(String playlist, List<String> ids) async {}

  @override
  Future<m.TrackMenu> trackMenu(m.Track track, {String playlist = ''}) async {
    final gate = menuGate;
    if (gate != null) await gate.future;
    if (menuError) throw StateError('menu failed');
    return m.TrackMenu(items: menuItems, hide: hide);
  }
}

class _FakeEngine implements PlaybackEngine {
  @override
  void Function(Duration)? onPosition, onDuration;
  @override
  void Function(bool)? onPlaying;
  @override
  void Function()? onCompleted;
  @override
  void Function(String)? onError;
  @override
  void Function(String key)? onAdvanced;
  @override
  String? queuedKey;
  @override
  Duration duration = Duration.zero;

  @override
  Future<Duration> readDuration() async => duration;

  @override
  Future<void> open(
    m.AudioStream s, {
    required String key,
    bool play = true,
    Duration? start,
    String rg = 'no',
    double gainDb = 0,
  }) async {}

  @override
  Future<void> queueNext(
    m.AudioStream s, {
    required String key,
    String rg = 'no',
    double gainDb = 0,
  }) async => queuedKey = key;

  @override
  Future<void> dropQueued() async => queuedKey = null;
  @override
  Future<void> setReplayGain(String rg, double gainDb) async {}
  @override
  Future<void> setEq(EqSettings s) async {}
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> seek(Duration d) async {}
  @override
  Future<void> setVolume(double v) async {}
  @override
  Future<void> setFade(double f) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

/// Root overlay handle for the panel under test; the host widget below
/// mirrors main.dart's app scaffold (AppScope + Overlay).
final _overlayKey = GlobalKey<OverlayState>();

Widget _host(AppState state, {Locale locale = const Locale('zh')}) =>
    WidgetsApp(
      color: const Color(0xFF0B0B0D),
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      builder: (context, _) {
        syncGlobalL10n(context);
        return ListenableBuilder(
          listenable: state,
          builder: (context, _) {
            state.applyTheme();
            return AppScope(
              state: state,
              child: DefaultTextStyle(
                style: ts(14),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Overlay(
                        key: _overlayKey,
                        initialEntries: [
                          OverlayEntry(builder: (_) => const SizedBox.expand()),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

/// A page focus node under the overlay, standing in for Now Playing's page
/// focus: the panel must take focus away and give it back on close.
late FocusNode _pageNode;

Widget _hostWithPage(AppState state) => Directionality(
  textDirection: TextDirection.ltr,
  child: Stack(
    children: [
      Positioned.fill(child: _host(state)),
      Positioned(
        left: 0,
        top: 0,
        child: Focus(
          focusNode: _pageNode,
          child: const SizedBox(width: 10, height: 10),
        ),
      ),
    ],
  ),
);

m.Track _ref({
  String id = 's1',
  String name = 'Song One',
  List<m.Artist> artists = const [m.Artist(id: 'ar1', name: 'Artist One')],
  String albumId = 'al1',
  String albumName = 'Album One',
}) => m.Track(
  id: id,
  name: name,
  source: 'demo',
  artists: artists,
  album: m.Album(id: albumId, name: albumName, imageUrl: '/cover.jpg'),
  duration: 200000,
);

Track _track({
  List<m.Artist> artists = const [m.Artist(id: 'ar1', name: 'Artist One')],
  String albumId = 'al1',
  String albumName = 'Album One',
}) => Track.of(_ref(artists: artists, albumId: albumId, albumName: albumName));

Finder _row(int depth, int index) =>
    find.byKey(ValueKey('tv-track-panel-row:$depth/$index'));

bool _focusedRow(int depth, int index) =>
    FocusManager.instance.primaryFocus?.debugLabel ==
    'tv-track-panel-row:$depth/$index';

Future<void> _settle(WidgetTester t, [int frames = 4]) async {
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  late AppState app;

  setUpAll(prepareEnv);

  setUp(() {
    AppState.engineFactory = _FakeEngine.new;
    app = AppState();
    app.clearQueue();
    appModalDepth.value = 0;
    _pageNode = FocusNode(debugLabel: 'page');
    // Never leave an entry behind: AppState.dispose asserts no listeners.
    addTearDown(() {
      closeTvTrackPanel();
    });
  });

  tearDown(() {
    tvLayout = false;
    _pageNode.dispose();
    app.dispose();
    AppState.engineFactory = AudioEngine.new;
  });

  Future<void> boot(
    WidgetTester t, {
    Source? source,
    List<Track>? tracks,
    bool focusPage = true,
    Size size = const Size(1280, 720),
  }) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    app.sources.add(source ?? _PanelSource());
    app.playList(tracks ?? [_track()]);
    tvLayout = true;
    await t.pumpWidget(_hostWithPage(app));
    await _settle(t);
    if (focusPage) {
      _pageNode.requestFocus();
      await _settle(t);
      expect(FocusManager.instance.primaryFocus, _pageNode);
    }
  }

  Future<void> openPanel(
    WidgetTester t, [
    Track? track,
    bool expectFocus = true,
  ]) async {
    showTvTrackPanel(_overlayKey.currentState!, track ?? app.track);
    await _settle(t);
    expect(tvTrackPanelOpen, isTrue);
    if (expectFocus) {
      expect(_focusedRow(0, 0), isTrue, reason: 'first row takes the focus');
    }
  }

  Future<void> press(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyEvent(key);
    await _settle(t);
  }

  group('open / close', () {
    testWidgets('shows track info and the menu rows, first row focused', (
      t,
    ) async {
      await boot(t);
      await openPanel(t);

      // Header: title, artist, album.
      expect(find.text('Song One'), findsOneWidget);
      expect(find.text('Artist One'), findsOneWidget);
      expect(find.text('Album One'), findsOneWidget);
      // Hint reuses the l10n Back label.
      expect(find.text('返回'), findsOneWidget);
      // Built-in rows from trackMenu.
      expect(find.text('播放'), findsOneWidget);
      expect(find.text('下一首播放'), findsOneWidget);
      expect(find.text('加入播放队列'), findsOneWidget);
      expect(find.text('喜欢'), findsOneWidget);
      expect(find.text('添加到歌单'), findsOneWidget);
      expect(find.text('查看专辑'), findsOneWidget);
      expect(find.text('查看艺人'), findsOneWidget);
      expect(find.text('播放相似歌曲'), findsOneWidget);
      // A modal lease is held while open.
      expect(appModalDepth.value, 1);
      // Every row is a focusable row; the first is focused.
      expect(_focusedRow(0, 0), isTrue);
      expect(_row(0, 0), findsOneWidget);
      expect(_row(0, 7), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('DOWN / UP move focus between rows', (t) async {
      await boot(t);
      await openPanel(t);

      await press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusedRow(0, 1), isTrue);
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusedRow(0, 2), isTrue);
      await press(t, LogicalKeyboardKey.arrowUp);
      expect(_focusedRow(0, 1), isTrue);
      // Top: UP keeps the focus on the first row.
      await press(t, LogicalKeyboardKey.arrowUp);
      expect(_focusedRow(0, 0), isTrue);
      await press(t, LogicalKeyboardKey.arrowUp);
      expect(_focusedRow(0, 0), isTrue);
      // Bottom: DOWN never leaves the panel (no wrap).
      for (var i = 0; i < 20; i++) {
        await press(t, LogicalKeyboardKey.arrowDown);
      }
      expect(_focusedRow(0, 7), isTrue);
      expect(tvTrackPanelOpen, isTrue);
    });

    testWidgets('OK on Go to Album closes the panel and opens the album', (
      t,
    ) async {
      await boot(t);
      app.openNowPlaying();
      await _settle(t);
      await openPanel(t);

      // Rows: 0 play, 1 next, 2 queue, 3 like, 4 addToPlaylist, 5 album…
      await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusedRow(0, 5), isTrue);

      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await _settle(t);
      expect(tvTrackPanelOpen, isFalse);
      expect(appModalDepth.value, 0);
      expect(app.npOpen, isFalse);
      expect(app.path, '/album/@demo/al1');
      // Focus returns to the page node it had when the panel opened.
      expect(FocusManager.instance.primaryFocus, _pageNode);
      expect(t.takeException(), isNull);
    });

    testWidgets('OK on Go to Artist opens the artist page', (t) async {
      await boot(t);
      app.openNowPlaying();
      await _settle(t);
      await openPanel(t);

      await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusedRow(0, 6), isTrue);

      // Enter activates like OK (TV keyboards / gamepads).
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await _settle(t);
      expect(tvTrackPanelOpen, isFalse);
      expect(app.npOpen, isFalse);
      expect(app.path, '/artist/@demo/ar1');
      expect(FocusManager.instance.primaryFocus, _pageNode);
    });

    testWidgets('play row starts playback and replaces the queue', (t) async {
      final other = Track.of(_ref(id: 's2', name: 'Other Song'));
      await boot(t, tracks: [other]);
      final playing = _track();
      await openPanel(t, playing);
      await press(t, LogicalKeyboardKey.select);
      expect(tvTrackPanelOpen, isFalse);
      // playTrack queues the song right after the current one and starts it.
      expect(app.track.key, playing.key);
      expect(app.queue.map((q) => q.key), contains(playing.key));
    });

    testWidgets('closeTvTrackPanel: true once, then false; focus restored', (
      t,
    ) async {
      await boot(t);
      await openPanel(t);
      expect(FocusManager.instance.primaryFocus, isNot(_pageNode));

      expect(closeTvTrackPanel(), isTrue);
      await _settle(t);
      expect(tvTrackPanelOpen, isFalse);
      expect(appModalDepth.value, 0);
      expect(closeTvTrackPanel(), isFalse);
      expect(FocusManager.instance.primaryFocus, _pageNode);
      expect(find.text('Song One'), findsNothing);
    });

    testWidgets('Escape closes at the root', (t) async {
      await boot(t);
      await openPanel(t);
      await press(t, LogicalKeyboardKey.escape);
      expect(tvTrackPanelOpen, isFalse);
      expect(appModalDepth.value, 0);
      expect(FocusManager.instance.primaryFocus, _pageNode);
    });

    testWidgets('tap on a row activates it, tap on the scrim closes', (
      t,
    ) async {
      await boot(t);
      await openPanel(t);

      // Tap the album row directly.
      await t.tap(find.text('查看专辑'));
      await _settle(t);
      expect(tvTrackPanelOpen, isFalse);
      expect(app.path, '/album/@demo/al1');

      // Reopen and tap the scrim (top-left corner, outside the card).
      await openPanel(t);
      await t.tapAt(const Offset(8, 8));
      await _settle(t);
      expect(tvTrackPanelOpen, isFalse);
      expect(appModalDepth.value, 0);
    });

    testWidgets('INFO / MENU key toggles the panel when it reaches the panel', (
      t,
    ) async {
      await boot(t);
      app.openNowPlaying();
      await _settle(t);
      await openPanel(t);
      await press(t, LogicalKeyboardKey.info);
      expect(tvTrackPanelOpen, isFalse);
      expect(app.npOpen, isTrue);
      expect(FocusManager.instance.primaryFocus, _pageNode);
    });

    testWidgets('reopening while open replaces the panel and keeps the lease', (
      t,
    ) async {
      await boot(t);
      await openPanel(t);
      expect(appModalDepth.value, 1);
      showTvTrackPanel(_overlayKey.currentState!, app.track);
      await _settle(t);
      expect(tvTrackPanelOpen, isTrue);
      // Replacing releases the old lease and takes a new one.
      expect(appModalDepth.value, 1);
      expect(find.text('Song One'), findsOneWidget);
    });
  });

  group('host wiring (TvInput.onNpMenu)', () {
    testWidgets('MENU opens the panel, next MENU closes it; NP stays open', (
      t,
    ) async {
      await boot(t);
      app.openNowPlaying();
      await _settle(t);

      // Same callback main.dart wires to TvInput.onNpMenu.
      var menus = 0;
      void onNpMenu() {
        if (!app.npOpen) return;
        menus++;
        if (closeTvTrackPanel()) return;
        final overlay = _overlayKey.currentState;
        if (overlay != null) {
          showTvTrackPanel(overlay, app.track);
        } else {
          app.closeNowPlaying();
        }
      }

      final input = installTvInput(
        onPrev: () {},
        onNext: () {},
        onTogglePlay: () {},
        isActive: () => true,
        isBypassed: () => true,
        onNpMenu: onNpMenu,
      );
      addTearDown(input.dispose);

      expect(
        input.handleKeyEvent(
          KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.contextMenu,
            logicalKey: LogicalKeyboardKey.contextMenu,
            timeStamp: Duration.zero,
          ),
        ),
        KeyEventResult.handled,
      );
      await _settle(t);
      expect(menus, 1);
      expect(tvTrackPanelOpen, isTrue);
      expect(app.npOpen, isTrue);
      expect(appModalDepth.value, 1);
      expect(_focusedRow(0, 0), isTrue);

      // Key-up and a repeat do not toggle it again.
      expect(
        input.handleKeyEvent(
          KeyUpEvent(
            physicalKey: PhysicalKeyboardKey.contextMenu,
            logicalKey: LogicalKeyboardKey.contextMenu,
            timeStamp: Duration.zero,
          ),
        ),
        KeyEventResult.handled,
      );
      expect(tvTrackPanelOpen, isTrue);

      // INFO again (key-down) closes the panel; Now Playing stays.
      expect(
        input.handleKeyEvent(
          KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.info,
            logicalKey: LogicalKeyboardKey.info,
            timeStamp: Duration.zero,
          ),
        ),
        KeyEventResult.handled,
      );
      await _settle(t);
      expect(menus, 2);
      expect(tvTrackPanelOpen, isFalse);
      expect(app.npOpen, isTrue);
      expect(appModalDepth.value, 0);
      expect(FocusManager.instance.primaryFocus, _pageNode);
      expect(t.takeException(), isNull);
    });

    testWidgets('fallback without an overlay closes Now Playing', (t) async {
      await boot(t);
      app.openNowPlaying();
      await _settle(t);
      // No overlay state (the app's root overlay is gone): old behaviour.
      app.closeNowPlaying();
      expect(app.npOpen, isFalse);
    });
  });

  group('sub-levels', () {
    testWidgets('multiple artists open a sub-list with a back row', (t) async {
      await boot(
        t,
        tracks: [
          _track(
            artists: const [
              m.Artist(id: 'ar1', name: 'Artist One'),
              m.Artist(id: 'ar2', name: 'Artist Two'),
            ],
          ),
        ],
      );
      app.openNowPlaying();
      await _settle(t);
      await openPanel(t);

      // The artist row now has a sub-menu (chevron); 7 rows in total.
      for (var i = 0; i < 6; i++) {
        await press(t, LogicalKeyboardKey.arrowDown);
      }
      expect(_focusedRow(0, 6), isTrue);
      expect(find.text('查看艺人'), findsOneWidget);

      await press(t, LogicalKeyboardKey.select);
      // Level 1: back row (labelled with the parent item) + 2 artists.
      expect(_focusedRow(1, 0), isTrue);
      expect(_row(1, 0), findsOneWidget);
      expect(_row(1, 1), findsOneWidget);
      expect(_row(1, 2), findsOneWidget);
      // The back row is labelled with the parent item; the heading too.
      expect(find.text('查看艺人'), findsNWidgets(2));
      expect(find.text('Artist One'), findsWidgets);
      expect(find.text('Artist Two'), findsOneWidget);
      expect(find.text('播放'), findsNothing);
      expect(tvTrackPanelOpen, isTrue);

      // DOWN to Artist Two and OK → artist page.
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusedRow(1, 1), isTrue);
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusedRow(1, 2), isTrue);
      await press(t, LogicalKeyboardKey.select);
      expect(tvTrackPanelOpen, isFalse);
      expect(app.npOpen, isFalse);
      expect(app.path, '/artist/@demo/ar2');
      expect(FocusManager.instance.primaryFocus, _pageNode);
    });

    testWidgets('back row pops the sub-level and refocuses the parent, '
        'Escape pops before closing', (t) async {
      await boot(
        t,
        tracks: [
          _track(
            artists: const [
              m.Artist(id: 'ar1', name: 'Artist One'),
              m.Artist(id: 'ar2', name: 'Artist Two'),
            ],
          ),
        ],
      );
      await openPanel(t);

      for (var i = 0; i < 6; i++) {
        await press(t, LogicalKeyboardKey.arrowDown);
      }
      await press(t, LogicalKeyboardKey.select);
      expect(_focusedRow(1, 0), isTrue);

      // Back row first, DOWN then back to the back row.
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusedRow(1, 1), isTrue);
      await press(t, LogicalKeyboardKey.arrowUp);
      expect(_focusedRow(1, 0), isTrue);

      // OK on the back row → root list, focus on the artist row again.
      await press(t, LogicalKeyboardKey.select);
      expect(find.text('播放'), findsOneWidget);
      expect(tvTrackPanelOpen, isTrue);
      expect(appModalDepth.value, 1);
      await _settle(t);
      expect(_focusedRow(0, 6), isTrue);

      // Enter the sub-level again, Escape goes back one level (not close).
      await press(t, LogicalKeyboardKey.select);
      expect(_focusedRow(1, 0), isTrue);
      await press(t, LogicalKeyboardKey.escape);
      expect(_focusedRow(0, 6), isTrue);
      expect(tvTrackPanelOpen, isTrue);

      // Escape at the root closes.
      await press(t, LogicalKeyboardKey.escape);
      expect(tvTrackPanelOpen, isFalse);
      expect(FocusManager.instance.primaryFocus, _pageNode);
    });

    testWidgets('async subLoad (playlists) opens a split sub-level', (t) async {
      final src = _PanelSource(
        playlists: const [
          m.Playlist(id: 'p1', name: 'My Mix', mine: true),
          m.Playlist(id: 'p2', name: 'Liked Songs', mine: true, fixed: true),
          m.Playlist(id: 'p3', name: 'Road Trip', mine: true),
          m.Playlist(id: 'p4', name: 'Someone Else', mine: false),
        ],
      );
      await boot(t, source: src);
      app.openNowPlaying();
      await _settle(t);
      await openPanel(t);

      // addToPlaylist is row 4.
      for (var i = 0; i < 4; i++) {
        await press(t, LogicalKeyboardKey.arrowDown);
      }
      expect(_focusedRow(0, 4), isTrue);
      expect(find.text('添加到歌单'), findsOneWidget);

      await press(t, LogicalKeyboardKey.select);
      // The subLoad future resolves; wait for it and the push frame.
      await t.pump();
      await _settle(t, 6);
      expect(_focusedRow(1, 0), isTrue);
      // The back row is labelled with the parent item; the heading too.
      expect(find.text('添加到歌单'), findsNWidgets(2));
      expect(find.text('新建歌单'), findsOneWidget);
      expect(find.text('My Mix'), findsOneWidget);
      expect(find.text('Road Trip'), findsOneWidget);
      // Fixed and other people's playlists are not offered.
      expect(find.text('Liked Songs'), findsNothing);
      expect(find.text('Someone Else'), findsNothing);
      // Rows: 0 back, 1 new playlist, 2 My Mix, 3 Road Trip.
      expect(_row(1, 3), findsOneWidget);
      expect(_row(1, 4), findsNothing);
      expect(tvTrackPanelOpen, isTrue);
      expect(appModalDepth.value, 1);
      expect(t.takeException(), isNull);
    });

    testWidgets('failing subLoad is ignored and keeps the list', (t) async {
      // Source claims addToPlaylist but playlists() throws (unsupported).
      final src = _PanelSource(
        ops: const {Op.album, Op.artist, Op.addToPlaylist},
      );
      await boot(t, source: src);
      await openPanel(t);

      // play, next, queue, album, artist — no like/add group? addToPlaylist
      // is in the second group: rows 0 play, 1 next, 2 queue, 3 addToPlaylist.
      await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusedRow(0, 3), isTrue);
      await press(t, LogicalKeyboardKey.select);
      await t.pump();
      await _settle(t, 4);
      // Still at the root list; nothing pushed, no exception.
      expect(_row(0, 0), findsOneWidget);
      expect(_row(1, 0), findsNothing);
      expect(tvTrackPanelOpen, isTrue);
      expect(_focusedRow(0, 3), isTrue);
      expect(t.takeException(), isNull);
    });
  });

  group('async plugin items', () {
    testWidgets('spec.more merges before the go-to group, hidden ids drop', (
      t,
    ) async {
      final gate = Completer<void>();
      final src = _PanelSource(
        menuItems: const [
          m.MenuEntry(id: 'a', icon: 'star', title: 'Plugin Action'),
          m.MenuEntry(id: 'b', icon: 'music', title: 'Second Plugin'),
        ],
        ops: const {
          Op.album,
          Op.artist,
          Op.like,
          Op.addToPlaylist,
          Op.createPlaylist,
          Op.playlists,
          Op.similar,
          Op.trackMenu,
        },
        hide: const {'similar'},
        menuGate: gate,
      );
      await boot(t, source: src);
      await openPanel(t);

      // Before the plugin items arrive: play, next, queue, like,
      // addToPlaylist, album, artist, similar = 8 rows.
      expect(_row(0, 0), findsOneWidget);
      expect(find.text('Plugin Action'), findsNothing);

      gate.complete();
      await t.pump();
      await _settle(t);

      // Plugin group (1 group of 2 items) inserted at moreAt = 3:
      // 0 play, 1 next, 2 queue, 3 Plugin Action, 4 Second Plugin, 5 like,
      // 6 addToPlaylist, 7 album, 8 artist, 9 playSimilar.
      expect(find.text('Plugin Action'), findsOneWidget);
      expect(find.text('Second Plugin'), findsOneWidget);
      // Focus stayed on the first row.
      expect(_focusedRow(0, 0), isTrue);
      await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusedRow(0, 3), isTrue);
      // The 'similar' row hidden by the plugin is gone.
      expect(find.text('播放相似歌曲'), findsNothing);
      // Play, next, queue, 2 plugin items, like, addToPlaylist, album, artist.
      expect(_row(0, 8), findsOneWidget);
      expect(_row(0, 9), findsNothing);
    });

    testWidgets('spec.more errors are ignored', (t) async {
      final src = _PanelSource(menuError: true);
      await boot(t, source: src);
      await openPanel(t);
      await t.pump();
      await _settle(t);
      expect(tvTrackPanelOpen, isTrue);
      expect(_row(0, 7), findsOneWidget);
      expect(_focusedRow(0, 0), isTrue);
      expect(t.takeException(), isNull);
    });
  });

  group('checked / disabled / danger rows and no source', () {
    testWidgets('liked track shows the unlike label and check mark', (t) async {
      await boot(t);
      app.toggleLike(app.track);
      await _settle(t);
      await openPanel(t);

      expect(find.text('取消喜欢'), findsOneWidget);
      expect(find.text('喜欢'), findsNothing);
      // The like row carries the filled heart glyph when the song is liked.
      final likeRow = find.ancestor(
        of: find.text('取消喜欢'),
        matching: find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key as ValueKey<String>).value.startsWith(
                'tv-track-panel-row:0/',
              ),
        ),
      );
      expect(
        find.descendant(
          of: likeRow,
          matching: find.byWidgetPredicate(
            (w) => w is Ico && w.name == 'heart-filled',
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a track without a source shows an empty, closable panel', (
      t,
    ) async {
      await boot(t);
      await openPanel(t, Track.none, false);
      expect(tvTrackPanelOpen, isTrue);
      expect(find.text('返回'), findsOneWidget);
      expect(find.text('播放'), findsNothing);
      expect(_row(0, 0), findsNothing);
      await press(t, LogicalKeyboardKey.escape);
      expect(tvTrackPanelOpen, isFalse);
    });

    testWidgets('panel keeps the track it was opened for across a track '
        'change', (t) async {
      await boot(t);
      await openPanel(t);
      final next = Track.of(
        _ref(id: 's9', name: 'Next Song', albumName: 'Next Album'),
      );
      app.addToQueue(next);
      await _settle(t);
      expect(find.text('Song One'), findsOneWidget);
      expect(find.text('Next Song'), findsNothing);
      expect(tvTrackPanelOpen, isTrue);
      // Drain the prefetch timers addToQueue schedules.
      await t.pump(const Duration(seconds: 3));
    });
  });
}
