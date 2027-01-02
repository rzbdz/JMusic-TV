// TV browse pages: row/column D-pad routing.
// - Library: hierarchy top -> bottom is the tab bar (歌单 | 专辑 | 艺人 | 歌曲)
//   on top, the sort/filter row (标题 A-Z | 发行时间 | 加入时间, 全部 | 我创建的
//   | 收藏的) below the tabs directly above the content, then the content.
//   UP from the content lands on the sort/filter row and then on the tabs;
//   DOWN walks back the same way (two presses from a tab to the content).
//   Both header rows are focus = select: LEFT/RIGHT switch tabs / sort keys
//   immediately without OK, and OK flips the sort direction of the active key.
// - Home: RIGHT moves along the mode cards and stops at the row end (never
//   jumps to an off-screen shelf card or another row); LEFT at the start of a
//   row goes to the rail. On TV the Continue Playing card copies the
//   Heartbeat mode card and sits right after it; OK opens Now Playing.
// - Discover: category cards and chips move within their row; the row end is
//   a no-op and the row start goes to the rail; the grid moves row by row.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/motion.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/music/eq.dart' show EqSettings;
import 'package:yesplaymusic/music/player.dart' show PlaybackEngine;
import 'package:yesplaymusic/music/source.dart';
import 'package:yesplaymusic/pages/common.dart' show LineTabs, TvFilterButton;
import 'package:yesplaymusic/pages/home_sections.dart'
    show CardGrid, CategoryCards, CategoryChip, ModesSection, Shelf;
import 'package:yesplaymusic/pages/artist.dart' show ArtistPage;
import 'package:yesplaymusic/pages/library.dart';
import 'package:yesplaymusic/pages/playlist.dart' show PlaylistPage;
import 'package:yesplaymusic/shell.dart';
import 'package:yesplaymusic/tv_input.dart' show installTvInput;
import 'package:yesplaymusic/state.dart';
import 'package:yesplaymusic/tv.dart';
import 'package:yesplaymusic/ui/edge_bounce.dart';
import 'package:yesplaymusic/ui.dart'
    show BackBtn, Ico, PlayPill, Tap, TextTabs, TvFocusSelectBar,
        TvFocusSelectHighlight;

import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

Track _track(String id) => Track.of(
  m.Track(id: id, name: 'Song $id', source: 'local', duration: 180000),
);

class _LibraryApp extends AppState {
  @override
  final SourceLibrary library = SourceLibrary();
}

class _DemoSource extends Source {
  _DemoSource({this.dailyFirst = false, this.hotCount = 5});

  /// NetEase order: 每日推荐 | 私人FM are the heroes and 心动模式 is a small row.
  final bool dailyFirst;

  /// Number of hot tracks on the demo artist page (> 5 shows the 全部 button).
  final int hotCount;

  @override
  final info = const m.SourceInfo(id: 'demo', name: 'Demo');

  @override
  Set<String> get ops => {Op.home, Op.browse, Op.playlist, Op.album, Op.search};

  @override
  Future<m.Browse> home() async => m.Browse(
    sections: [
      m.Section(
        style: 'modes',
        modes: [
          if (dailyFirst) const m.Mode(title: '每日推荐', playlist: 'daily-pl'),
          const m.Mode(title: '私人FM', playlist: 'fm-pl'),
          const m.Mode(title: '心动模式', playlist: 'hb-pl'),
          if (!dailyFirst) const m.Mode(title: '每日推荐', playlist: 'daily-pl'),
        ],
      ),
      m.Section(
        title: '推荐歌单',
        style: 'shelf',
        playlists: [
          for (var i = 0; i < 10; i++) m.Playlist(id: 'pl$i', name: '推荐歌单 $i'),
        ],
      ),
      m.Section(
        title: '新碟上架',
        style: 'grid',
        albums: [
          for (var i = 0; i < 6; i++) m.Album(id: 'al$i', name: '专辑 $i'),
        ],
      ),
    ],
  );

  @override
  Future<m.ArtistPage> artist(String id) async => m.ArtistPage(
    artist: const m.Artist(id: 'ar1', name: 'Demo Artist'),
    tracks: [
      for (var i = 0; i < hotCount; i++)
        m.Track(
          id: 'hot$i',
          name: 'Hot $i',
          artists: const [m.Artist(id: 'ar1', name: 'Demo Artist')],
          source: 'demo',
          duration: 180000,
        ),
    ],
    albums: [
      for (var i = 0; i < 3; i++)
        m.Album(
          id: 'alb$i',
          name: 'Album $i',
          kind: 'album',
          released: '2020-01-0${i + 1}',
        ),
      for (var i = 0; i < 2; i++)
        m.Album(
          id: 'sgl$i',
          name: 'Single $i',
          kind: 'single',
          released: '2021-01-0${i + 1}',
        ),
    ],
  );

  @override
  Future<m.SearchResult> search(
    String query,
    m.SearchKind kind, {
    int offset = 0,
  }) async => m.SearchResult(
    tracks: [
      for (var i = 0; i < 5; i++)
        m.Track(
          id: 'sr$i',
          name: 'Result $i',
          source: 'demo',
          duration: 180000,
        ),
    ],
    playlists: [
      for (var i = 0; i < 3; i++) m.Playlist(id: 'spl$i', name: 'List $i'),
    ],
  );

  @override
  Future<m.Playlist> playlist(String id) async => m.Playlist(
    id: id,
    name: 'Demo Playlist',
    owner: 'Tester',
    trackCount: 40,
    tracks: [
      for (var i = 0; i < 40; i++)
        m.Track(
          id: 'pt$i',
          name: 'Track ${'$i'.padLeft(2, '0')}',
          source: 'demo',
          duration: 180000,
        ),
    ],
  );

  @override
  Future<m.Browse> browse(String page) async => m.Browse(
    tabs: const [
      m.Choice(title: '歌单广场', page: '', selected: true),
      m.Choice(title: '排行榜', page: 'charts'),
      m.Choice(title: '新碟上架', page: 'new'),
    ],
    filters: const [
      [
        m.Choice(title: '华语', page: 'pl:华语', selected: true),
        m.Choice(title: '欧美', page: 'pl:欧美'),
        m.Choice(title: '日语', page: 'pl:日语'),
        m.Choice(title: '流行', page: 'pl:流行'),
        m.Choice(title: '摇滚', page: 'pl:摇滚'),
        m.Choice(title: '民谣', page: 'pl:民谣'),
      ],
      [
        m.Choice(title: '热门', page: 'pl:热门'),
        m.Choice(title: '最新', page: 'pl:最新'),
      ],
    ],
    sections: [
      m.Section(
        title: '',
        style: 'grid',
        playlists: [
          for (var i = 0; i < 12; i++) m.Playlist(id: 'dpl$i', name: '发现歌单 $i'),
        ],
      ),
    ],
  );
}

/// Silent playback engine: lets the station test toggle playback without the
/// real libmpv engine.
class _StubEngine implements PlaybackEngine {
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
  String? get queuedKey => null;
  @override
  Duration duration = const Duration(seconds: 180);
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
  }) async {}
  @override
  Future<void> dropQueued() async {}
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

/// NetEase-like home: 每日推荐 (a playlist hero) and 私人FM (a station hero).
class _StationSource extends Source {
  @override
  final info = const m.SourceInfo(id: 'stations', name: 'Stations');

  @override
  Set<String> get ops => {Op.home, Op.station};

  @override
  Future<m.Browse> home() async => m.Browse(
    sections: [
      m.Section(
        style: 'modes',
        modes: const [
          m.Mode(title: '每日推荐', playlist: 'daily-pl'),
          m.Mode(title: '私人FM', station: 'fm'),
        ],
      ),
    ],
  );

  @override
  Future<m.TrackPage> station(String id, {String seed = ''}) async =>
      m.TrackPage(
        tracks: [
          for (var i = 0; i < 3; i++)
            m.Track(
              id: 'fm$i',
              name: 'FM Song $i',
              source: 'local',
              duration: 180000,
            ),
        ],
      );
}

bool _focusIn<T extends Widget>() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null) return false;
  return ctx.findAncestorWidgetOfExactType<T>() != null || ctx.widget is T;
}

String? _focusedKey() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null) return null;
  final tap = ctx.findAncestorWidgetOfExactType<Tap>();
  final k = tap?.key;
  return k is ValueKey ? '${k.value}' : null;
}

Rect? _focusedRect() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  final ro = ctx?.findRenderObject();
  if (ro is! RenderBox || !ro.hasSize) return null;
  return ro.localToGlobal(Offset.zero) & ro.size;
}

/// The [TvEdgeBounce] wrapping the rail stop that contains [key].
TvEdgeBounceState _bounceOf(WidgetTester t, String key) =>
    t.state<TvEdgeBounceState>(
      find.ancestor(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(TvEdgeBounce),
      ),
    );

/// The y translation of the [TvEdgeBounce] transform around [key].
double _bounceY(WidgetTester t, String key) => t
    .widget<Transform>(
      find.descendant(
        of: find.ancestor(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(TvEdgeBounce),
        ),
        matching: find.byKey(TvEdgeBounce.transformKey),
      ),
    )
    .transform
    .getTranslation()
    .y;

