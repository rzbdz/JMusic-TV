// TV browse pages: row/column D-pad routing.
// - Library: the tab bar (歌曲 | 专辑 | 歌单 | 艺人) sits directly above the
//   content; the sort/filter row (标题 A-Z | 发行时间, 全部 | 我创建的 | 收藏的)
//   has its own row above it. UP from the content lands on the tabs, not on
//   the sort controls; DOWN walks back the same way.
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
import 'package:yesplaymusic/music/source.dart';
import 'package:yesplaymusic/pages/common.dart' show LineTabs;
import 'package:yesplaymusic/pages/home_sections.dart'
    show CardGrid, CategoryCards, CategoryChip, ModesSection, Shelf;
import 'package:yesplaymusic/pages/library.dart';
import 'package:yesplaymusic/shell.dart';
import 'package:yesplaymusic/state.dart';
import 'package:yesplaymusic/tv.dart';
import 'package:yesplaymusic/ui.dart' show Tap, TextTabs;

import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

Track _track(String id) => Track.of(
  m.Track(id: id, name: 'Song $id', source: 'local', duration: 180000),
);

class _LibraryApp extends AppState {
  @override
  final SourceLibrary library = SourceLibrary();
}

class _DemoSource extends Source {
  _DemoSource({this.dailyFirst = false});

  /// NetEase order: 每日推荐 | 私人FM are the heroes and 心动模式 is a small row.
  final bool dailyFirst;

  @override
  final info = const m.SourceInfo(id: 'demo', name: 'Demo');

