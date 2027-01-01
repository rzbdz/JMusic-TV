// TV shell: Now Playing is the root layer (auto-opened when the restored
// queue or playback starts from the page); the browse layer keeps the rail
// and the mini player reachable with the D-pad; reduced motion makes the
// layer and page switches instant.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/motion.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/shell.dart';
import 'package:yesplaymusic/state.dart';
import 'package:yesplaymusic/tv.dart';
import 'package:yesplaymusic/ui.dart' show Tap;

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
    // The browse layer behind it cannot take the D-pad.
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await _frames(t, 3);
    expect(_focusIn<MiniPlayer>() || _focusIn<Rail>(), isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('TV: no queue launches into the browse layer, rail focused', (
    t,
  ) async {
    await boot(t);
    expect(app.npOpen, isFalse);
    expect(_focusIn<Rail>(), isTrue, reason: 'focused: ${_focusedKey()}');
    expect(find.byType(MiniPlayer), findsOneWidget);
    // D-pad right leaves the rail for the page.
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await _frames(t, 3);
    expect(_focusIn<Rail>(), isFalse);
    expect(_focusIn<PageHost>(), isTrue, reason: 'focused: ${_focusedKey()}');
    // D-pad left comes back to the rail from the page.
    for (var i = 0; i < 12 && !_focusIn<Rail>(); i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await _frames(t, 3);
    }
    expect(_focusIn<Rail>(), isTrue, reason: 'focused: ${_focusedKey()}');
    expect(t.takeException(), isNull);
  });

  testWidgets('TV: mini player is reachable and has no volume slider', (
    t,
  ) async {
    await boot(t);
    // A queue appears (e.g. restored after a pause, or added by MCP).
    app.queue = [_track('a')];
    app.notifyListeners();
    await _frames(t);
    expect(find.byType(MiniPlayer), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(MiniPlayer),
        matching: find.byType(VolumeSeg),
      ),
      findsNothing,
    );
    // Down from the rail walks to the mini player bar.
    for (var i = 0; i < 12 && !_focusIn<MiniPlayer>(); i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await _frames(t, 3);
    }
    expect(_focusIn<MiniPlayer>(), isTrue, reason: 'focused: ${_focusedKey()}');
    // Walk to the Now Playing segment (the left-most control) and open it.
    for (var i = 0; i < 12 && _focusedKey() != 'mini-now-seg'; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await _frames(t, 3);
    }
    expect(_focusedKey(), 'mini-now-seg');
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await _frames(t);
    expect(app.npOpen, isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets('TV: selecting a song on a page opens Now Playing', (t) async {
    await boot(t);
    expect(app.npOpen, isFalse);
    // Focus is in the page (right from the rail).
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await _frames(t, 3);
    expect(_focusIn<PageHost>(), isTrue);

    // Playing a list from the page (what a track / album / playlist tap does).
    app.playList([_track('b')]);
    await _frames(t);
    expect(app.npOpen, isTrue);
    expect(_focusIn<NowPlayingHost>(), isTrue, reason: 'focused: ${_focusedKey()}');
    expect(t.takeException(), isNull);
    // Let the playback retry timer of the unresolved test stream settle.
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('TV: desktop keeps the volume slider and slide transition', (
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
    expect(
      find.descendant(
        of: find.byType(MiniPlayer),
        matching: find.byType(VolumeSeg),
      ),
      findsOneWidget,
    );
    expect(app.npOpen, isFalse);
    await t.pump(const Duration(seconds: 1));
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