Future<void> _frames(WidgetTester t, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _press(WidgetTester t, LogicalKeyboardKey key) async {
  await t.sendKeyEvent(key);
  await _frames(t, 3);
}

bool _inContent() =>
    _focusIn<PageHost>() &&
    !_focusIn<Rail>() &&
    !_focusIn<LineTabs>() &&
    !_focusIn<TextTabs>();

/// Moves from the rail (or a header row) into the page content.
Future<void> _enterContent(WidgetTester t) async {
  for (var i = 0; i < 6 && !_inContent(); i++) {
    if (_focusIn<Rail>()) {
      await _press(t, LogicalKeyboardKey.arrowRight);
    } else if (_focusIn<LineTabs>() || _focusIn<TextTabs>()) {
      await _press(t, LogicalKeyboardKey.arrowDown);
    } else {
      await _press(t, LogicalKeyboardKey.arrowRight);
    }
  }
}

Future<void> _waitFor(WidgetTester t, Finder f, {int max = 40}) async {
  for (var i = 0; i < max && f.evaluate().isEmpty; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _pressUntil(
  WidgetTester t,
  LogicalKeyboardKey key,
  bool Function() done, {
  int max = 12,
}) async {
  for (var i = 0; i < max && !done(); i++) {
    await _press(t, key);
  }
}

void main() {
  setUpAll(prepareEnv);

  tearDown(() => tvLayout = false);

  Future<void> boot(
    WidgetTester t,
    AppState app, {
    bool tvInput = false,
  }) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const SizedBox());
    tvLayout = true;
    debugSetReduceMotionPref(kReduceMotionAuto);
    if (tvInput) {
      // The real remote handler: replays a short OK press to the focus tree.
      final input = installTvInput(
        onPrev: app.prev,
        onNext: app.next,
        onTogglePlay: app.togglePlay,
      );
      addTearDown(input.dispose);
    }
    await t.pumpWidget(appFor(app));
    await _frames(t);
  }

  _LibraryApp libraryApp() {
    final app = _LibraryApp();
    app.clearQueue();
    app.library.tracks = [for (var i = 0; i < 12; i++) _track('t$i')];
    app.library.albums = [
      for (var i = 0; i < 10; i++)
        Album(
          id: 'al$i',
          title: 'Album $i',
          artist: 'Artist',
          cover: '',
          year: 2020 + i,
          spine: 48,
        ),
    ];
    app.library.playlists = [
      for (var i = 0; i < 8; i++) m.Playlist(id: 'pl$i', name: 'Playlist $i'),
    ];
    for (var i = 0; i < 6; i++) {
      app.library.artists = [
        ...app.library.artists,
        LibraryArtist(
          id: 'ar$i',
          name: 'Artist $i',
          cover: '',
          route: '/artist/@demo/ar$i',
          weight: 3,
        ),
      ];
    }
    return app;
  }

  testWidgets(
    'TV library: tab row on top, sort/filter row below it above content',
    (t) async {
      final app = libraryApp();
      addTearDown(app.dispose);
      app.replace('/library/albums');
      await boot(t, app);

      // Header hierarchy top -> bottom: main tabs on top, sort/filter row below
      // the tabs, directly above the content.
      final tabs = t.getRect(find.byType(LineTabs));
      final sort = t.getRect(find.byType(TextTabs));
      expect(tabs.top, lessThan(sort.top), reason: 'tab row above sort row');
      expect(sort.bottom, lessThanOrEqualTo(172));
      final page = t.getRect(find.byType(LibraryPage));
      expect(sort.bottom, lessThan(page.bottom));
      // Both bars' focus blocks (which wrap the bar with padding) fit the
      // header: the tabs' block clears the top edge, the two blocks keep a
      // visible gap between them, and the sort block clears the content.
      final tabBlock = t.getRect(
        find.descendant(
          of: find.byType(LineTabs),
          matching: find.byType(TvFocusSelectHighlight),
        ),
      );
      final sortBlock = t.getRect(
        find.descendant(
          of: find.byType(TextTabs),
          matching: find.byType(TvFocusSelectHighlight),
        ),
      );
      expect(tabBlock.top, greaterThanOrEqualTo(0));
      expect(tabBlock.left, lessThan(tabs.left));
      expect(tabBlock.bottom, greaterThan(tabs.bottom));
      expect(sortBlock.left, lessThan(sort.left));
      expect(
        sortBlock.top - tabBlock.bottom,
        greaterThanOrEqualTo(4),
        reason: 'focus blocks of tabs and sort must not touch',
      );
      expect(sortBlock.bottom, lessThanOrEqualTo(172));

      // Launch focus sits on the rail; RIGHT enters the page at the top header
      // tab row (row 0), not at the remembered content control.
      expect(_focusIn<Rail>(), isTrue);
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(_focusIn<LineTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      expect(_focusIn<TextTabs>(), isFalse);
      expect(_inContent(), isFalse);
      final tabBar = FocusManager.instance.primaryFocus;
      expect(t.widget<LineTabs>(find.byType(LineTabs)).selected, 1); // 专辑
      // DOWN walks the header: tab row -> sort/filter row -> content.
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusIn<TextTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      expect(_focusIn<LineTabs>(), isFalse);
      expect(identical(FocusManager.instance.primaryFocus, tabBar), isFalse);
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_inContent(), isTrue, reason: 'focus: ${_focusedKey()}');
      expect(_focusIn<LineTabs>(), isFalse);
      expect(_focusIn<TextTabs>(), isFalse);

      // UP from the content lands on the sort/filter row directly above it.
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(_focusIn<TextTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      expect(_focusIn<LineTabs>(), isFalse);

      // UP again reaches the tab row (the top header row).
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(_focusIn<LineTabs>(), isTrue);
      expect(_focusIn<TextTabs>(), isFalse);

      // UP at the top row stays there.
      final top = FocusManager.instance.primaryFocus;
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(identical(FocusManager.instance.primaryFocus, top), isTrue);

      // DOWN walks back: tabs -> sort -> content.
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusIn<TextTabs>(), isTrue);
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_inContent(), isTrue);
      expect(_focusIn<LineTabs>(), isFalse);
      expect(_focusIn<TextTabs>(), isFalse);
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV library: tab row is focus = select — LEFT/RIGHT switch tabs immediately',
    (t) async {
      final app = libraryApp();
      addTearDown(app.dispose);
      app.replace('/library/albums');
      await boot(t, app);
      expect(_focusIn<Rail>(), isTrue);
      await _enterContent(t);
      expect(_inContent(), isTrue, reason: 'focus: ${_focusedKey()}');
      // UP from the content: the sort/filter row (row 1), then the tab row (row 0).
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(_focusIn<TextTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(_focusIn<LineTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      expect(_focusIn<TextTabs>(), isFalse);
      final bar = FocusManager.instance.primaryFocus;
      int selected() => t.widget<LineTabs>(find.byType(LineTabs)).selected;
      // Tab order (r8): 歌单 · 专辑 · 艺人 · 歌曲.
      const tabs = ['playlists', 'albums', 'artists', 'songs'];
      expect(selected(), 1); // 专辑

      // RIGHT switches to the next tab at once — no OK — and the bar keeps the
      // focus while the content below follows.
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(selected(), 2);
      expect(app.path, '/library/artists');
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(selected(), 3);
      expect(app.path, '/library/songs');
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);

      // RIGHT at the last tab stays put: no wrap, no jump into another row.
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(selected(), 3);
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);
      expect(_focusIn<Shelf>(), isFalse);

      // OK on a plain tab bar is a no-op.
      await _press(t, LogicalKeyboardKey.select);
      expect(selected(), 3);
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);

      // LEFT walks back, switching tabs on the way.
      for (var i = 3; i > 0; i--) {
        await _press(t, LogicalKeyboardKey.arrowLeft);
        expect(selected(), i - 1);
        expect(app.path, '/library/${tabs[i - 1]}');
        expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);
      }

      // LEFT at the first tab goes to the rail; RIGHT comes back to the
      // remembered tab bar with its selection intact.
      await _press(t, LogicalKeyboardKey.arrowLeft);
      expect(_focusIn<Rail>(), isTrue, reason: 'focus: ${_focusedKey()}');
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(_focusIn<LineTabs>(), isTrue);
      expect(selected(), 0);
      await _frames(t, 12);
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV library: tab cross-fade is instant on TV and the outgoing tab cannot take focus',
    (t) async {
      final app = libraryApp();
      addTearDown(app.dispose);
      app.replace('/library/albums');
      await boot(t, app);
      Finder tabSwitcher() => find
          .descendant(
            of: find.byType(LibraryPage),
            matching: find.byType(AnimatedSwitcher),
          )
          .first;
      final shelf = find.byKey(const ValueKey('library-shelf-scale'));
      final songsList = find.descendant(
        of: tabSwitcher(),
        matching: find.byType(ListView),
      );

      // TV (reduceMotion auto): the 280 ms cross-fade collapses to zero.
      expect(t.widget<AnimatedSwitcher>(tabSwitcher()).duration, Duration.zero);

      // Go to the tab row and switch 专辑 → 歌单 (albums is the 2nd tab, so
      // LEFT moves to the 1st): the album shelf leaves the tree at once
      // instead of lingering as a focus target.
      await _enterContent(t);
      await _press(t, LogicalKeyboardKey.arrowUp);
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(_focusIn<LineTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      expect(shelf, findsOneWidget);
      await _press(t, LogicalKeyboardKey.arrowLeft);
      expect(app.path, '/library/playlists');
      await t.pump();
      expect(shelf, findsNothing, reason: 'instant switch on TV');
      expect(
        t.widget<LibraryPage>(find.byType(LibraryPage)).tab,
        'playlists',
      );
      expect(songsList, findsNothing);
      expect(t.takeException(), isNull);

      // Force full animations on (pref off): the switch 歌单 → 专辑 builds the
      // albums entry with the 280 ms fade; switching straight back makes that
      // album page the outgoing child, which still paints while fading out.
      debugSetReduceMotionPref(kReduceMotionOff);
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(app.path, '/library/albums');
      expect(
        t.widget<AnimatedSwitcher>(tabSwitcher()).duration,
        const Duration(milliseconds: 280),
      );
      await _press(t, LogicalKeyboardKey.arrowLeft);
      expect(app.path, '/library/playlists');
      // _press pumped 150 ms of the 280 ms fade: the outgoing album page is
      // still in the tree ...
      expect(shelf, findsOneWidget, reason: 'still fading out');
      // ... but wrapped in ExcludeFocus(excluding: true) so it is out of the
      // focus tree and DOWN lands on the new songs content instead.
      final outgoing = find.byKey(const ValueKey('albums'));
      expect(outgoing, findsOneWidget);
      final wrappers = t.widgetList<ExcludeFocus>(
        find.ancestor(of: outgoing, matching: find.byType(ExcludeFocus)),
      );
      expect(
        wrappers.any((w) => w.excluding),
        isTrue,
        reason: 'outgoing tab must be excluded from the focus tree',
      );
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusIn<TextTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      // Playlists use the sort row 标题 A-Z / 加入时间 (first label 标题 A-Z or
      // the sort labels; just assert the sort row is focused and not empty).
      expect(t.widget<TextTabs>(find.byType(TextTabs)).labels, isNotEmpty);
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_inContent(), isTrue, reason: 'focus: ${_focusedKey()}');
      await t.pump(const Duration(seconds: 1));
      expect(shelf, findsNothing);
      debugSetReduceMotionPref(kReduceMotionAuto);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV library: every tab routes content UP -> sort/filter row -> tab row',
    (t) async {
      final app = libraryApp();
      addTearDown(app.dispose);
      await boot(t, app);

      for (final tab in ['playlists', 'albums', 'artists', 'songs']) {
        app.replace('/library/$tab');
        await _frames(t);
        await _enterContent(t);
        expect(
          _inContent(),
          isTrue,
          reason: '$tab content focus: ${_focusedKey()}',
        );
        // UP at the top of the content -> the sort/filter row directly above it
        // (songs, albums and playlists have one; artists has none).
        await _press(t, LogicalKeyboardKey.arrowUp);
        if (tab == 'artists') {
          expect(_focusIn<LineTabs>(), isTrue, reason: 'artists UP -> tabs');
          // Nothing above the top row: UP stays, DOWN goes to the content.
          await _press(t, LogicalKeyboardKey.arrowUp);
          expect(_focusIn<LineTabs>(), isTrue);
          await _press(t, LogicalKeyboardKey.arrowDown);
          expect(_inContent(), isTrue, reason: 'artists DOWN -> content');
        } else {
          expect(
            _focusIn<TextTabs>(),
            isTrue,
            reason: '$tab UP -> sort/filter',
          );
          expect(_focusIn<LineTabs>(), isFalse);
          // UP again -> the tab row on top.
          await _press(t, LogicalKeyboardKey.arrowUp);
          expect(_focusIn<LineTabs>(), isTrue, reason: '$tab UP -> tabs');
          expect(_focusIn<TextTabs>(), isFalse);
          // DOWN back: tabs -> sort/filter -> content (two presses).
          await _press(t, LogicalKeyboardKey.arrowDown);
          expect(
            _focusIn<TextTabs>(),
            isTrue,
            reason: '$tab DOWN -> sort/filter',
          );
          expect(_focusIn<LineTabs>(), isFalse);
          await _press(t, LogicalKeyboardKey.arrowDown);
          expect(_inContent(), isTrue, reason: '$tab DOWN -> content');
        }
        await _frames(t, 8);
      }
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV library: sort bar LEFT/RIGHT pick the key, OK flips A-Z / Z-A',
    (t) async {
      final app = libraryApp();
      addTearDown(app.dispose);
      app.replace('/library/songs');
      await boot(t, app);
      await _enterContent(t);
      expect(_inContent(), isTrue, reason: 'focus: ${_focusedKey()}');
      // UP -> the sort/filter row directly above the content.
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(_focusIn<TextTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      final bar = FocusManager.instance.primaryFocus;
      expect(app.songSort, LibrarySongSort.added);
      expect(find.text('加入时间'), findsOneWidget);
      expect(find.text('标题 A-Z'), findsOneWidget);

      // RIGHT / LEFT switch the sort key at once, no OK, and the bar keeps focus.
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(app.songSort, LibrarySongSort.title);
      expect(app.songSortDescending, isFalse);
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);
      expect(find.text('标题 A-Z'), findsOneWidget);

      // OK on the active key flips the direction (标题 A-Z -> 标题 Z-A), the same
      // as tapping the selected tab again with a pointer.
      await _press(t, LogicalKeyboardKey.select);
      expect(app.songSort, LibrarySongSort.title);
      expect(app.songSortDescending, isTrue);
      expect(find.text('标题 Z-A'), findsOneWidget);
      expect(find.text('标题 A-Z'), findsNothing);
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);
      // OK again flips back.
      await _press(t, LogicalKeyboardKey.select);
      expect(app.songSortDescending, isFalse);
      expect(find.text('标题 A-Z'), findsOneWidget);

      // RIGHT -> 艺人 A-Z; OK -> 艺人 Z-A; RIGHT -> 专辑 A-Z (fresh key, A-Z);
      // RIGHT at the end stays on 专辑.
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(app.songSort, LibrarySongSort.artist);
      await _press(t, LogicalKeyboardKey.select);
      expect(app.songSortDescending, isTrue);
      expect(find.text('艺人 Z-A'), findsOneWidget);
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(app.songSort, LibrarySongSort.album);
      expect(app.songSortDescending, isFalse);
      expect(find.text('专辑 A-Z'), findsOneWidget);
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(app.songSort, LibrarySongSort.album);
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);

      // LEFT back to 加入时间 (专辑 -> 艺人 -> 标题 -> 加入时间); OK there
      // changes nothing (no reverse order for the added time), and LEFT again
      // goes to the rail.
      for (var i = 0; i < 3; i++) {
        await _press(t, LogicalKeyboardKey.arrowLeft);
      }
      expect(app.songSort, LibrarySongSort.added);
      await _press(t, LogicalKeyboardKey.select);
      expect(app.songSort, LibrarySongSort.added);
      expect(app.songSortDescending, isFalse);
      expect(find.text('加入时间'), findsOneWidget);
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);
      await _press(t, LogicalKeyboardKey.arrowLeft);
      expect(_focusIn<Rail>(), isTrue, reason: 'focus: ${_focusedKey()}');
      await _frames(t, 12);
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV library albums: DOWN from the sort row lands on the shelf and the shelf scales up',
    (t) async {
      final app = libraryApp();
      addTearDown(app.dispose);
      app.replace('/library/albums');
      await boot(t, app);
      double shelfScale() => t
          .widget<Transform>(find.byKey(const ValueKey('library-shelf-scale')))
          .transform
          .entry(0, 0);
      Future<void> settle() => _frames(t, 8);

      // Launch: the rail holds the focus, so the shelf sits slightly smaller.
      expect(_focusIn<Rail>(), isTrue);
      expect(shelfScale(), closeTo(0.94, 0.001));

      // RIGHT from the rail lands on the top header tab row (row 0); DOWN
      // walks to the sort row, then into the shelf: it grows to full size.
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(_focusIn<LineTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      expect(_inContent(), isFalse);
      await settle();
      expect(shelfScale(), closeTo(0.94, 0.001));
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusIn<TextTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_inContent(), isTrue, reason: 'focus: ${_focusedKey()}');
      expect(_focusIn<LineTabs>(), isFalse);
      expect(_focusIn<TextTabs>(), isFalse);
      await settle();
      expect(shelfScale(), closeTo(1.0, 0.001));

      // UP -> the sort/filter row directly above the content: the shelf relaxes.
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(_focusIn<TextTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      await settle();
      expect(shelfScale(), closeTo(0.94, 0.001));
      // Albums sort bar: 标题 A-Z | 发行时间, and OK does not flip anything
      // (only the Songs and playlist sort bars flip).
      final bar = t.widget<TextTabs>(find.byType(TextTabs));
      expect(bar.labels, ['标题 A-Z', '发行时间']);
      expect(bar.selected, 1);
      final node = FocusManager.instance.primaryFocus;
      await _press(t, LogicalKeyboardKey.select);
      expect(t.widget<TextTabs>(find.byType(TextTabs)).labels, [
        '标题 A-Z',
        '发行时间',
      ]);
      expect(identical(FocusManager.instance.primaryFocus, node), isTrue);
      // LEFT / RIGHT pick the other sort key at once, no OK; LEFT at the first
      // key goes to the rail.
      await _press(t, LogicalKeyboardKey.arrowLeft);
      expect(t.widget<TextTabs>(find.byType(TextTabs)).selected, 0);
      expect(identical(FocusManager.instance.primaryFocus, node), isTrue);
      await _press(t, LogicalKeyboardKey.arrowLeft);
      expect(_focusIn<Rail>(), isTrue, reason: 'focus: ${_focusedKey()}');

      // RIGHT on a library page always lands on the top header tab row again
      // (not on the remembered sort bar); DOWN twice lands on the shelf again
      // and it grows back to full size.
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(_focusIn<LineTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      expect(_focusIn<TextTabs>(), isFalse);
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusIn<TextTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_inContent(), isTrue, reason: 'focus: ${_focusedKey()}');
      expect(_focusIn<TextTabs>(), isFalse);
      expect(_focusIn<LineTabs>(), isFalse);
      await settle();
      expect(shelfScale(), closeTo(1.0, 0.001));

      // The shelf is one focus target: RIGHT walks its records, LEFT back to the
      // first record and one more LEFT goes to the rail; RIGHT at the last
      // record stays put.
      for (var i = 0; i < 14; i++) {
        await _press(t, LogicalKeyboardKey.arrowRight);
        expect(
          _inContent(),
          isTrue,
          reason: 'after right $i: ${_focusedKey()}',
        );
      }
      final last = FocusManager.instance.primaryFocus;
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(identical(FocusManager.instance.primaryFocus, last), isTrue);
      await _pressUntil(
        t,
        LogicalKeyboardKey.arrowLeft,
        () => _focusIn<Rail>(),
        max: 16,
      );
      expect(_focusIn<Rail>(), isTrue, reason: 'focus: ${_focusedKey()}');
      await settle();
      expect(shelfScale(), closeTo(0.94, 0.001));
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV library albums: OK on the shelf opens the focused album (select and gamepad A)',
    (t) async {
      final app = libraryApp();
      addTearDown(app.dispose);
      app.replace('/library/albums');
      await boot(t, app);
      // RIGHT from the rail lands on the tab row; DOWN walks sort -> shelf.
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(_focusIn<LineTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusIn<TextTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_inContent(), isTrue, reason: 'focus: ${_focusedKey()}');
      // The remote's OK is `select` (the D-pad centre), not the keyboard's Enter.
      await _press(t, LogicalKeyboardKey.select);
      await _frames(t, 8);
      expect(
        app.path,
        startsWith('/album/'),
        reason: 'select opens the focused album',
      );

      // Back to the library: the shelf is focused again and gamepad A (or
      // space) also opens the album.
      app.back();
      await _frames(t, 12);
      expect(app.path, '/library/albums');
      await _enterContent(t);
      expect(_inContent(), isTrue, reason: 'focus: ${_focusedKey()}');
      await _press(t, LogicalKeyboardKey.gameButtonA);
      await _frames(t, 8);
      expect(
        app.path,
        startsWith('/album/'),
        reason: 'gamepad A opens the focused album',
      );
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV library: content rows stop at the right end and leave left to rail',
    (t) async {
      final app = libraryApp();
      addTearDown(app.dispose);
      app.replace('/library/albums');
      await boot(t, app);
      await _enterContent(t);
      expect(_inContent(), isTrue);

      // RIGHT moves along the album shelf but never leaves the page content.
      for (var i = 0; i < 14; i++) {
        await _press(t, LogicalKeyboardKey.arrowRight);
        expect(_focusIn<PageHost>(), isTrue);
        expect(_focusIn<LineTabs>(), isFalse);
        expect(_focusIn<TextTabs>(), isFalse);
        expect(_focusIn<Rail>(), isFalse);
      }
      // LEFT eventually leaves the row for the rail.
      await _pressUntil(
        t,
        LogicalKeyboardKey.arrowLeft,
        () => _focusIn<Rail>(),
        max: 16,
      );
      expect(_focusIn<Rail>(), isTrue, reason: 'focus: ${_focusedKey()}');
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV home: mode cards move right along the row and stop at the end',
    (t) async {
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      app.sources.add(_DemoSource());
      app.setSource('demo');
      await boot(t, app);
      expect(app.path, '/home');
      await _waitFor(t, find.byType(ModesSection));
      expect(_focusIn<Rail>(), isTrue);
      await _enterContent(t);
      expect(_focusIn<PageHost>(), isTrue);
      expect(_focusIn<ModesSection>(), isTrue);

      // First hero (私人FM, left column).
      final first = _focusedRect();
      expect(first, isNotNull);
      final modes = t.getRect(find.byType(ModesSection));
      expect(first!.center.dx, lessThan(modes.center.dx));

      // RIGHT -> 心动模式 (second hero, right column).
      await _press(t, LogicalKeyboardKey.arrowRight);
      final second = _focusedRect();
      expect(second, isNotNull);
      expect(second!.center.dx, greaterThan(modes.center.dx));
      expect(_focusIn<ModesSection>(), isTrue);

      // RIGHT at the row end does nothing: no jump down to a shelf or row below.
      final end = FocusManager.instance.primaryFocus;
      for (var i = 0; i < 4; i++) {
        await _press(t, LogicalKeyboardKey.arrowRight);
        expect(identical(FocusManager.instance.primaryFocus, end), isTrue);
      }
      expect(_focusIn<ModesSection>(), isTrue);

      // LEFT -> back to 私人FM; LEFT again -> rail.
      await _press(t, LogicalKeyboardKey.arrowLeft);
      expect(_focusIn<ModesSection>(), isTrue);
      expect(_focusedRect()!.center.dx, lessThan(modes.center.dx));
      final remembered = FocusManager.instance.primaryFocus;
      await _press(t, LogicalKeyboardKey.arrowLeft);
      expect(_focusIn<Rail>(), isTrue, reason: 'focus: ${_focusedKey()}');
      // RIGHT from the rail returns to the remembered card (私人FM), not to the
      // first card of the page.
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(_focusIn<ModesSection>(), isTrue);
      expect(identical(FocusManager.instance.primaryFocus, remembered), isTrue);
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV rail: switching tabs keeps per-section stacks (Back on Home is the home rule)',
    (t) async {
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      app.sources.add(_DemoSource(dailyFirst: true));
      app.setSource('demo');
      if (app.path != '/home') app.replace('/home');
      await boot(t, app);
      expect(app.path, '/home');
      expect(_focusIn<Rail>(), isTrue);
      // DOWN along the rail (r8 order): Home -> Library -> Discover -> Search.
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(app.path.startsWith('/library'), isTrue);
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(app.path, '/discover');
      // UP twice back to Home. The tabs are peers: the history is not a trail
      // of visited tabs, so Back at Home reaches the home rule (Now Playing +
      // exit hint) instead of walking back to Library / Discover.
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(app.path.startsWith('/library'), isTrue);
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(app.path, '/home');
      expect(app.canBack, isFalse);
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('TV home: Continue Playing card copies the Heartbeat hero card', (
    t,
  ) async {
    final app = AppState()..clearQueue();
    addTearDown(app.dispose);
    app.sources.add(_DemoSource());
    app.setSource('demo');
    // Prefs may already point at 'demo' from an earlier test, which makes
    // setSource a no-op; make sure the home page is showing.
    if (app.path != '/home') app.replace('/home');
    await boot(t, app);
    await _waitFor(t, find.byType(ModesSection));
    expect(_focusIn<Rail>(), isTrue);
    // Nothing to continue yet, and the old Library shortcut is gone.
    expect(find.byKey(const ValueKey('home-continue')), findsNothing);
    expect(find.byKey(const ValueKey('home-library')), findsNothing);
    expect(find.text('继续播放'), findsNothing);
    await _enterContent(t);
    expect(_focusIn<ModesSection>(), isTrue);

    // A bulk start (Play on a playlist) stays on the page and fills the queue.
    app.playList([_track('a')]);
    await _frames(t);
    expect(app.npOpen, isFalse);
    final cont = find.byKey(const ValueKey('home-continue'));
    await _waitFor(t, cont);
    expect(cont, findsOneWidget);
    // r8: text is "继续播放：歌名 歌手" and the card sits in the LEFT hero
    // slot with the Heartbeat (心动模式) card on the RIGHT.
    expect(find.textContaining('继续播放：Song a'), findsWidgets);
    expect(find.text('继续回到当前播放'), findsNothing);

    // The demo modes are 私人FM | 心动模式 (heroes) and 每日推荐 (small row).
    // The hero row holds two large cards: Continue Playing left, Heartbeat
    // right, 私人FM dropping to the rows.
    final modes = t.getRect(find.byType(ModesSection));
    final heart = t.getRect(find.text('心动模式'));
    final fm = t.getRect(find.text('私人FM'));
    final card = t.getRect(cont);
    expect(card.height, greaterThan(150));
    expect(card.left, lessThan(modes.center.dx));
    expect(heart.left, greaterThan(modes.center.dx));
    expect(heart.left, greaterThan(card.left));
    expect(card.right, lessThanOrEqualTo(heart.left));
    // 私人FM moved to the small row below the heroes; the recommendation shelf
    // still comes below the modes block.
    expect(fm.top, greaterThan(card.bottom));
    expect(t.getRect(find.text('推荐歌单')).top, greaterThan(fm.bottom));

    // The left hero slot is the Continue Playing card and the right hero
    // slot is the Heartbeat card: the hero row's first focus stop (LEFT end)
    // sits in the card's column, and RIGHT moves into the Heartbeat column.
    await _enterContent(t);
    expect(_focusIn<ModesSection>(), isTrue);
    await _press(t, LogicalKeyboardKey.arrowLeft);
    final leftStop = _focusedRect();
    expect(leftStop, isNotNull);
    expect(leftStop!.left, lessThan(modes.center.dx));
    expect(leftStop.top, inInclusiveRange(card.top - 40, card.bottom + 40));
    // The Heartbeat hero (right column) is reachable too: RIGHT from the
    // Continue Playing card leaves the left column.
    await _pressUntil(
      t,
      LogicalKeyboardKey.arrowRight,
      () {
        final f = _focusedRect();
        return f != null && f.left >= modes.center.dx;
      },
      max: 5,
    );
    expect(_focusedRect()!.left, greaterThanOrEqualTo(modes.center.dx));
    await t.pump(const Duration(seconds: 3));
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'TV home: Continue Playing card is a small row after Heartbeat when Heartbeat is a row',
    (t) async {
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      // NetEase order: 每日推荐 | 私人FM (heroes), 心动模式 (small row).
      app.sources.add(_DemoSource(dailyFirst: true));
      app.setSource('demo');
      if (app.path != '/home') app.replace('/home');
      await boot(t, app);
      await _waitFor(t, find.byType(ModesSection));
      app.playList([_track('a')]);
      await _frames(t);
      final cont = find.byKey(const ValueKey('home-continue'));
      await _waitFor(t, cont);
      expect(cont, findsOneWidget);

      final modes = t.getRect(find.byType(ModesSection));
      final heart = t.getRect(find.text('心动模式'));
      final hero = t.getRect(find.text('每日推荐'));
      final card = t.getRect(cont);
      // 80-high row, not a 200-high hero.
      expect(card.height, lessThan(100));
      // Below the heroes, in the same small row as 心动模式, on its LEFT (r8:
      // Continue Playing left, Heartbeat right). The pair stretches to fill
      // the row (no empty third column on the right).
      expect(card.top, greaterThan(hero.bottom));
      expect(card.center.dy, closeTo(heart.center.dy, 12));
      expect(card.left, closeTo(modes.left, 2));
      expect(card.right, lessThan(heart.left));
      // The pair fills the block: the Heartbeat text is well inside the
      // block's right half (its card stretches to the right edge).
      expect(heart.left, greaterThan(card.right));
      expect(heart.left, greaterThanOrEqualTo(modes.center.dx));

      // DOWN from the heroes lands on the small row; LEFT reaches the
      // Continue Playing card at the row's left end, RIGHT moves to 心动模式.
      await _enterContent(t);
      expect(_focusIn<ModesSection>(), isTrue);
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusIn<ModesSection>(), isTrue);
      bool onCard() {
        final f = _focusedRect();
        return f != null &&
            f.left >= card.left - 16 &&
            f.left < card.right &&
            f.top >= card.top - 12 &&
            f.top <= card.bottom + 12;
      }

      await _pressUntil(t, LogicalKeyboardKey.arrowLeft, onCard, max: 4);
      expect(onCard(), isTrue, reason: 'focus ${_focusedRect()} card $card');
      // RIGHT walks the row from the Continue Playing card to 心动模式: the
      // focus moves right within the same row band.
      await _pressUntil(
        t,
        LogicalKeyboardKey.arrowRight,
        () {
          final f = _focusedRect();
          return f != null && f.left >= modes.center.dx;
        },
        max: 5,
      );
      final afterRight = _focusedRect()!;
      expect(afterRight.left, greaterThanOrEqualTo(modes.center.dx));
      expect(
        afterRight.top,
        inInclusiveRange(card.top - 12, card.bottom + 12),
        reason: 'focus $afterRight row $card',
      );
      // Back on the Continue Playing card, OK returns to Now Playing.
      await _pressUntil(t, LogicalKeyboardKey.arrowLeft, onCard, max: 5);
      expect(onCard(), isTrue, reason: 'focus ${_focusedRect()} card $card');

      // OK returns to Now Playing.
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await _frames(t);
      expect(app.npOpen, isTrue);
      await t.pump(const Duration(seconds: 3));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV home: OK on the station hero card starts the station; OK again toggles playback',
    (t) async {
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      final prevEngine = AppState.engineFactory;
      AppState.engineFactory = _StubEngine.new;
      addTearDown(() => AppState.engineFactory = prevEngine);
      app.sources.add(_StationSource());
      app.setSource('stations');
      if (app.path != '/home') app.replace('/home');
      await boot(t, app);
      await _waitFor(t, find.byType(ModesSection));
      await _enterContent(t);
      expect(
        _focusIn<ModesSection>(),
        isTrue,
        reason: 'focus: ${_focusedKey()}',
      );
      // First hero is 每日推荐 (a playlist card), RIGHT moves to the 私人FM
      // station hero.
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(
        _focusIn<ModesSection>(),
        isTrue,
        reason: 'focus: ${_focusedKey()}',
      );
      final card = FocusManager.instance.primaryFocus;
      expect(card, isNotNull);
      expect(app.station, isNull);

      // OK (select) on the card starts the station: the queue fills with the
      // station's preview tracks, the card is now the playing station.
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await _frames(t, 16);
      expect(app.station, ('stations', 'fm'));
      expect(app.queue, isNotEmpty);
      expect(app.queueName, '私人FM');
      expect(identical(FocusManager.instance.primaryFocus, card), isTrue);

      // OK on the card of the current station toggles playback (like the Play
      // pill, which the D-pad skips), it does not restart the station.
      final before = app.index;
      final wasPlaying = app.playing;
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await _frames(t, 8);
      expect(app.playing, !wasPlaying);
      expect(app.index, before);
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await _frames(t, 8);
      expect(app.playing, wasPlaying);
      expect(app.index, before);
      await t.pump(const Duration(seconds: 3));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV discover: category rows keep their edges and the grid moves row by row',
    (t) async {
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      app.sources.add(_DemoSource());
      app.setSource('demo');
      await boot(t, app);
      app.go('/discover');
      await _frames(t);
      await _waitFor(t, find.byType(CategoryCards));
      await _enterContent(t);
      expect(_focusIn<PageHost>(), isTrue);
      // Entering the content lands on the first category card.
      expect(
        _focusIn<CategoryCards>(),
        isTrue,
        reason: 'focus: ${_focusedKey()}',
      );

      // RIGHT walks the category row and stops at its end — never drops into
      // the category chips or the grid below.
      var last = FocusManager.instance.primaryFocus;
      for (var i = 0; i < 8; i++) {
        await _press(t, LogicalKeyboardKey.arrowRight);
        expect(_focusIn<CategoryCards>(), isTrue, reason: 'after right $i');
        last = FocusManager.instance.primaryFocus;
      }
      expect(identical(FocusManager.instance.primaryFocus, last), isTrue);

      // LEFT at the start of the row goes to the rail.
      await _pressUntil(
        t,
        LogicalKeyboardKey.arrowLeft,
        () => _focusIn<Rail>(),
        max: 10,
      );
      expect(_focusIn<Rail>(), isTrue, reason: 'focus: ${_focusedKey()}');
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(_focusIn<PageHost>(), isTrue);

      // DOWN reaches the filter chips row; RIGHT stays within the chip rows and
      // stops at the end of the last row.
      await _pressUntil(
        t,
        LogicalKeyboardKey.arrowDown,
        () => _focusIn<CategoryChip>(),
        max: 4,
      );
      expect(
        _focusIn<CategoryChip>(),
        isTrue,
        reason: 'focus: ${_focusedKey()}',
      );
      for (var i = 0; i < 10; i++) {
        await _press(t, LogicalKeyboardKey.arrowRight);
        expect(_focusIn<CategoryChip>(), isTrue, reason: 'chip after right $i');
      }
      final chipEnd = FocusManager.instance.primaryFocus;
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(identical(FocusManager.instance.primaryFocus, chipEnd), isTrue);

      // DOWN into the grid: RIGHT stays on the grid's row.
      await _pressUntil(
        t,
        LogicalKeyboardKey.arrowDown,
        () => _focusIn<CardGrid>(),
        max: 4,
      );
      expect(_focusIn<CardGrid>(), isTrue, reason: 'focus: ${_focusedKey()}');
      for (var i = 0; i < 10; i++) {
        await _press(t, LogicalKeyboardKey.arrowRight);
        expect(_focusIn<CardGrid>(), isTrue, reason: 'grid after right $i');
      }
      // DOWN moves to the next row (same grid).
      final row1 = _focusedRect();
      await _press(t, LogicalKeyboardKey.arrowDown);
      final row2 = _focusedRect();
      expect(_focusIn<CardGrid>(), isTrue);
      expect(row2!.top, greaterThan(row1!.top));
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV playlist page: sort bar is focus = select, OK flips the direction',
    (t) async {
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      app.sources.add(_DemoSource());
      app.setSource('demo');
      await boot(t, app);
      app.go(AppState.remoteRoute('playlist', 'demo', 'pl1'));
      await _frames(t, 12);
      await _waitFor(t, find.byType(PlaylistPage));
      await _frames(t, 12);
      // The page opens on its Play button (TvFocusFirst), no keyboard.
      expect(find.byType(EditableText), findsNothing);
      expect(_focusIn<PlayPill>(), isTrue, reason: 'focus: ${_focusedKey()}');

      // DOWN -> the sort row (a Navigation bar): 默认 | 标题 A-Z | 专辑 A-Z.
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusIn<TextTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      TextTabs bar() => t.widget<TextTabs>(find.byType(TextTabs));
      expect(bar().labels, ['默认', '标题 A-Z', '专辑 A-Z']);
      final node = FocusManager.instance.primaryFocus;

      // RIGHT / LEFT pick another sort key at once, no OK, focus stays on the bar.
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(bar().selected, 1);
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(bar().selected, 2);
      // RIGHT at the end of the row stays (nothing to the right of the bar).
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(bar().selected, 2);
      expect(identical(FocusManager.instance.primaryFocus, node), isTrue);

      // OK flips the direction of the active key: 专辑 A-Z -> 专辑 Z-A.
      await _press(t, LogicalKeyboardKey.select);
      expect(bar().labels[2], '专辑 Z-A');
      expect(bar().selected, 2);
      expect(identical(FocusManager.instance.primaryFocus, node), isTrue);
      // OK again flips back.
      await _press(t, LogicalKeyboardKey.select);
      expect(bar().labels[2], '专辑 A-Z');
      expect(identical(FocusManager.instance.primaryFocus, node), isTrue);
      // Moving to another key leaves it A-Z.
      await _press(t, LogicalKeyboardKey.arrowLeft);
      expect(bar().selected, 1);
      expect(bar().labels[1], '标题 A-Z');

      // LEFT back to 默认; LEFT at the first key goes to the filter button of
      // the same row, LEFT again goes to the rail.
      await _press(t, LogicalKeyboardKey.arrowLeft);
      expect(bar().selected, 0);
      expect(identical(FocusManager.instance.primaryFocus, node), isTrue);
      await _press(t, LogicalKeyboardKey.arrowLeft);
      expect(
        _focusIn<TvFilterButton>(),
        isTrue,
        reason: 'focus: ${_focusedKey()}',
      );
      await _press(t, LogicalKeyboardKey.arrowLeft);
      expect(_focusIn<Rail>(), isTrue, reason: 'focus: ${_focusedKey()}');

      // RIGHT from the rail returns to the remembered control (the filter
      // button); RIGHT again lands on the sort bar, still at 默认.
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(
        _focusIn<TvFilterButton>(),
        isTrue,
        reason: 'focus: ${_focusedKey()}',
      );
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(_focusIn<TextTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      expect(bar().selected, 0);

      // DOWN from the bar -> the first song row; LEFT at the row start -> rail.
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_inContent(), isTrue, reason: 'focus: ${_focusedKey()}');
      await _press(t, LogicalKeyboardKey.arrowLeft);
      expect(_focusIn<Rail>(), isTrue, reason: 'focus: ${_focusedKey()}');
      await _frames(t, 12);
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV playlist: OK on the currently playing row reopens Now Playing',
    (t) async {
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      app.sources.add(_DemoSource());
      app.setSource('demo');
      await boot(t, app, tvInput: true);
      // The first track of the demo playlist is already the current track (set
      // after launch: a restored queue would open Now Playing right away).
      app.queue = [
        Track.of(
          m.Track(
            id: 'pt0',
            name: 'Track 00',
            source: 'demo',
            duration: 180000,
          ),
        ),
      ];
      app.index = 0;
      app.go(AppState.remoteRoute('playlist', 'demo', 'pl1'));
      await _frames(t, 12);
      await _waitFor(t, find.byType(PlaylistPage));
      await _frames(t, 12);
      expect(_focusIn<PlayPill>(), isTrue, reason: 'focus: ${_focusedKey()}');
      // The playing row is marked (accent title) — the first song row.
      expect(find.text('Track 00'), findsOneWidget);

      // DOWN -> sort row, DOWN -> the first song row (the playing one).
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusIn<TextTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_inContent(), isTrue, reason: 'focus: ${_focusedKey()}');
      expect(_focusIn<TextTabs>(), isFalse);
      expect(_focusIn<PlayPill>(), isFalse);

      // OK (select, through the real remote handler) on the playing row opens
      // Now Playing instead of pausing; the playlist page stays underneath.
      expect(app.npOpen, isFalse);
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await _frames(t, 16);
      expect(
        app.npOpen,
        isTrue,
        reason: 'OK on the playing row reopens Now Playing',
      );
      expect(app.path, AppState.remoteRoute('playlist', 'demo', 'pl1'));
      expect(app.index, 0);
      await t.pump(const Duration(seconds: 3));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV rail: tabs are a vertical focus = select bar — UP/DOWN switch tabs at once',
    (t) async {
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      app.sources.add(_DemoSource());
      app.setSource('demo');
      await boot(t, app);
      app.go('/home');
      await _frames(t);
      expect(app.path, '/home');
      expect(_focusIn<Rail>(), isTrue, reason: 'focus: ${_focusedKey()}');
      final bar = FocusManager.instance.primaryFocus;
      bool lit(String icon) => t
          .widget<TvFocusSelectHighlight>(
            find.descendant(
              of: find.byKey(ValueKey('nav-$icon')),
              matching: find.byType(TvFocusSelectHighlight),
            ),
          )
          .focused;
      expect(lit('home'), isTrue);
      expect(lit('compass'), isFalse);
      expect(lit('library'), isFalse);

      // No OK: DOWN switches to the next tab at once and the bar keeps the
      // focus. r8 rail order: Home -> Library -> Discover -> Search -> Settings.
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(app.path, app.defaultLibraryPath);
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);
      expect(lit('library'), isTrue);
      expect(lit('home'), isFalse);
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(app.path, '/discover');
      expect(lit('compass'), isTrue);
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(app.path, '/search');
      expect(lit('search'), isTrue);
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(app.path, '/settings');
      expect(lit('gear'), isTrue);
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);

      // DOWN at Settings leaves the bar for the avatar (an Action stop, like
      // the Now Playing cover): the focus block goes off.
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusedKey(), 'sidebar-avatar');
      expect(lit('gear'), isFalse);
      expect(lit('home'), isFalse);
      expect(app.path, '/settings');

      // UP returns to the bar on the active tab (Settings) — no tab change.
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(_focusIn<Rail>(), isTrue);
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);
      expect(lit('gear'), isTrue);
      expect(app.path, '/settings');

      // UP walks back through the tabs, switching them on the way (r8 order).
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(app.path, '/search');
      expect(lit('search'), isTrue);
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(app.path, '/discover');
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(app.path, app.defaultLibraryPath);
      expect(lit('library'), isTrue);
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(app.path, '/home');
      expect(lit('home'), isTrue);
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);

      // UP at the top of the tab list does NOT wrap to the avatar: with no
      // queue there is nothing above the bar, so the focus stays on the bar
      // (Home still active) and the bar bounces off the wall — it moves DOWN
      // (+y) during the first 80 ms and springs back to rest after 240 ms.
      final bounce = _bounceOf(t, 'nav-home');
      final bounces = bounce.bounceCount;
      final homeTop = t.getRect(find.byKey(const ValueKey('nav-home'))).top;
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump(); // the ticker starts on this frame
      await t.pump(const Duration(milliseconds: 60));
      expect(_focusIn<Rail>(), isTrue);
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);
      expect(_focusedKey(), isNull);
      expect(lit('home'), isTrue);
      expect(app.path, '/home');
      expect(bounce.bounceCount, bounces + 1);
      expect(bounce.isBouncing, isTrue);
      expect(bounce.displacement.dy, greaterThan(1));
      expect(_bounceY(t, 'nav-home'), greaterThan(1));
      expect(
        t.getRect(find.byKey(const ValueKey('nav-home'))).top,
        greaterThan(homeTop + 1),
        reason: 'the focused bar moves down away from the top wall',
      );
      await t.pump(const Duration(milliseconds: 250));
      expect(bounce.isBouncing, isFalse);
      expect(bounce.displacement, Offset.zero);
      expect(_bounceY(t, 'nav-home'), closeTo(0, 0.001));
      expect(
        t.getRect(find.byKey(const ValueKey('nav-home'))).top,
        closeTo(homeTop, 0.01),
      );
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV rail: UP from Home reaches the Now Playing cover (OK opens), DOWN returns to Home',
    (t) async {
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      app.sources.add(_DemoSource());
      app.setSource('demo');
      await boot(t, app);
      app.go('/home');
      await _frames(t);
      expect(app.npOpen, isFalse);
      app.queue = [_track('a')];
      app.notifyListeners();
      await _frames(t);
      expect(find.byKey(const ValueKey('rail-now')), findsOneWidget);
      final bar = FocusManager.instance.primaryFocus;
      bool lit(String icon) => t
          .widget<TvFocusSelectHighlight>(
            find.descendant(
              of: find.byKey(ValueKey('nav-$icon')),
              matching: find.byType(TvFocusSelectHighlight),
            ),
          )
          .focused;
      expect(lit('home'), isTrue);

      // UP at Home: the cover (Action stop) takes the focus; the tab list
      // highlight goes off and nothing switches.
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(_focusedKey(), 'rail-now');
      expect(lit('home'), isFalse);
      expect(app.path, '/home');
      expect(app.npOpen, isFalse);

      // DOWN from the cover returns to the tab bar on Home.
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusIn<Rail>(), isTrue);
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);
      expect(lit('home'), isTrue);

      // UP again, then OK opens Now Playing.
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(_focusedKey(), 'rail-now');
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await _frames(t);
      expect(app.npOpen, isTrue);
      expect(_focusIn<NowPlayingHost>(), isTrue);

      // Closing Now Playing returns to the cover; DOWN goes back to Home.
      app.closeNowPlaying();
      await _frames(t);
      expect(_focusedKey(), 'rail-now');
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusIn<Rail>(), isTrue);
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);
      expect(lit('home'), isTrue);
      await t.pump(const Duration(seconds: 3));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV rail: LEFT from content lands on the tab bar (active tab), not the cover',
    (t) async {
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      app.sources.add(_DemoSource());
      app.setSource('demo');
      await boot(t, app);
      app.go('/home');
      await _frames(t);
      app.queue = [_track('a')];
      app.notifyListeners();
      await _frames(t);
      final bar = FocusManager.instance.primaryFocus;
      bool lit(String icon) => t
          .widget<TvFocusSelectHighlight>(
            find.descendant(
              of: find.byKey(ValueKey('nav-$icon')),
              matching: find.byType(TvFocusSelectHighlight),
            ),
          )
          .focused;

      // RIGHT enters the page content.
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(_inContent(), isTrue, reason: 'focus: ${_focusedKey()}');

      // LEFT walks back to the rail tab bar (active tab = Home, highlighted),
      // never the Now Playing cover at the top.
      await _pressUntil(
        t,
        LogicalKeyboardKey.arrowLeft,
        () => _focusIn<Rail>(),
        max: 8,
      );
      expect(_focusIn<Rail>(), isTrue, reason: 'focus: ${_focusedKey()}');
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);
      expect(_focusedKey(), isNull);
      expect(lit('home'), isTrue, reason: 'lit: home=${lit('home')}');
      expect(app.path, '/home');

      // RIGHT returns to the content (the remembered control).
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(_inContent(), isTrue, reason: 'focus: ${_focusedKey()}');
      expect(identical(FocusManager.instance.primaryFocus, bar), isFalse);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV rail: ♫ logo sits at the top in the avatar column; the cover follows below it',
    (t) async {
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      app.sources.add(_DemoSource());
      app.setSource('demo');
      await boot(t, app);
      app.queue = [_track('a')];
      app.notifyListeners();
      await _frames(t);
      final logo = t.getRect(find.byKey(const ValueKey('rail-logo')));
      final avatar = t.getRect(find.byKey(const ValueKey('sidebar-avatar')));
      final cover = t.getRect(find.byKey(const ValueKey('rail-now')));
      final home = t.getRect(find.byKey(const ValueKey('nav-home')));
      // 48×48 badge (same tile as the tabs) at the very top (16 px inset),
      // centred in the 72 px rail — the same column as the 40 px avatar at the
      // bottom (24 px inset).
      expect(logo.size, const Size(48, 48));
      expect(logo.top, closeTo(16, 0.01));
      expect(logo.center.dx, closeTo(36, 0.01));
      expect(avatar.size, const Size(40, 40));
      expect(avatar.center.dx, closeTo(36, 0.01));
      expect(avatar.bottom, closeTo(800 - 24, 0.01));
      // Order top -> bottom: logo, Now Playing cover, then the tab list, then
      // the avatar at the bottom.
      expect(cover.top, greaterThanOrEqualTo(logo.bottom));
      expect(home.top, greaterThanOrEqualTo(cover.bottom));
      expect(avatar.top, greaterThanOrEqualTo(home.bottom));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV artist page: UP from the first hot track lands on 全部 (single-control band)',
    (t) async {
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      app.sources.add(_DemoSource(hotCount: 8));
      app.setSource('demo');
      await boot(t, app);
      app.go(AppState.remoteRoute('artist', 'demo', 'ar1'));
      await _frames(t, 12);
      await _waitFor(t, find.byType(ArtistPage));
      await _frames(t, 12);
      final allLabel = find.byWidgetPredicate(
        (w) => w is RichText && w.text.toPlainText() == '全部',
      );
      Rect allRect() => t.getRect(allLabel);
      bool onAll() {
        final r = _focusedRect();
        return r != null && r.overlaps(allRect());
      }

      // Launch focus is the actions row (Play). DOWN lands on 全部 in the
      // hot-tracks heading, DOWN again on the first hot track row.
      expect(onAll(), isFalse);
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(onAll(), isTrue, reason: 'focus: ${_focusedRect()}');
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_inContent(), isTrue);
      expect(onAll(), isFalse);
      expect(_focusedRect()!.width, greaterThan(400), reason: 'hot track row');
      expect(_focusedRect()!.top, greaterThan(allRect().bottom));

      // UP from the first hot track: the band directly above it holds exactly
      // one focusable control (全部, far right of the heading), so UP lands on
      // it regardless of the column alignment.
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(onAll(), isTrue, reason: 'focus: ${_focusedRect()}');
      // DOWN returns to the hot track rows.
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_inContent(), isTrue);
      expect(onAll(), isFalse);
      expect(_focusedRect()!.top, greaterThan(allRect().bottom));

      // UP from 全部 reaches the actions row above (Play / Follow / More) and
      // DOWN comes back to 全部.
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(onAll(), isTrue, reason: 'focus: ${_focusedRect()}');
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(onAll(), isFalse);
      expect(_inContent(), isTrue);
      expect(_focusedRect()!.bottom, lessThan(allRect().top));
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(onAll(), isTrue, reason: 'focus: ${_focusedRect()}');
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('TV artist page: only one Back button is focusable at a time', (
    t,
  ) async {
    final app = AppState()..clearQueue();
    addTearDown(app.dispose);
    app.sources.add(_DemoSource());
    app.setSource('demo');
    await boot(t, app);
    app.go(AppState.remoteRoute('artist', 'demo', 'ar1'));
    await _frames(t, 12);
    await _waitFor(t, find.byType(ArtistPage));
    await _frames(t, 12);
    expect(find.byType(BackBtn), findsNWidgets(2));

    // A Back button counts as focusable unless an ExcludeFocus(excluding:
    // true) sits above it (the hidden sticky bar, or the scrolled-away
    // header). The sticky one is the Back inside the AnimatedSlide bar.
    List<bool> focusableBacks() {
      final out = <bool>[];
      for (final e in find.byType(BackBtn).evaluate()) {
        var excluded = false;
        e.visitAncestorElements((a) {
          final w = a.widget;
          if (w is ExcludeFocus && w.excluding) {
            excluded = true;
            return false;
          }
          return true;
        });
        if (excluded) continue;
        out.add(e.findAncestorWidgetOfExactType<AnimatedSlide>() != null);
      }
      return out;
    }

    // At the top the sticky bar is hidden: only the header Back is focusable.
    expect(focusableBacks(), [false]);

    // Scroll past the avatar: the sticky bar appears, the header Back
    // scrolls away and leaves the focus tree; only the sticky Back stays.
    await t.drag(find.byType(SingleChildScrollView), const Offset(0, -420));
    await _frames(t, 12);
    expect(focusableBacks(), [true]);

    // Scrolling back to the top swaps them again.
    await t.drag(find.byType(SingleChildScrollView), const Offset(0, 420));
    await _frames(t, 12);
    expect(focusableBacks(), [false]);
    expect(t.takeException(), isNull);
  });

  testWidgets('TV artist page: album / singles tabs are a focus = select bar', (
    t,
  ) async {
    final app = AppState()..clearQueue();
    addTearDown(app.dispose);
    app.sources.add(_DemoSource());
    app.setSource('demo');
    await boot(t, app);
    app.go(AppState.remoteRoute('artist', 'demo', 'ar1'));
    await _frames(t, 12);
    await _waitFor(t, find.byType(ArtistPage));
    await _frames(t, 12);
    expect(_focusIn<PageHost>(), isTrue);

    // Reach the tabs row (a Navigation bar above the album discs): DOWN to
    // the hot tracks, DOWN to the discs below the tabs, LEFT to the first
    // disc, UP to the tabs.
    // The page scrolls as the focus moves, so compare the two rects as they
    // are at the same moment.
    bool belowTabs() =>
        (_focusedRect()?.top ?? 0) > t.getRect(find.byType(LineTabs)).top + 10;
    await _pressUntil(t, LogicalKeyboardKey.arrowDown, belowTabs, max: 8);
    expect(belowTabs(), isTrue, reason: 'focus: ${_focusedRect()}');
    await _pressUntil(
      t,
      LogicalKeyboardKey.arrowLeft,
      () => (_focusedRect()?.left ?? 999) < 130,
      max: 6,
    );
    await _press(t, LogicalKeyboardKey.arrowUp);
    expect(_focusIn<LineTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
    LineTabs bar() => t.widget<LineTabs>(find.byType(LineTabs));
    expect(bar().selected, 0);
    final node = FocusManager.instance.primaryFocus;

    // RIGHT switches to 单曲与EP at once (no OK, no per-tab ring) and keeps
    // the focus on the bar; RIGHT at the end stays.
    await _press(t, LogicalKeyboardKey.arrowRight);
    expect(bar().selected, 1);
    expect(identical(FocusManager.instance.primaryFocus, node), isTrue);
    await _press(t, LogicalKeyboardKey.arrowRight);
    expect(bar().selected, 1);
    expect(identical(FocusManager.instance.primaryFocus, node), isTrue);

    // OK on the tab bar is a no-op.
    await _press(t, LogicalKeyboardKey.select);
    expect(bar().selected, 1);
    expect(identical(FocusManager.instance.primaryFocus, node), isTrue);

    // LEFT back to 专辑; LEFT again goes to the rail; RIGHT returns to the
    // remembered tab bar.
    await _press(t, LogicalKeyboardKey.arrowLeft);
    expect(bar().selected, 0);
    await _press(t, LogicalKeyboardKey.arrowLeft);
    expect(_focusIn<Rail>(), isTrue, reason: 'focus: ${_focusedKey()}');
    await _press(t, LogicalKeyboardKey.arrowRight);
    expect(_focusIn<LineTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
    expect(bar().selected, 0);

    // UP leaves the bar for the latest-release card; DOWN comes back to the
    // bar and DOWN again to the discs.
    await _press(t, LogicalKeyboardKey.arrowUp);
    expect(_focusIn<LineTabs>(), isFalse);
    expect(_inContent(), isTrue);
    await _press(t, LogicalKeyboardKey.arrowDown);
    expect(_focusIn<LineTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
    await _press(t, LogicalKeyboardKey.arrowDown);
    expect(_focusIn<LineTabs>(), isFalse);
    expect(belowTabs(), isTrue, reason: 'focus: ${_focusedRect()}');
    await _frames(t, 12);
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'TV search: field is a button (no keyboard), result tabs are focus = select',
    (t) async {
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      app.sources.add(_DemoSource());
      app.setSource('demo');
      await boot(t, app);
      app.go('/search');
      await _frames(t, 12);
      // No text field until the user presses OK on the search button.
      expect(find.byType(EditableText), findsNothing);
      expect(_focusIn<PageHost>(), isFalse);
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(
        _focusIn<TvFilterButton>(),
        isTrue,
        reason: 'focus: ${_focusedKey()}',
      );
      expect(find.byType(EditableText), findsNothing);

      // OK on the search button opens the dialog; typing and submitting runs
      // the search and closes the dialog.
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await _frames(t, 12);
      expect(find.byType(EditableText), findsOneWidget);
      await t.enterText(find.byType(EditableText), 'demo');
      await _frames(t, 4);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await _frames(t, 30);
      expect(find.byType(EditableText), findsNothing);
      final lines = find.byType(LineTabs);
      expect(lines, findsOneWidget);
      LineTabs bar() => t.widget<LineTabs>(find.byType(LineTabs));
      expect(bar().items.length, greaterThan(1));

      // DOWN from the search button lands on the result tabs (Navigation bar).
      expect(
        _focusIn<TvFilterButton>(),
        isTrue,
        reason: 'focus: ${_focusedKey()}',
      );
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusIn<LineTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      expect(bar().selected, 0);
      final node = FocusManager.instance.primaryFocus;

      // RIGHT / LEFT switch the result tab at once (no OK) and keep the focus on
      // the bar; RIGHT at the end stays.
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(bar().selected, 1);
      expect(identical(FocusManager.instance.primaryFocus, node), isTrue);
      await _pressUntil(
        t,
        LogicalKeyboardKey.arrowRight,
        () => bar().selected >= bar().items.length - 1,
        max: 8,
      );
      final last = bar().selected;
      expect(last, bar().items.length - 1);
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(bar().selected, last);
      expect(identical(FocusManager.instance.primaryFocus, node), isTrue);
      // OK on the tab bar is a no-op.
      await _press(t, LogicalKeyboardKey.select);
      expect(bar().selected, last);
      expect(identical(FocusManager.instance.primaryFocus, node), isTrue);

      // LEFT back to the first tab; LEFT again goes to the rail; RIGHT returns.
      await _pressUntil(
        t,
        LogicalKeyboardKey.arrowLeft,
        () => bar().selected == 0,
        max: 8,
      );
      expect(bar().selected, 0);
      expect(identical(FocusManager.instance.primaryFocus, node), isTrue);
      await _press(t, LogicalKeyboardKey.arrowLeft);
      expect(_focusIn<Rail>(), isTrue, reason: 'focus: ${_focusedKey()}');
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(_focusIn<LineTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');

      // DOWN from the tabs enters the results; UP returns to the tabs.
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusIn<LineTabs>(), isFalse);
      expect(_inContent(), isTrue, reason: 'focus: ${_focusedKey()}');
      await _frames(t, 12);
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV rail: no wrap — UP at the top bounces the bar, DOWN on the avatar bounces it up',
    (t) async {
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      app.sources.add(_DemoSource());
      app.setSource('demo');
      await boot(t, app);
      app.go('/home');
      await _frames(t);
      expect(app.hasQueue, isFalse);
      expect(find.byKey(const ValueKey('rail-now')), findsNothing);
      expect(_focusIn<Rail>(), isTrue, reason: 'focus: ${_focusedKey()}');
      final bar = FocusManager.instance.primaryFocus;

      // UP at Home: the tab bar is the topmost rail stop. The focus stays on
      // the bar (never lands on the avatar) and the bar bounces DOWN (+y).
      final barBounce = _bounceOf(t, 'nav-home');
      final barCount = barBounce.bounceCount;
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump(); // the ticker starts on this frame
      await t.pump(const Duration(milliseconds: 60));
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);
      expect(_focusedKey(), isNull, reason: 'not the avatar: $_focusedKey()');
      expect(barBounce.bounceCount, barCount + 1);
      expect(barBounce.displacement.dy, greaterThan(1));
      await t.pump(const Duration(milliseconds: 250));
      expect(barBounce.displacement, Offset.zero);
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);

      // Walk down the tabs to Settings, then DOWN leaves the bar for the
      // avatar (a natural neighbour).
      for (var i = 0; i < 4; i++) {
        await _press(t, LogicalKeyboardKey.arrowDown);
      }
      expect(app.path, '/settings');
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusedKey(), 'sidebar-avatar');
      final avatar = FocusManager.instance.primaryFocus;
      final avatarBounce = _bounceOf(t, 'sidebar-avatar');
      final avatarCount = avatarBounce.bounceCount;
      final avatarTop = t
          .getRect(find.byKey(const ValueKey('sidebar-avatar')))
          .top;

      // DOWN on the avatar (the bottommost rail stop): no wrap to the cover
      // or the tabs. The focus stays on the avatar and it bounces UP (−y).
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump(); // the ticker starts on this frame
      await t.pump(const Duration(milliseconds: 60));
      expect(identical(FocusManager.instance.primaryFocus, avatar), isTrue);
      expect(_focusedKey(), 'sidebar-avatar');
      expect(avatarBounce.bounceCount, avatarCount + 1);
      expect(avatarBounce.isBouncing, isTrue);
      expect(avatarBounce.displacement.dy, lessThan(-1));
      expect(_bounceY(t, 'sidebar-avatar'), lessThan(-1));
      expect(
        t.getRect(find.byKey(const ValueKey('sidebar-avatar'))).top,
        lessThan(avatarTop - 1),
        reason: 'the avatar moves up away from the bottom wall',
      );
      await t.pump(const Duration(milliseconds: 250));
      expect(avatarBounce.isBouncing, isFalse);
      expect(avatarBounce.displacement, Offset.zero);
      expect(_bounceY(t, 'sidebar-avatar'), closeTo(0, 0.001));
      expect(
        t.getRect(find.byKey(const ValueKey('sidebar-avatar'))).top,
        closeTo(avatarTop, 0.01),
      );
      expect(identical(FocusManager.instance.primaryFocus, avatar), isTrue);
      expect(app.path, '/settings');

      // UP from the avatar returns to the tab bar (Settings) — no wrap either.
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV rail: UP on the Now Playing cover bounces it down and keeps the focus',
    (t) async {
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      app.sources.add(_DemoSource());
      app.setSource('demo');
      await boot(t, app);
      app.go('/home');
      await _frames(t);
      app.queue = [_track('a')];
      app.notifyListeners();
      await _frames(t);
      final bar = FocusManager.instance.primaryFocus;
      expect(_focusIn<Rail>(), isTrue);
      // UP from Home reaches the cover (natural neighbour above the tab bar).
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(_focusedKey(), 'rail-now');
      final cover = FocusManager.instance.primaryFocus;
      final bounce = _bounceOf(t, 'rail-now');
      final count = bounce.bounceCount;
      final coverTop = t.getRect(find.byKey(const ValueKey('rail-now'))).top;

      // UP on the cover (the topmost rail stop): the focus stays on the cover
      // (no wrap to the avatar) and the cover bounces DOWN (+y).
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump(); // the ticker starts on this frame
      await t.pump(const Duration(milliseconds: 60));
      expect(identical(FocusManager.instance.primaryFocus, cover), isTrue);
      expect(_focusedKey(), 'rail-now');
      expect(bounce.bounceCount, count + 1);
      expect(bounce.displacement.dy, greaterThan(1));
      expect(_bounceY(t, 'rail-now'), greaterThan(1));
      expect(
        t.getRect(find.byKey(const ValueKey('rail-now'))).top,
        greaterThan(coverTop + 1),
      );
      await t.pump(const Duration(milliseconds: 250));
      expect(bounce.isBouncing, isFalse);
      expect(bounce.displacement, Offset.zero);
      expect(_bounceY(t, 'rail-now'), closeTo(0, 0.001));
      expect(identical(FocusManager.instance.primaryFocus, cover), isTrue);

      // DOWN from the cover returns to the tab bar on Home (natural neighbour).
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(identical(FocusManager.instance.primaryFocus, bar), isTrue);
      expect(app.path, '/home');
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV library: RIGHT from the rail lands on the top header tab row, not the content',
    (t) async {
      final app = libraryApp();
      addTearDown(app.dispose);
      app.pluginsLoaded = true;
      app.replace('/library/albums');
      await boot(t, app);
      expect(_focusIn<Rail>(), isTrue);

      // Enter the content once so the page has a remembered content control,
      // then LEFT back to the rail.
      // ignore: avoid_print
      await _enterContent(t);
      // ignore: avoid_print
      expect(_inContent(), isTrue, reason: 'focus: ${_focusedKey()}');
      final remembered = FocusManager.instance.primaryFocus;
      await _pressUntil(
        t,
        LogicalKeyboardKey.arrowLeft,
        () => _focusIn<Rail>(),
        max: 8,
      );
      expect(_focusIn<Rail>(), isTrue, reason: 'focus: ${_focusedKey()}');

      // RIGHT: the top header tab row (歌单 | 专辑 | 艺人 | 歌曲), NOT the
      // remembered content control.
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(_focusIn<LineTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      expect(_focusIn<TextTabs>(), isFalse);
      expect(_inContent(), isFalse);
      expect(identical(FocusManager.instance.primaryFocus, remembered), isFalse);
      final tabs = t.widget<LineTabs>(find.byType(LineTabs));
      expect(tabs.items.map((e) => e.$1).toList(), ['歌单', '专辑', '艺人', '歌曲']);
      expect(tabs.selected, 1, reason: '专辑: the current tab');
      final tabBar = FocusManager.instance.primaryFocus;

      // RIGHT on the tab row switches tabs at once (focus = select) and keeps
      // the focus on the bar; the content below follows (专辑 → 艺人).
      await _press(t, LogicalKeyboardKey.arrowRight);
      expect(t.widget<LineTabs>(find.byType(LineTabs)).selected, 2);
      expect(app.path, '/library/artists');
      expect(identical(FocusManager.instance.primaryFocus, tabBar), isTrue);

      // 艺人 has no sort/filter row: DOWN from the tab row lands straight in
      // the content; UP climbs back to the tab row.
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_inContent(), isTrue, reason: 'focus: ${_focusedKey()}');
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(_focusIn<LineTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV rail logo: no tile behind the music note on TV; icon enlarged, not focusable',
    (t) async {
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      app.sources.add(_DemoSource());
      app.setSource('demo');
      await boot(t, app);
      final logo = t.widget<Container>(find.byKey(const ValueKey('rail-logo')));
      expect(logo.decoration, isNull, reason: 'no tile/background on TV');
      // Still the same 48×48 box at the top of the rail.
      final rect = t.getRect(find.byKey(const ValueKey('rail-logo')));
      expect(rect.size, const Size(48, 48));
      // The music note is enlarged.
      final ico = t.widget<Ico>(
        find.descendant(
          of: find.byKey(const ValueKey('rail-logo')),
          matching: find.byType(Ico),
        ),
      );
      expect(ico.name, 'music');
      expect(ico.size, greaterThanOrEqualTo(30));
      // Not focusable: UP from the tab bar top never lands on the logo, and the
      // logo is not wrapped in a focusable Tap.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('rail-logo')),
          matching: find.byType(Focus),
        ),
        findsNothing,
      );
      expect(
        find.ancestor(
          of: find.byKey(const ValueKey('rail-logo')),
          matching: find.byType(TvFocusSelectBar),
        ),
        findsNothing,
        reason: 'the logo is not part of the rail focus-select bar',
      );
      expect(
        find.ancestor(
          of: find.byKey(const ValueKey('rail-logo')),
          matching: find.byType(Tap),
        ),
        findsNothing,
        reason: 'the logo is not a focusable Tap stop',
      );
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
    },
  );
}
