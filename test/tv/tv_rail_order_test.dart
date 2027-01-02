// TV rail and Library header order (r8):
// - The TV rail reads, top to bottom: Home · Library · Discover · Search ·
//   Settings (keys nav-home, nav-library, nav-compass, nav-search, nav-gear).
// - The Library header tabs read, left to right: 歌单 · 专辑 · 艺人 · 歌曲.
// - Entering the Library (rail tab / goTab(2)) lands on the configured
//   default tab: 歌单 (playlists) unless prefs say otherwise; the default is
//   configurable via AppState.setLibraryDefaultTab.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/motion.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/music/source.dart';
import 'package:yesplaymusic/pages/common.dart' show LineTabs;
import 'package:yesplaymusic/pages/library.dart';
import 'package:yesplaymusic/state.dart';
import 'package:yesplaymusic/theme.dart';
import 'package:yesplaymusic/tv.dart';

import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

File _prefsFile() => File(p.join(AppState.supportDir(), 'prefs.json'));

void _clearPrefs() {
  final f = _prefsFile();
  if (f.existsSync()) f.deleteSync();
}

/// Demo source: has Home and Discover (browse), plus a full library (tracks,
/// albums, playlists, artists) so the Library tabs and bodies are populated.
class _DemoSource extends Source {
  @override
  final info = const m.SourceInfo(id: 'demo', name: 'Demo');

  @override
  Set<String> get ops => {
    Op.home,
    Op.browse,
    Op.library,
    Op.playlist,
    Op.album,
    Op.search,
  };

  @override
  Future<m.Browse> home() async => m.Browse(
    sections: [
      m.Section(
        style: 'modes',
        modes: const [
          m.Mode(title: '私人FM', playlist: 'fm-pl'),
          m.Mode(title: '心动模式', playlist: 'hb-pl'),
        ],
      ),
    ],
  );

  @override
  Future<m.Browse> browse(String page) async => m.Browse(
    tabs: const [m.Choice(title: '歌单广场', page: '', selected: true)],
    sections: [
      m.Section(
        title: '',
        style: 'grid',
        playlists: [
          for (var i = 0; i < 6; i++) m.Playlist(id: 'dpl$i', name: '发现歌单 $i'),
        ],
      ),
    ],
  );

  @override
  Future<m.SearchResult> library(m.SearchKind kind, {int offset = 0}) async {
    if (offset > 0) return const m.SearchResult();
    return m.SearchResult(
      tracks: [
        for (var i = 0; i < 12; i++)
          m.Track(
            id: 't$i',
            name: 'Song $i',
            artists: [m.Artist(id: 'ar${i % 6}', name: 'Artist ${i % 6}')],
            album: m.Album(id: 'al${i % 10}', name: 'Album ${i % 10}'),
            source: 'demo',
            duration: 180000,
          ),
      ],
      albums: [
        for (var i = 0; i < 10; i++)
          m.Album(id: 'al$i', name: 'Album $i', artists: const []),
      ],
      artists: [
        for (var i = 0; i < 6; i++) m.Artist(id: 'ar$i', name: 'Artist $i'),
      ],
    );
  }

  @override
  Future<List<m.Playlist>> playlists() async => [
    for (var i = 0; i < 8; i++) m.Playlist(id: 'pl$i', name: 'Playlist $i'),
  ];
}

