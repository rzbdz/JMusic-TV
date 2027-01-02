import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/music/source.dart';
import 'package:yesplaymusic/state.dart';
import 'package:yesplaymusic/tv.dart';

/// Manually fired timer so the 60 s Now Playing history timer can be tested
/// without waiting real time.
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

const _artist1 = '/artist/@demo/ar1';
const _album1 = '/album/@demo/al1';
const _playlist1 = '/playlist/@demo/pl1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppState app;
  late _FakeClock clock;

  setUp(() {
    tvLayout = true;
    clock = _FakeClock();
    app = AppState();
    // AppState probes the platform TV mode asynchronously on construction;
    // on a non-Android test host that answers "not a TV" and would flip the
    // global tvLayout off a microtask later. Pin the TV layout back on.
    Future<void>.microtask(() => tvLayout = true);
    app.clearQueue();
    app.tvHistoryTimerFactory = clock.create;
    // No AppScope in this pure state test: let the state arm the timer itself.
    app.autoNpHistoryTimer = true;
    app.sources.add(_Remote('demo', {Op.home, Op.browse}));
    app.sources.add(_Remote('bare', {}));
    app.pluginsLoaded = true;
    app.setSource('demo');
    app.replace('/home');
  });

  tearDown(() {
    tvLayout = false;
    app.dispose();
  });

  group('TV per-section back stacks', () {
    test('an artist opened from Home belongs to Home and survives a rail switch', () {
      app.go(_artist1);
      expect(app.path, _artist1);
      expect(app.tvStackOf(TvTab.home), ['/home', _artist1]);
      expect(app.canBack, isTrue);

      // Switch to Discover via the rail: Home's stack is kept, Discover roots.
      app.goTab(1);
      expect(app.path, '/discover');
      expect(app.tvStackOf(TvTab.discover), ['/discover']);
      expect(app.tvStackOf(TvTab.home), ['/home', _artist1]);
      expect(app.canBack, isFalse);

      // Back to Home via the rail: the artist page is still there.
      app.goTab(0);
      expect(app.path, _artist1);
      expect(app.canBack, isTrue);

      // Back walks Home's stack one page at a time, then stops at the root.
      app.back();
      expect(app.path, '/home');
      expect(app.canBack, isFalse);
      app.back(); // no-op at the root
      expect(app.path, '/home');
    });

    test('switching tabs pushes nothing on the other stacks; goTab(0) on Home is a no-op', () {
      app.go(_artist1);
      app.go(_album1);
      expect(app.tvStackOf(TvTab.home), ['/home', _artist1, _album1]);

      app.goTab(1);
      app.goTab(2);
      app.goTab(3);
      expect(app.tvStackOf(TvTab.home), ['/home', _artist1, _album1]);
      expect(app.tvStackOf(TvTab.discover), ['/discover']);
      expect(app.tvStackOf(TvTab.library), [app.defaultLibraryPath]);
      expect(app.tvStackOf(TvTab.search), ['/search']);
      expect(app.path, '/search');
      expect(app.canBack, isFalse);

      // Back on a non-Home root does not jump to the home rule: nothing changes.
      app.back();
      expect(app.path, '/search');
      expect(app.canBack, isFalse);

      // The same section again: stays where it was, stack untouched.
      app.goTab(2);
      app.go(_album1);
      expect(app.tvStackOf(TvTab.library), [app.defaultLibraryPath, _album1]);
      app.goTab(2);
      expect(app.path, _album1);
      expect(app.tvStackOf(TvTab.library), [app.defaultLibraryPath, _album1]);
      app.goTab(0);
      expect(app.path, _album1);
      expect(app.tvStackOf(TvTab.home), ['/home', _artist1, _album1]);
    });

    test('the same artist opened from Library belongs to Library, from Home to Home', () {
      app.go(_artist1);
      expect(app.tvStackOf(TvTab.home), ['/home', _artist1]);

      app.goTab(2);
      app.go(_artist1);
      expect(app.tvStackOf(TvTab.library), [app.defaultLibraryPath, _artist1]);
      expect(app.tvStackOf(TvTab.home), ['/home', _artist1]);

      app.goTab(0);
      expect(app.path, _artist1);
      app.back();
      expect(app.path, '/home');

      app.goTab(2);
      expect(app.path, _artist1);
      app.back();
      expect(app.path, app.defaultLibraryPath);
    });

    test('two levels deep per section: Back walks each section own history', () {
      app.go(_artist1);
      app.go(_album1);
      app.goTab(1);
      app.go(_playlist1);
      expect(app.tvStackOf(TvTab.discover), ['/discover', _playlist1]);

      app.goTab(0);
      expect(app.tvStackOf(TvTab.home), ['/home', _artist1, _album1]);
      app.back();
      expect(app.path, _artist1);
      expect(app.canBack, isTrue);
      app.back();
      expect(app.path, '/home');
      expect(app.canBack, isFalse);

      app.goTab(1);
      expect(app.path, _playlist1);
      app.back();
      expect(app.path, '/discover');
      expect(app.canBack, isFalse);
    });

    test('replace() replaces the top of the active stack only', () {
      app.go(_artist1);
      app.replace(_album1);
      expect(app.tvStackOf(TvTab.home), ['/home', _album1]);
      expect(app.path, _album1);
      app.back();
      expect(app.path, '/home');

      // Library sub-tabs: replace swaps the root of the active Library stack
      // and leaves the other sections alone.
      app.goTab(2);
      app.go(_playlist1);
      expect(app.tvStackOf(TvTab.library), [app.defaultLibraryPath, _playlist1]);
      app.back();
      app.replace('/library/albums');
      expect(app.tvStackOf(TvTab.library), ['/library/albums']);
      expect(app.tvStackOf(TvTab.home), ['/home']);
    });

    test('navigating to another section root records the page there (go)', () {
      app.go(_artist1);
      expect(app.tvStackOf(TvTab.home), ['/home', _artist1]);

      // Settings opened from a page via app.go('/settings'): its own section,
      // Home keeps the artist page.
      app.go('/settings');
      expect(app.path, '/settings');
      expect(app.tvStackOf(TvTab.settings), ['/settings']);
      expect(app.tvStackOf(TvTab.home), ['/home', _artist1]);
      expect(app.canBack, isFalse);

      // Back from Settings does not pop Home's stack.
      app.back();
      expect(app.path, '/settings');

      app.goTab(0);
      expect(app.path, _artist1);
      app.back();
      expect(app.path, '/home');

      // Going to /discover via go() switches to the Discover stack (root, not
      // a second /discover after Home's pages).
      app.go('/discover');
      expect(app.path, '/discover');
      expect(app.tvStackOf(TvTab.discover), ['/discover']);
      expect(app.tvStackOf(TvTab.home), ['/home']);
    });

    test('a library route that is not a root opened from another section stays on that section', () {
      app.go(_artist1);
      app.go(_album1);
      expect(app.tvStackOf(TvTab.home), ['/home', _artist1, _album1]);
      expect(app.tvStackOf(TvTab.library), [app.defaultLibraryPath]);
      app.back();
      expect(app.path, _artist1);
    });

    test('library section root follows the configured default tab only when untouched', () {
      app.goTab(2);
      expect(app.path, app.defaultLibraryPath);
      app.go(_artist1);
      expect(app.tvStackOf(TvTab.library), [app.defaultLibraryPath, _artist1]);
      app.setLibraryDefaultTab(LibraryDefaultTab.songs);
      expect(app.defaultLibraryPath, '/library/songs');
      // The saved stack's root is refreshed; the artist page stays on top.
      app.goTab(0);
      app.goTab(2);
      expect(app.path, _artist1);
      expect(app.tvStackOf(TvTab.library), ['/library/songs', _artist1]);
      app.back();
      expect(app.path, '/library/songs');
    });

    test('a section with its own history stays where it was left even if it was no root', () {
      app.goTab(1);
      app.go(_artist1);
      app.goTab(0);
      app.go(_album1);
      app.goTab(1);
      expect(app.path, _artist1);
      expect(app.canBack, isTrue);
      app.goTab(0);
      expect(app.path, _album1);
    });

    test('clearTabHistories resets every section to its root; the active section at once', () {
      app.go(_artist1);
      app.go(_album1);
      app.goTab(1);
      app.go(_playlist1);
      app.goTab(2);
      app.go(_artist1);
      app.go(_album1);

      app.clearTabHistories();
      expect(app.tvStackOf(TvTab.home), ['/home']);
      expect(app.tvStackOf(TvTab.discover), ['/discover']);
      expect(app.tvStackOf(TvTab.library), [app.defaultLibraryPath]);
      expect(app.tvStackOf(TvTab.search), ['/search']);
      expect(app.path, app.defaultLibraryPath);
      expect(app.canBack, isFalse);

      app.goTab(0);
      expect(app.path, '/home');
      expect(app.canBack, isFalse);
      app.goTab(1);
      expect(app.path, '/discover');
      expect(app.canBack, isFalse);
    });

    test('desktop/phone (tvLayout off) keeps the single stack and goTab pushes', () {
      tvLayout = false;
      final d = AppState();
      addTearDown(d.dispose);
      d.autoNpHistoryTimer = true;
      d.pluginsLoaded = true;
      d.sources.add(_Remote('demo', {Op.home, Op.browse}));
      d.setSource('demo');
      d.replace('/home');
      expect(d.path, '/home');
      d.go(_artist1);
      expect(d.path, _artist1);
      d.goTab(2);
      expect(d.path, d.defaultLibraryPath);
      // The old page is still behind Back, as before the TV stacks.
      expect(d.canBack, isTrue);
      d.back();
      expect(d.path, _artist1);
      // No TV section stacks exist on desktop/phone.
      expect(d.tvStackOf(TvTab.home), ['/home']);
    });
  });

  group('TV Now Playing 60 s history clear', () {
    test('const is one minute', () {
      expect(AppState.tvNpHistoryClearDelay, const Duration(minutes: 1));
    });

    test('staying on Now Playing 60 s clears every section stack', () {
      app.go(_artist1);
      app.go(_album1);
      app.goTab(1);
      app.go(_playlist1);
      app.goTab(0);

      app.openNowPlaying();
      expect(app.npOpen, isTrue);
      expect(app.npHistoryTimerActive, isTrue);
      expect(clock.active, hasLength(1));
      expect(clock.active.single.duration, AppState.tvNpHistoryClearDelay);

      // Still on Now Playing when the 60 s timer fires: every section stack
      // keeps its pages until the timer actually fires.
      expect(app.tvStackOf(TvTab.home), ['/home', _artist1, _album1]);
      expect(app.tvStackOf(TvTab.discover), ['/discover', _playlist1]);
      expect(app.tvStackOf(TvTab.library), [app.defaultLibraryPath]);
      expect(app.canBack, isTrue);
      clock.active.single.fire();
      expect(app.npHistoryTimerActive, isFalse);
      expect(app.tvStackOf(TvTab.home), ['/home']);
      expect(app.tvStackOf(TvTab.discover), ['/discover']);
    });

    test('the timer firing after 60 s clears all stacks and leaves Now Playing open', () {
      app.go(_artist1);
      app.goTab(1);
      app.go(_playlist1);
      app.goTab(0);
      app.go(_album1);

      app.openNowPlaying();
      clock.active.single.fire();

      expect(app.npOpen, isTrue, reason: 'Now Playing stays open');
      expect(app.tvStackOf(TvTab.home), ['/home']);
      expect(app.tvStackOf(TvTab.discover), ['/discover']);
      expect(app.tvStackOf(TvTab.library), [app.defaultLibraryPath]);
      expect(app.tvStackOf(TvTab.search), ['/search']);
      expect(app.path, '/home');
      expect(app.canBack, isFalse);
      // Closing Now Playing lands on the section root, not the cleared page.
      app.closeNowPlaying();
      expect(app.path, '/home');
      expect(app.canBack, isFalse);
    });

    test('closing Now Playing before 60 s cancels the timer and clears nothing', () {
      app.go(_artist1);
      app.openNowPlaying();
      final t = clock.active.single;
      app.closeNowPlaying();
      expect(app.npHistoryTimerActive, isFalse);
      expect(t.isActive, isFalse);
      t.fire(); // a stale fire does nothing
      expect(app.tvStackOf(TvTab.home), ['/home', _artist1]);
      expect(app.path, _artist1);
      clock.active; // no timers left
      expect(clock.active, isEmpty);
    });

    test('reopening Now Playing restarts the full minute', () {
      app.go(_artist1);
      app.openNowPlaying();
      final first = clock.active.single;
      app.closeNowPlaying();
      app.openNowPlaying();
      expect(clock.active, hasLength(1));
      final second = clock.active.single;
      expect(identical(first, second), isFalse);
      expect(second.duration, AppState.tvNpHistoryClearDelay);
      first.fire(); // stale timer: ignored
      expect(app.tvStackOf(TvTab.home), ['/home', _artist1]);
      second.fire();
      expect(app.tvStackOf(TvTab.home), ['/home']);
    });

    test('a track change or controls showing does not restart the timer', () {
      app.playList([
        Track.of(const m.Track(id: 't1', name: 'One', source: 'demo', duration: 200000)),
        Track.of(const m.Track(id: 't2', name: 'Two', source: 'demo', duration: 200000)),
      ]);
      app.go(_artist1);
      app.openNowPlaying();
      final t = clock.active.single;
      expect(clock.timers, hasLength(1));

      app.next();
      expect(clock.timers, hasLength(1), reason: 'track change does not re-arm');
      expect(identical(clock.active.single, t), isTrue);

      app.setNpTab(NpTab.queue);
      expect(clock.timers, hasLength(1));
      expect(app.npHistoryTimerActive, isTrue);

      t.fire();
      expect(app.tvStackOf(TvTab.home), ['/home']);
    });

    test('openNowPlaying(tab) while already open does not restart the timer', () {
      app.openNowPlaying();
      final t = clock.active.single;
      app.openNowPlaying(NpTab.queue);
      expect(app.npTab, NpTab.queue);
      expect(clock.timers, hasLength(1));
      expect(identical(clock.active.single, t), isTrue);
    });

    test('open(route) closes Now Playing and cancels the timer', () {
      app.go(_artist1);
      app.openNowPlaying();
      expect(app.npHistoryTimerActive, isTrue);
      app.open('/search');
      expect(app.npOpen, isFalse);
      expect(app.npHistoryTimerActive, isFalse);
      expect(app.tvStackOf(TvTab.home), ['/home', _artist1]);
    });

    test('the timer is TV-only: desktop/phone never starts it', () {
      tvLayout = false;
      app.openNowPlaying();
      expect(app.npHistoryTimerActive, isFalse);
      expect(clock.timers, isEmpty);
      app.openNowPlaying(NpTab.queue);
      app.closeNowPlaying();
    });

    test('source change clears every section stack and cancels the timer', () {
      app.go(_artist1);
      app.goTab(1);
      app.go(_playlist1);
      app.goTab(0);
      app.openNowPlaying();
      expect(app.npHistoryTimerActive, isTrue);
      app.setSource('bare');
      expect(app.npOpen, isFalse);
      expect(app.npHistoryTimerActive, isFalse);
      expect(app.tvStackOf(TvTab.home), ['/home']);
      expect(app.tvStackOf(TvTab.discover), ['/discover']);
      expect(app.canBack, isFalse);
    });
  });
}