  @override
  Set<String> get ops => {Op.home, Op.browse, Op.playlist, Op.album};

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
          for (var i = 0; i < 10; i++)
            m.Playlist(id: 'pl$i', name: '推荐歌单 $i'),
        ],
      ),
      m.Section(
        title: '新碟上架',
        style: 'grid',
        albums: [for (var i = 0; i < 6; i++) m.Album(id: 'al$i', name: '专辑 $i')],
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
          for (var i = 0; i < 12; i++)
            m.Playlist(id: 'dpl$i', name: '发现歌单 $i'),
        ],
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

  Future<void> boot(WidgetTester t, AppState app) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const SizedBox());
    tvLayout = true;
    debugSetReduceMotionPref(kReduceMotionAuto);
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

  testWidgets('TV library: tab row sits right above content, sort row above it', (
    t,
  ) async {
    final app = libraryApp();
    addTearDown(app.dispose);
    app.replace('/library/albums');
    await boot(t, app);

    // Header order and geometry: sort/filter row on top, tab row directly above content.
    final tabs = t.getRect(find.byType(LineTabs));
    final sort = t.getRect(find.byType(TextTabs));
    expect(sort.top, lessThan(tabs.top));
    expect(tabs.bottom, lessThanOrEqualTo(172));
    final page = t.getRect(find.byType(LibraryPage));
    expect(tabs.bottom, lessThan(page.bottom));
    // Launch focus sits on the rail; RIGHT enters the content.
    await _enterContent(t);
    expect(_focusIn<PageHost>(), isTrue);
    expect(_focusIn<Rail>(), isFalse);
    expect(_focusIn<LineTabs>(), isFalse);
    expect(_focusIn<TextTabs>(), isFalse);

    // UP from the content lands on the tab row (歌曲 | 专辑 | 歌单 | 艺人),
    // NOT on the sort row (标题 A-Z | 发行时间).
    await _press(t, LogicalKeyboardKey.arrowUp);
    expect(_focusIn<LineTabs>(), isTrue, reason: 'focus: ${_focusedKey()}');
    expect(_focusIn<TextTabs>(), isFalse);

    // UP again reaches the sort row.
    await _press(t, LogicalKeyboardKey.arrowUp);
    expect(_focusIn<TextTabs>(), isTrue);
    expect(_focusIn<LineTabs>(), isFalse);

    // UP at the top row stays there.
    final top = FocusManager.instance.primaryFocus;
    await _press(t, LogicalKeyboardKey.arrowUp);
    expect(identical(FocusManager.instance.primaryFocus, top), isTrue);

    // DOWN walks back: sort -> tabs -> content.
    await _press(t, LogicalKeyboardKey.arrowDown);
    expect(_focusIn<LineTabs>(), isTrue);
    await _press(t, LogicalKeyboardKey.arrowDown);
    expect(_focusIn<PageHost>(), isTrue);
    expect(_focusIn<LineTabs>(), isFalse);
    expect(_focusIn<TextTabs>(), isFalse);
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
  });

  testWidgets('TV library: tabs move horizontally, wrap ends go to rail / stay', (
    t,
  ) async {
    final app = libraryApp();
    addTearDown(app.dispose);
    app.replace('/library/albums');
    await boot(t, app);
    await _enterContent(t);
    await _press(t, LogicalKeyboardKey.arrowUp); // content -> tabs
    expect(_focusIn<LineTabs>(), isTrue);

    // Walk right to the last tab (艺人); one more RIGHT stays put.
    await _pressUntil(t, LogicalKeyboardKey.arrowRight, () {
      final r = _focusedRect();
      final t2 = t.getRect(find.byType(LineTabs));
      return r != null && r.right >= t2.right - 24;
    });
    final last = FocusManager.instance.primaryFocus;
    await _press(t, LogicalKeyboardKey.arrowRight);
    expect(identical(FocusManager.instance.primaryFocus, last), isTrue);
    expect(_focusIn<LineTabs>(), isTrue);
    // Still on the tab row, not jumped into another row.
    expect(_focusIn<Shelf>(), isFalse);

    // Walk left past the first tab: the focus goes to the rail.
    await _pressUntil(
      t,
      LogicalKeyboardKey.arrowLeft,
      () => _focusIn<Rail>(),
      max: 10,
    );
    expect(_focusIn<Rail>(), isTrue, reason: 'focus: ${_focusedKey()}');
    // RIGHT comes back into the page (remembered tab).
    await _press(t, LogicalKeyboardKey.arrowRight);
    expect(_focusIn<LineTabs>(), isTrue);
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
  });

  testWidgets('TV library: every tab routes UP to the tab row, not the sort row', (
    t,
  ) async {
    final app = libraryApp();
    addTearDown(app.dispose);
    await boot(t, app);

    for (final tab in ['songs', 'albums', 'playlists', 'artists']) {
      app.replace('/library/$tab');
      await _frames(t);
      await _enterContent(t);
      expect(_inContent(), isTrue, reason: '$tab content focus: ${_focusedKey()}');
      // UP -> primary tab row.
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(_focusIn<LineTabs>(), isTrue, reason: '$tab UP -> tabs');
      expect(_focusIn<TextTabs>(), isFalse, reason: '$tab UP not sort');
      // UP -> sort/filter row (songs & albums & playlists have one; artists
      // has none, so it stays on the tabs).
      await _press(t, LogicalKeyboardKey.arrowUp);
      if (tab == 'artists') {
        expect(_focusIn<LineTabs>(), isTrue);
        // No row above the tabs: DOWN goes to the content.
        await _press(t, LogicalKeyboardKey.arrowDown);
        expect(_inContent(), isTrue, reason: 'artists DOWN -> content');
      } else {
        expect(_focusIn<TextTabs>(), isTrue, reason: '$tab UP -> sort/filter');
        // DOWN back to the tabs, DOWN again into the content.
        await _press(t, LogicalKeyboardKey.arrowDown);
        expect(_focusIn<LineTabs>(), isTrue, reason: '$tab DOWN -> tabs');
        await _press(t, LogicalKeyboardKey.arrowDown);
        expect(_inContent(), isTrue, reason: '$tab DOWN -> content');
      }
    }
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
  });

  testWidgets('TV library: content rows stop at the right end and leave left to rail', (
    t,
  ) async {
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
  });

  testWidgets('TV home: mode cards move right along the row and stop at the end', (
    t,
  ) async {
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
    await _press(t, LogicalKeyboardKey.arrowLeft);
    expect(_focusIn<Rail>(), isTrue, reason: 'focus: ${_focusedKey()}');
    // RIGHT from the rail returns to the page.
    await _press(t, LogicalKeyboardKey.arrowRight);
    expect(_focusIn<ModesSection>(), isTrue);
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
  });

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
    expect(find.text('继续播放'), findsWidgets);
    expect(find.text('继续回到当前播放'), findsOneWidget);

    // The demo modes are 私人FM | 心动模式 (heroes) and 每日推荐 (small row).
    // The hero row holds two large cards, so the Heartbeat hero stays on the
    // left, the new card sits right next to it, and 私人FM drops to the rows.
    final modes = t.getRect(find.byType(ModesSection));
    final heart = t.getRect(find.text('心动模式'));
    final fm = t.getRect(find.text('私人FM'));
    final card = t.getRect(cont);
    expect(card.height, greaterThan(150));
    expect(heart.left, lessThan(modes.center.dx));
    expect(card.left, greaterThan(heart.left));
    expect(card.left, greaterThan(modes.center.dx));
    expect(card.right, lessThanOrEqualTo(modes.right + 0.01));
    expect(card.top, lessThan(heart.top));
    expect(card.bottom, greaterThan(heart.bottom));
    // 私人FM moved to the small row below the heroes; the recommendation shelf
    // still comes below the modes block.
    expect(fm.top, greaterThan(card.bottom));
    expect(t.getRect(find.text('推荐歌单')).top, greaterThan(fm.bottom));

    // RIGHT reaches the card from the Heartbeat hero and stops at the row end.
    await _pressUntil(
      t,
      LogicalKeyboardKey.arrowRight,
      () => _focusedKey() == 'home-continue',
      max: 4,
    );
    expect(_focusedKey(), 'home-continue', reason: 'focus: ${_focusedKey()}');
    final end = FocusManager.instance.primaryFocus;
    await _press(t, LogicalKeyboardKey.arrowRight);
    expect(identical(FocusManager.instance.primaryFocus, end), isTrue);

    // OK returns to Now Playing.
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await _frames(t);
    expect(app.npOpen, isTrue);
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
      // Below the heroes, in the same row as 心动模式, to its right (middle column).
      expect(card.top, greaterThan(hero.bottom));
      expect(card.center.dy, closeTo(heart.center.dy, 12));
      expect(card.left, greaterThan(heart.right));
      expect(card.left, lessThan(modes.center.dx));
      expect(card.right, greaterThan(modes.center.dx));

      // DOWN from the heroes lands on the small row; RIGHT reaches the card.
      await _enterContent(t);
      expect(_focusIn<ModesSection>(), isTrue);
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusIn<ModesSection>(), isTrue);
      await _pressUntil(
        t,
        LogicalKeyboardKey.arrowRight,
        () => _focusedKey() == 'home-continue',
        max: 3,
      );
      expect(_focusedKey(), 'home-continue', reason: 'focus: ${_focusedKey()}');

      // OK returns to Now Playing.
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await _frames(t);
      expect(app.npOpen, isTrue);
      await t.pump(const Duration(seconds: 3));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('TV discover: category rows keep their edges and the grid moves row by row', (
    t,
  ) async {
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
    expect(_focusIn<CategoryCards>(), isTrue, reason: 'focus: ${_focusedKey()}');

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
    expect(_focusIn<CategoryChip>(), isTrue, reason: 'focus: ${_focusedKey()}');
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
  });
}
