// TV shell: Now Playing is the root layer (auto-opened when the restored
// queue or playback starts from the page) and the only D-pad-reachable layer
// while open; the browse layer has no bottom mini player — the cover at the
// top of the rail opens Now Playing instead; the rail and the page route the
// D-pad between each other; reduced motion makes the layer and page switches
// instant.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/motion.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/shell.dart';
import 'package:yesplaymusic/state.dart';
import 'package:yesplaymusic/tv.dart';
import 'package:yesplaymusic/tv/tv_shell_focus.dart';
import 'package:yesplaymusic/ui.dart' show Tap, TvFocusSelectBar;
import 'package:yesplaymusic/ui/edge_bounce.dart';

import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

Track _track(String id) => Track.of(
  m.Track(id: id, name: 'Song $id', source: 'local', duration: 180000),
);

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

Future<void> _frames(WidgetTester t, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _press(WidgetTester t, LogicalKeyboardKey key) async {
  await t.sendKeyEvent(key);
  await _frames(t, 3);
}

void main() {
  late AppState app;

  setUpAll(prepareEnv);

  setUp(() {
    app = AppState();
    app.clearQueue();
    debugSetReduceMotionPref(kReduceMotionAuto);
  });

  tearDown(() {
    tvLayout = false;
    app.dispose();
  });

  Future<void> boot(WidgetTester t, {List<Track> queue = const []}) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    if (queue.isNotEmpty) {
      app.queue = [...queue];
      app.index = 0;
    }
    tvLayout = true;
    await t.pumpWidget(appFor(app));
    await _frames(t);
  }

  testWidgets('TV: restored queue opens Now Playing at launch', (t) async {
    await boot(t, queue: [_track('a')]);
    expect(app.npOpen, isTrue);
    // Reduced motion: no slide animation, the page is up at once.
    expect(find.byType(NowPlayingHost), findsOneWidget);
    expect(_focusIn<NowPlayingHost>(), isTrue, reason: 'focus: $_focusedKey');
    // The browse layer behind it is excluded from focus: no D-pad direction
    // leaks back into the rail, the feed or the (now absent) player bar.
    expect(find.byType(MiniPlayer), findsNothing);
    for (final key in [
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowDown,
    ]) {
      await _press(t, key);
      expect(_focusIn<NowPlayingHost>(), isTrue, reason: 'after $key');
      expect(_focusIn<Rail>() || _focusIn<PageHost>(), isFalse);
    }
    expect(t.takeException(), isNull);
    // Let the startup toast/retry timers settle.
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('TV: no queue launches into the browse layer, rail focused', (
    t,
  ) async {
    await boot(t);
    expect(app.npOpen, isFalse);
    expect(_focusIn<Rail>(), isTrue, reason: 'focused: ${_focusedKey()}');
    // The TV browse layer has no bottom mini player.
    expect(find.byType(MiniPlayer), findsNothing);
    // Without a queue there is no Now Playing cover either.
    expect(find.byKey(const ValueKey('rail-now')), findsNothing);
    // D-pad right leaves the rail for the page.
    await _press(t, LogicalKeyboardKey.arrowRight);
    expect(_focusIn<Rail>(), isFalse);
    expect(_focusIn<PageHost>(), isTrue, reason: 'focused: ${_focusedKey()}');
    // D-pad left comes back to the rail from the page.
    for (var i = 0; i < 12 && !_focusIn<Rail>(); i++) {
      await _press(t, LogicalKeyboardKey.arrowLeft);
    }
    expect(_focusIn<Rail>(), isTrue, reason: 'focused: ${_focusedKey()}');
    expect(t.takeException(), isNull);
  });

  testWidgets('TV: rail now-playing cover opens Now Playing', (t) async {
    await boot(t);
    // A queue appears (restored after a pause, or added by MCP): the cover
    // replaces the hidden mini player at the top of the rail.
    app.queue = [_track('a')];
    app.notifyListeners();
    await _frames(t);
    expect(find.byType(MiniPlayer), findsNothing);
    expect(find.byKey(const ValueKey('rail-now')), findsOneWidget);
    expect(find.byType(RailNowCover), findsOneWidget);

    // From the Home button, UP reaches the cover above it.
    expect(_focusIn<Rail>(), isTrue, reason: 'focused: ${_focusedKey()}');
    for (var i = 0; i < 6 && _focusedKey() != 'rail-now'; i++) {
      await _press(t, LogicalKeyboardKey.arrowUp);
    }
    expect(_focusedKey(), 'rail-now');

    // UP at the top of the rail does NOT wrap to the bottom (the avatar): the
    // cover bounces off the wall (displaced DOWN, +y, then springs back to
    // rest) and keeps the focus.
    final coverBounce = t.state<TvEdgeBounceState>(
      find.ancestor(
        of: find.byKey(const ValueKey('rail-now')),
        matching: find.byType(TvEdgeBounce),
      ),
    );
    final bounces = coverBounce.bounceCount;
    final coverTop = t.getRect(find.byKey(const ValueKey('rail-now'))).top;
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pump(); // the ticker starts on this frame
    await t.pump(const Duration(milliseconds: 60));
    expect(_focusedKey(), 'rail-now');
    expect(_focusIn<Rail>(), isTrue);
    expect(coverBounce.bounceCount, bounces + 1);
    expect(coverBounce.isBouncing, isTrue);
    expect(coverBounce.displacement.dy, greaterThan(1));
    final tr = t.widget<Transform>(
      find.descendant(
        of: find.ancestor(
          of: find.byKey(const ValueKey('rail-now')),
          matching: find.byType(TvEdgeBounce),
        ),
        matching: find.byKey(TvEdgeBounce.transformKey),
      ),
    );
    expect(tr.transform.getTranslation().y, greaterThan(1));
    expect(
      t.getRect(find.byKey(const ValueKey('rail-now'))).top,
      greaterThan(coverTop + 1),
    );
    await t.pump(const Duration(milliseconds: 250));
    expect(coverBounce.isBouncing, isFalse);
    expect(coverBounce.displacement, Offset.zero);
    expect(
      t.getRect(find.byKey(const ValueKey('rail-now'))).top,
      closeTo(coverTop, 0.01),
    );
    expect(_focusedKey(), 'rail-now');

    // DOWN returns to the tab bar on Home, UP goes back to the cover.
    await _press(t, LogicalKeyboardKey.arrowDown);
    expect(_focusIn<Rail>(), isTrue, reason: 'focused: ${_focusedKey()}');
    expect(_focusedKey(), isNull);
    await _press(t, LogicalKeyboardKey.arrowUp);
    expect(_focusedKey(), 'rail-now');

    // OK opens Now Playing and the overlay takes the focus.
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await _frames(t);
    expect(app.npOpen, isTrue);
    expect(find.byType(NowPlayingHost), findsOneWidget);
    expect(_focusIn<NowPlayingHost>(), isTrue, reason: 'focused: ${_focusedKey()}');
    // UP in Now Playing stays in Now Playing, never back to the rail/feed.
    await _press(t, LogicalKeyboardKey.arrowUp);
    expect(_focusIn<NowPlayingHost>(), isTrue, reason: 'focused: ${_focusedKey()}');
    expect(_focusIn<Rail>() || _focusIn<PageHost>(), isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('TV: page down at the bottom edge stays in the page', (
    t,
  ) async {
    await boot(t);
    await _press(t, LogicalKeyboardKey.arrowRight);
    expect(_focusIn<PageHost>(), isTrue, reason: 'focused: ${_focusedKey()}');
    for (var i = 0; i < 8; i++) {
      await _press(t, LogicalKeyboardKey.arrowDown);
      expect(_focusIn<PageHost>(), isTrue, reason: 'after down $i');
      expect(_focusIn<NowPlayingHost>() || _focusIn<Rail>(), isFalse);
      expect(app.npOpen, isFalse);
    }
    // Up at the top of the page also stays in the page.
    for (var i = 0; i < 4; i++) {
      await _press(t, LogicalKeyboardKey.arrowUp);
      expect(_focusIn<PageHost>(), isTrue, reason: 'after up $i');
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('TV: picking a single song opens Now Playing, a bulk play does not', (
    t,
  ) async {
    await boot(t);
    expect(app.npOpen, isFalse);
    // Focus is in the page (right from the rail).
    await _press(t, LogicalKeyboardKey.arrowRight);
    expect(_focusIn<PageHost>(), isTrue);

    // Starting a whole list (Play / Shuffle on a playlist, album or mode card)
    // stays on the browse page on TV.
    app.playList([_track('b')]);
    await _frames(t);
    expect(app.npOpen, isFalse);
    expect(_focusIn<PageHost>(), isTrue);

    // Picking one song (a song row tap) opens Now Playing.
    app.playTrack(_track('c'));
    await _frames(t);
    expect(app.npOpen, isTrue);
    expect(_focusIn<NowPlayingHost>(), isTrue, reason: 'focused: ${_focusedKey()}');
    expect(t.takeException(), isNull);
    // Let the playback retry timer of the unresolved test stream settle.
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('TV: rail cover has no ticker under reduced motion', (
    t,
  ) async {
    await boot(t, queue: [_track('a')]);
    // Launch opens Now Playing; close it to see the browse layer.
    app.closeNowPlaying();
    await _frames(t);
    expect(find.byType(RailNowCover), findsOneWidget);
    // A playing track with reduced motion must not animate the equalizer:
    // pumping plain frames schedules no transient callbacks from the cover.
    expect(
      t.binding.transientCallbackCount,
      0,
      reason: 'no continuous ticker on TV reduce motion',
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('TV: desktop keeps the mini player, volume slider, no cover', (
    t,
  ) async {
    app.queue = [_track('a')];
    app.index = 0;
    tvLayout = false;
    debugSetReduceMotionPref(kReduceMotionOff);
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(appFor(app));
    await _frames(t);
    expect(find.byType(MiniPlayer), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(MiniPlayer),
        matching: find.byType(VolumeSeg),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('rail-now')), findsNothing);
    expect(app.npOpen, isFalse);
    // Desktop/phone keep the per-button rail: no focus-select rail bar, the
    // nav buttons stay individual stops.
    expect(
      find.descendant(
        of: find.byType(Rail),
        matching: find.byType(TvFocusSelectBar),
      ),
      findsNothing,
    );
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('TV vertical routing: a band with a single control is always reachable with UP/DOWN', (
    t,
  ) async {
    final rail = FocusScopeNode(debugLabel: 'rail');
    final content = FocusScopeNode(debugLabel: 'content');
    final all = FocusNode(debugLabel: 'all');
    final play = FocusNode(debugLabel: 'play');
    final row0 = FocusNode(debugLabel: 'row0');
    final row1 = FocusNode(debugLabel: 'row1');
    addTearDown(() {
      rail.dispose();
      content.dispose();
      all.dispose();
      play.dispose();
      row0.dispose();
      row1.dispose();
    });
    final shell = TvShellFocusAction(
      TvShellRegions(rail: rail, content: content),
    );
    Widget box(Key key, FocusNode node) => Focus(
      focusNode: node,
      child: ColoredBox(key: key, color: const Color(0xFF000000)),
    );
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 800,
            height: 600,
            child: FocusScope(
              node: content,
              child: Stack(
                children: [
                  // Far band above: Play sits in the same column as row0.
                  Positioned(left: 20, top: 20, width: 80, height: 40, child: box(const Key('play'), play)),
                  // Nearest band above: 全部 at the far right, no horizontal
                  // overlap with row0.
                  Positioned(left: 500, top: 160, width: 80, height: 30, child: box(const Key('all'), all)),
                  // The focused row: narrow, at the left; the next row below.
                  Positioned(left: 20, top: 240, width: 160, height: 40, child: box(const Key('row0'), row0)),
                  Positioned(left: 20, top: 300, width: 160, height: 40, child: box(const Key('row1'), row1)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await _frames(t);

    Future<void> move(FocusNode from, TraversalDirection dir, FocusNode to) async {
      from.requestFocus();
      await _frames(t, 2);
      expect(FocusManager.instance.primaryFocus, from);
      shell.invoke(DirectionalFocusIntent(dir));
      await _frames(t, 2);
      expect(FocusManager.instance.primaryFocus, to);
    }

    // UP from row0: the nearest band above holds only 全部. The column of
    // row0 lines up with Play (higher up), but the single-control band wins.
    await move(row0, TraversalDirection.up, all);
    // DOWN from 全部 goes back down to row0 (nearest band below); DOWN from
    // row0 goes to row1.
    await move(all, TraversalDirection.down, row0);
    await move(row0, TraversalDirection.down, row1);
    // UP from row1: the nearest band above is row0 (one control).
    await move(row1, TraversalDirection.up, row0);
    // DOWN from Play: the nearest band below is 全部 (one control).
    await move(play, TraversalDirection.down, all);
    // UP from 全部: the nearest band above is Play's band.
    await move(all, TraversalDirection.up, play);
    expect(t.takeException(), isNull);
  });

  testWidgets('PageTransitionSwitcher with zero duration swaps instantly', (
    t,
  ) async {
    Widget page(String k) => KeyedSubtree(
      key: ValueKey(k),
      child: Text(k, textDirection: TextDirection.ltr),
    );
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: PageTransitionSwitcher(
          back: false,
          duration: Duration.zero,
          child: page('a'),
        ),
      ),
    );
    expect(find.text('a'), findsOneWidget);
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: PageTransitionSwitcher(
          back: false,
          duration: Duration.zero,
          child: page('b'),
        ),
      ),
    );
    expect(find.text('b'), findsOneWidget);
    expect(find.text('a'), findsNothing);
    expect(t.takeException(), isNull);
  });
}