Future<void> _frames(WidgetTester t, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _waitFor(WidgetTester t, Finder f, {int max = 60}) async {
  for (var i = 0; i < max && f.evaluate().isEmpty; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUpAll(prepareEnv);

  tearDown(() {
    tvLayout = false;
    _clearPrefs();
  });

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

  testWidgets(
    'TV rail: top-to-bottom order is Home · Library · Discover · Search · Settings',
    (t) async {
      _clearPrefs();
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      app.sources.add(_DemoSource());
      app.pluginsLoaded = true;
      app.setSource('demo');
      await boot(t, app);
      expect(app.path, '/home');

      const keys = [
        'nav-home',
        'nav-library',
        'nav-compass',
        'nav-search',
        'nav-gear',
      ];
      final rects = <String, Rect>{};
      for (final k in keys) {
        final f = find.byKey(ValueKey(k));
        expect(f, findsOneWidget, reason: '$k in the TV rail');
        rects[k] = t.getRect(f);
      }
      for (var i = 1; i < keys.length; i++) {
        expect(
          rects[keys[i]]!.top,
          greaterThan(rects[keys[i - 1]]!.top),
          reason:
              '${keys[i]} sits below ${keys[i - 1]} '
              '(tops: ${keys.map((k) => '$k=${rects[k]!.top}').join(', ')})',
        );
      }
      // The rail is a single column: all buttons share the same left edge.
      for (final k in keys) {
        expect(
          rects[k]!.left,
          closeTo(rects['nav-home']!.left, 0.01),
          reason: '$k shares the rail column',
        );
      }
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('TV library header: tabs left-to-right are 歌单 · 专辑 · 艺人 · 歌曲', (
    t,
  ) async {
    _clearPrefs();
    final app = AppState()..clearQueue();
    addTearDown(app.dispose);
    app.sources.add(_DemoSource());
    app.pluginsLoaded = true;
    app.setSource('demo');
    app.replace('/library/playlists');
    await boot(t, app);
    expect(app.path, '/library/playlists');

    // Wait for the populated library to arrive, so every tab shows a count.
    await _waitFor(
      t,
      find.byWidgetPredicate(
        (w) => w is LineTabs && w.selected == 0 && w.items.length == 4,
      ),
    );
    // The source reports done loading.
    for (var i = 0; i < 40 && app.library!.loading.isNotEmpty; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    final bar = t.widget<LineTabs>(find.byType(LineTabs));
    expect(bar.items.map((it) => it.$1).toList(), ['歌单', '专辑', '艺人', '歌曲']);
    expect(bar.selected, 0);
    expect(t.widget<LibraryPage>(find.byType(LibraryPage)).tab, 'playlists');
    expect(find.byType(LibraryPage), findsOneWidget);

    // Each label is rendered and their left edges strictly increase.
    final lefts = <double>[];
    for (final label in ['歌单', '专辑', '艺人', '歌曲']) {
      final f = find.descendant(
        of: find.byType(LineTabs),
        matching: find.byWidgetPredicate(
          (w) => w is CjkText && w.data == label,
        ),
      );
      expect(f, findsOneWidget, reason: 'tab label $label');
      lefts.add(t.getRect(f).left);
    }
    for (var i = 1; i < lefts.length; i++) {
      expect(
        lefts[i],
        greaterThan(lefts[i - 1]),
        reason:
            '${bar.items[i].$1} sits right of ${bar.items[i - 1].$1} (lefts: $lefts)',
      );
    }
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'TV library: default landing is the 歌单 tab when prefs are empty',
    (t) async {
      _clearPrefs();
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      app.sources.add(_DemoSource());
      app.pluginsLoaded = true;
      app.setSource('demo');
      await boot(t, app);
      expect(app.path, '/home');
      expect(app.libraryDefaultTab, LibraryDefaultTab.playlists);

      app.goTab(2);
      await _frames(t);
      expect(app.path, '/library/playlists');
      expect(t.widget<LibraryPage>(find.byType(LibraryPage)).tab, 'playlists');
      expect(t.widget<LineTabs>(find.byType(LineTabs)).selected, 0);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'TV library: setLibraryDefaultTab(artists) lands on 艺人 (selected 2)',
    (t) async {
      _clearPrefs();
      final app = AppState()..clearQueue();
      addTearDown(app.dispose);
      app.sources.add(_DemoSource());
      app.pluginsLoaded = true;
      app.setSource('demo');
      await boot(t, app);
      expect(app.path, '/home');

      app.setLibraryDefaultTab(LibraryDefaultTab.artists);
      expect(app.defaultLibraryPath, '/library/artists');
      app.goTab(2);
      await _frames(t);
      expect(app.path, '/library/artists');
      expect(t.widget<LibraryPage>(find.byType(LibraryPage)).tab, 'artists');
      expect(t.widget<LineTabs>(find.byType(LineTabs)).selected, 2);
      expect(t.takeException(), isNull);
    },
  );
}
