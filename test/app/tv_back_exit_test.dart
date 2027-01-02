import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/music/source.dart';
import 'package:yesplaymusic/state.dart';
import 'package:yesplaymusic/tv.dart';
import 'package:yesplaymusic/tv_back.dart';
import 'package:yesplaymusic/tv_input.dart';

class _FakeTimer implements Timer {
  _FakeTimer(this.duration, this.callback);
  final Duration duration;
  final void Function() callback;
  bool _active = true;

  @override
  void cancel() => _active = false;
  @override
  bool get isActive => _active;
  @override
  int get tick => 0;

  void fire() {
    if (!_active) return;
    _active = false;
    callback();
  }
}

class _FakeClock {
  final timers = <_FakeTimer>[];
  Timer create(Duration duration, void Function() callback) {
    final t = _FakeTimer(duration, callback);
    timers.add(t);
    return t;
  }

  List<_FakeTimer> get active => timers.where((t) => t.isActive).toList();
}

class _Remote extends Source {
  _Remote(String id, this.ops) : info = m.SourceInfo(id: id, name: id);
  @override
  final m.SourceInfo info;
  @override
  final Set<String> ops;
}

/// The real TvBackController wired to an AppState (no widgets): the same
/// logic main.dart's handleBack runs after the overlay closers.
TvBackController _controller(
  AppState app,
  _FakeClock clock, {
  bool Function()? hideNpControls,
  bool Function()? closeOverlays,
  String Function()? lang,
}) => TvBackController(
  closeOverlays: closeOverlays ?? () => false,
  isNpOpen: () => app.npOpen,
  openNowPlaying: app.openNowPlaying,
  closeNowPlaying: app.closeNowPlaying,
  hideNpControls: hideNpControls ?? () => false,
  canBack: () => app.canBack,
  back: app.back,
  isTvHomeRoot: () => tvLayout && app.path == '/home' && app.hasQueue,
  lang: lang ?? () => 'zh',
  timerFactory: clock.create,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppState app;
  late _FakeClock clock;
  final Track track = Track.of(
    const m.Track(id: 't1', name: 'One', source: 'demo', duration: 200000),
  );

  setUp(() {
    tvLayout = true;
    clock = _FakeClock();
    app = AppState();
    app.clearQueue();
    app.autoNpHistoryTimer = true;
    app.tvHistoryTimerFactory = clock.create;
    app.sources.add(_Remote('demo', {Op.home, Op.browse}));
    app.pluginsLoaded = true;
    app.setSource('demo');
    app.replace('/home');
    Future<void>.microtask(() => tvLayout = true);
  });

  tearDown(() {
    tvLayout = false;
    app.dispose();
  });

  group('TV exit toast text', () {
    test('zh / ja / other', () {
      expect(tvExitToastText('zh'), '再按返回退出');
      expect(tvExitToastText('ja'), 'もう一度戻るで終了');
      expect(tvExitToastText('en'), 'Press back again to exit');
      expect(tvExitToastText('fr'), 'Press back again to exit');
    });

    test('const window is one second', () {
      expect(tvExitToastDuration, const Duration(seconds: 1));
    });
  });

  group('Back at the home root (toast 1 s window)', () {
    test('opens Now Playing and shows the toast for 1 s; second Back inside exits', () {
      app.queue = [track];
      final shown = <String>[];
      final hidden = <String>[];
      var npControlsHidden = 0;
      final c = TvBackController(
        closeOverlays: () => false,
        isNpOpen: () => app.npOpen,
        openNowPlaying: app.openNowPlaying,
        closeNowPlaying: app.closeNowPlaying,
        hideNpControls: () {
          npControlsHidden++;
          return false;
        },
        canBack: () => app.canBack,
        back: app.back,
        isTvHomeRoot: () => tvLayout && app.path == '/home' && app.hasQueue,
        lang: () => 'zh',
        timerFactory: clock.create,
        showToastFn: shown.add,
        hideToastFn: hidden.add,
      );

      // First Back at the home root: Now Playing opens at once, toast up.
      expect(c.handle(), TvBackAction.exitArmed);
      expect(app.npOpen, isTrue);
      expect(app.path, '/home');
      expect(c.exitArmed, isTrue);
      expect(c.exitTimerActive, isTrue);
      final exitTimers =
          clock.active.where((t) => t.duration == tvExitToastDuration).toList();
      expect(exitTimers, hasLength(1));
      expect(exitTimers.single.duration, const Duration(seconds: 1));
      expect(shown, ['再按返回退出']);
      expect(hidden, isEmpty);
      expect(c.wouldExit(), isTrue);

      // Second Back inside the 1 s: exits (Android backgrounds the task).
      expect(c.handle(), TvBackAction.exitApp);
      expect(c.exitArmed, isFalse);
      expect(c.exitTimerActive, isFalse);
      expect(
        clock.active.where((t) => t.duration == tvExitToastDuration),
        isEmpty,
      );
      expect(hidden, ['再按返回退出']);
      expect(npControlsHidden, 1);
      expect(app.npOpen, isTrue, reason: 'the task goes to background as is');
    });

    test('after 1 s the toast is gone, Now Playing is normal and Back closes it to Home', () {
      app.queue = [track];
      final shown = <String>[];
      final hidden = <String>[];
      final c = TvBackController(
        closeOverlays: () => false,
        isNpOpen: () => app.npOpen,
        openNowPlaying: app.openNowPlaying,
        closeNowPlaying: app.closeNowPlaying,
        hideNpControls: () => false,
        canBack: () => app.canBack,
        back: app.back,
        isTvHomeRoot: () => tvLayout && app.path == '/home' && app.hasQueue,
        lang: () => 'zh',
        timerFactory: clock.create,
        showToastFn: shown.add,
        hideToastFn: hidden.add,
      );
      expect(c.handle(), TvBackAction.exitArmed);
      expect(shown, ['再按返回退出']);

      // The 1 s window timer fires.
      clock.active
          .singleWhere((t) => t.duration == tvExitToastDuration)
          .fire();
      expect(c.exitArmed, isFalse);
      expect(c.exitTimerActive, isFalse);
      expect(hidden, ['再按返回退出']);
      expect(app.npOpen, isTrue, reason: 'stays on Now Playing, normal');

      // Next Back closes Now Playing → back to the home page.
      expect(c.handle(), TvBackAction.closedNowPlaying);
      expect(app.npOpen, isFalse);
      expect(app.path, '/home');
      expect(app.canBack, isFalse);
      // The exit window ended with the toast: the next Back at the home root
      // is a fresh press, so it opens Now Playing with a new 1 s window again.
      expect(c.handle(), TvBackAction.exitArmed);
      expect(app.npOpen, isTrue);
      expect(c.exitArmed, isTrue);
    });

    test('normal entry to Now Playing shows no toast and Back just closes it', () {
      app.queue = [track];
      final shown = <String>[];
      final c = TvBackController(
        closeOverlays: () => false,
        isNpOpen: () => app.npOpen,
        openNowPlaying: app.openNowPlaying,
        closeNowPlaying: app.closeNowPlaying,
        hideNpControls: () => false,
        canBack: () => app.canBack,
        back: app.back,
        isTvHomeRoot: () => tvLayout && app.path == '/home' && app.hasQueue,
        lang: () => 'zh',
        timerFactory: clock.create,
        showToastFn: shown.add,
      );
      app.openNowPlaying(); // as a tap / OK / continue card would
      expect(app.npOpen, isTrue);
      expect(shown, isEmpty);
      expect(c.exitArmed, isFalse);
      expect(c.exitTimerActive, isFalse);
      expect(c.handle(), TvBackAction.closedNowPlaying);
      expect(app.npOpen, isFalse);
      expect(app.path, '/home');
      expect(shown, isEmpty);
    });

    test('normal entry from a deep page: Back closes Now Playing to that page', () {
      app.queue = [track];
      app.go('/artist/@demo/ar1');
      app.openNowPlaying();
      final c = _controller(app, clock);
      expect(c.exitArmed, isFalse);
      expect(c.handle(), TvBackAction.closedNowPlaying);
      expect(app.npOpen, isFalse);
      expect(app.path, '/artist/@demo/ar1');
      expect(app.canBack, isTrue);
    });

    test('Now Playing open: the first Back hides controls / drops a lyric pick', () {
      app.queue = [track];
      var controls = true;
      final c = _controller(app, clock, hideNpControls: () => controls);
      app.openNowPlaying();
      expect(c.handle(), TvBackAction.consumed);
      expect(app.npOpen, isTrue, reason: 'controls hidden, page stays');
      controls = false;
      expect(c.handle(), TvBackAction.closedNowPlaying);
      expect(app.npOpen, isFalse);
    });

    test('overlays consume Back first and never arm the window', () {
      app.queue = [track];
      final shown = <String>[];
      var overlay = true;
      final c = TvBackController(
        closeOverlays: () => overlay,
        isNpOpen: () => app.npOpen,
        openNowPlaying: app.openNowPlaying,
        closeNowPlaying: app.closeNowPlaying,
        hideNpControls: () => false,
        canBack: () => app.canBack,
        back: app.back,
        isTvHomeRoot: () => tvLayout && app.path == '/home' && app.hasQueue,
        lang: () => 'zh',
        timerFactory: clock.create,
        showToastFn: shown.add,
      );
      expect(c.handle(), TvBackAction.consumed);
      expect(shown, isEmpty);
      expect(app.npOpen, isFalse);
      overlay = false;
      expect(c.handle(), TvBackAction.exitArmed);
    });

    test('per-tab stack: Back at the Home root after a rail round trip still arms the window', () {
      app.queue = [track];
      app.go('/artist/@demo/ar1');
      app.goTab(1);
      app.goTab(0);
      expect(app.path, '/artist/@demo/ar1');
      final c = _controller(app, clock);
      // First Back pops Home's stack to its root (no window yet).
      expect(c.handle(), TvBackAction.poppedPage);
      expect(app.path, '/home');
      expect(c.exitArmed, isFalse);
      // Now at the home root: the home rule.
      expect(c.handle(), TvBackAction.exitArmed);
      expect(app.npOpen, isTrue);
      expect(c.exitArmed, isTrue);
    });

    test('home root without a queue: no window, Back leaves the app', () {
      app.queue = [];
      final shown = <String>[];
      final c = TvBackController(
        closeOverlays: () => false,
        isNpOpen: () => app.npOpen,
        openNowPlaying: app.openNowPlaying,
        closeNowPlaying: app.closeNowPlaying,
        hideNpControls: () => false,
        canBack: () => app.canBack,
        back: app.back,
        isTvHomeRoot: () => tvLayout && app.path == '/home' && app.hasQueue,
        lang: () => 'zh',
        timerFactory: clock.create,
        showToastFn: shown.add,
      );
      expect(c.handle(), TvBackAction.background);
      expect(app.npOpen, isFalse);
      expect(shown, isEmpty);
    });

    test('ja UI language toast text', () {
      app.queue = [track];
      final shown = <String>[];
      final c = TvBackController(
        closeOverlays: () => false,
        isNpOpen: () => app.npOpen,
        openNowPlaying: app.openNowPlaying,
        closeNowPlaying: app.closeNowPlaying,
        hideNpControls: () => false,
        canBack: () => app.canBack,
        back: app.back,
        isTvHomeRoot: () => true,
        lang: () => 'ja',
        timerFactory: clock.create,
        showToastFn: shown.add,
      );
      c.handle();
      expect(shown, ['もう一度戻るで終了']);
    });
  });

  group('TvInput MENU / INFO key', () {
    KeyDownEvent down(LogicalKeyboardKey k) => KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.contextMenu,
      logicalKey: k,
      timeStamp: Duration.zero,
    );
    KeyUpEvent up(LogicalKeyboardKey k) => KeyUpEvent(
      physicalKey: PhysicalKeyboardKey.contextMenu,
      logicalKey: k,
      timeStamp: Duration.zero,
    );

    test('MENU and INFO on Now Playing are consumed and call onNpMenu once per press', () {
      var bypass = true, menus = 0, toggles = 0;
      final input = TvInput(
        onPrev: () {},
        onNext: () {},
        onTogglePlay: () => toggles++,
        isActive: () => true,
        isTyping: () => false,
        isBypassed: () => bypass,
        onNpMenu: () => menus++,
        timerFactory: clock.create,
      );
      for (final k in [LogicalKeyboardKey.contextMenu, LogicalKeyboardKey.info]) {
        expect(input.handleKeyEvent(down(k)), KeyEventResult.handled);
        expect(menus, k == LogicalKeyboardKey.contextMenu ? 1 : 2);
        expect(input.handleKeyEvent(up(k)), KeyEventResult.handled);
        expect(menus, k == LogicalKeyboardKey.contextMenu ? 1 : 2);
      }
      // Other keys still pass through untouched, long-press state untouched.
      expect(input.handleKeyEvent(down(LogicalKeyboardKey.arrowLeft)),
          KeyEventResult.ignored);
      expect(toggles, 0);
      expect(clock.timers, isEmpty);
    });

    test('MENU while not on Now Playing passes through (no menu callback)', () {
      var menus = 0, toggles = 0;
      final input = TvInput(
        onPrev: () {},
        onNext: () {},
        onTogglePlay: () => toggles++,
        isActive: () => true,
        isTyping: () => false,
        isBypassed: () => false,
        onNpMenu: () => menus++,
        timerFactory: clock.create,
      );
      expect(input.handleKeyEvent(down(LogicalKeyboardKey.contextMenu)),
          KeyEventResult.ignored);
      expect(input.handleKeyEvent(down(LogicalKeyboardKey.info)),
          KeyEventResult.ignored);
      expect(menus, 0);
    });

    test('without onNpMenu the bypassed state passes MENU through as before', () {
      final input = TvInput(
        onPrev: () {},
        onNext: () {},
        onTogglePlay: () {},
        isActive: () => true,
        isBypassed: () => true,
        timerFactory: clock.create,
      );
      expect(input.handleKeyEvent(down(LogicalKeyboardKey.contextMenu)),
          KeyEventResult.ignored);
    });

    test('MENU closes Now Playing like Back at rest: controls first, then the page', () {
      app.queue = [track];
      app.go('/artist/@demo/ar1');
      app.openNowPlaying();
      var controls = true;
      // The same callback main.dart wires to TvInput.onNpMenu.
      void onNpMenu() {
        if (!app.npOpen) return;
        if (controls) {
          controls = false; // hideTvControls() consumed the key
          return;
        }
        app.closeNowPlaying();
      }

      final input = TvInput(
        onPrev: () {},
        onNext: () {},
        onTogglePlay: () {},
        isActive: () => tvLayout,
        isTyping: () => false,
        isBypassed: () => tvLayout && app.npOpen,
        onNpMenu: onNpMenu,
        timerFactory: clock.create,
      );
      // Controls shown: MENU hides them, Now Playing stays.
      expect(input.handleKeyEvent(down(LogicalKeyboardKey.contextMenu)),
          KeyEventResult.handled);
      expect(app.npOpen, isTrue);
      expect(controls, isFalse);
      // The key-up is swallowed without firing again.
      expect(input.handleKeyEvent(up(LogicalKeyboardKey.contextMenu)),
          KeyEventResult.handled);
      expect(app.npOpen, isTrue);
      // Next MENU (INFO key) closes Now Playing → the page it came from.
      expect(input.handleKeyEvent(down(LogicalKeyboardKey.info)),
          KeyEventResult.handled);
      expect(app.npOpen, isFalse);
      expect(app.path, '/artist/@demo/ar1');
      // Now Playing closed: MENU passes through again.
      expect(input.handleKeyEvent(down(LogicalKeyboardKey.contextMenu)),
          KeyEventResult.ignored);
    });

    test('installTvInput forwards onNpMenu', () {
      var menus = 0;
      final input = installTvInput(
        onPrev: () {},
        onNext: () {},
        onTogglePlay: () {},
        isActive: () => true,
        isBypassed: () => true,
        onNpMenu: () => menus++,
      );
      addTearDown(input.dispose);
      expect(input.onNpMenu, isNotNull);
      expect(input.handleKeyEvent(down(LogicalKeyboardKey.contextMenu)),
          KeyEventResult.handled);
      expect(menus, 1);
      expect(input.handleKeyEvent(down(LogicalKeyboardKey.info)),
          KeyEventResult.handled);
      expect(menus, 2);
    });
  });
}
