import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/tv.dart';
import 'package:yesplaymusic/state.dart';
import 'package:yesplaymusic/tv_input.dart';
import 'package:yesplaymusic/ui/tap.dart';

/// Manually fired timer so the long-press state machine can be tested without
/// waiting real time.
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

  void fireActive() {
    for (final t in List<_FakeTimer>.of(timers)) {
      if (t.isActive) t.fire();
    }
  }
}

KeyDownEvent _down(PhysicalKeyboardKey physical, LogicalKeyboardKey logical) =>
    KeyDownEvent(
      physicalKey: physical,
      logicalKey: logical,
      timeStamp: Duration.zero,
    );

KeyUpEvent _up(PhysicalKeyboardKey physical, LogicalKeyboardKey logical) =>
    KeyUpEvent(
      physicalKey: physical,
      logicalKey: logical,
      timeStamp: Duration.zero,
    );

KeyRepeatEvent _repeat(
  PhysicalKeyboardKey physical,
  LogicalKeyboardKey logical,
) => KeyRepeatEvent(
  physicalKey: physical,
  logicalKey: logical,
  timeStamp: Duration.zero,
);

const _left = (PhysicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowLeft);
const _right = (PhysicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowRight);
const _arrowUp = (PhysicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowUp);
const _ok = (PhysicalKeyboardKey.select, LogicalKeyboardKey.select);

Widget _app(Widget home) => WidgetsApp(
  color: const Color(0xFF000000),
  builder: (_, _) =>
      Directionality(textDirection: TextDirection.ltr, child: home),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TvInput state machine', () {
    late _FakeClock clock;
    late int prev, next, toggles;
    late bool active, typing;
    late TvInput input;

    setUp(() {
      clock = _FakeClock();
      prev = next = toggles = 0;
      active = true;
      typing = false;
      input = TvInput(
        onPrev: () => prev++,
        onNext: () => next++,
        onTogglePlay: () => toggles++,
        isActive: () => active,
        isTyping: () => typing,
        timerFactory: clock.create,
      );
    });

    test('short arrows pass through untouched and never fire actions', () {
      expect(
        input.handleKeyEvent(_down(_right.$1, _right.$2)),
        KeyEventResult.ignored,
      );
      expect(next, 0);
      expect(
        input.handleKeyEvent(_up(_right.$1, _right.$2)),
        KeyEventResult.ignored,
      );
      expect(next, 0);
      expect(clock.active, isEmpty);

      expect(
        input.handleKeyEvent(_down(_left.$1, _left.$2)),
        KeyEventResult.ignored,
      );
      expect(
        input.handleKeyEvent(_up(_left.$1, _left.$2)),
        KeyEventResult.ignored,
      );
      expect(prev, 0);
      expect(clock.active, isEmpty);
    });

    test('up/down are ignored completely', () {
      expect(
        input.handleKeyEvent(_down(_arrowUp.$1, _arrowUp.$2)),
        KeyEventResult.ignored,
      );
      expect(clock.active, isEmpty);
      expect(
        input.handleKeyEvent(_up(_arrowUp.$1, _arrowUp.$2)),
        KeyEventResult.ignored,
      );
      expect(prev + next + toggles, 0);
    });

    test('arrow repeats are swallowed while the key is held', () {
      input.handleKeyEvent(_down(_right.$1, _right.$2));
      expect(
        input.handleKeyEvent(_repeat(_right.$1, _right.$2)),
        KeyEventResult.handled,
      );
      expect(next, 0);
      clock.fireActive();
      expect(next, 1);
    });

    test('long right fires next once; repeats and release are consumed', () {
      input.handleKeyEvent(_down(_right.$1, _right.$2));
      expect(next, 0);
      clock.fireActive();
      expect(next, 1);
      expect(
        input.handleKeyEvent(_repeat(_right.$1, _right.$2)),
        KeyEventResult.handled,
      );
      expect(
        input.handleKeyEvent(_up(_right.$1, _right.$2)),
        KeyEventResult.handled,
      );
      expect(next, 1);
      clock.fireActive(); // no timer left
      expect(next, 1);
    });

    test('long left fires prev once', () {
      input.handleKeyEvent(_down(_left.$1, _left.$2));
      clock.fireActive();
      expect(prev, 1);
      expect(next, 0);
      expect(
        input.handleKeyEvent(_up(_left.$1, _left.$2)),
        KeyEventResult.handled,
      );
      expect(prev, 1);
    });

    test('short OK is held back and confirmed on release without toggling', () {
      expect(
        input.handleKeyEvent(_down(_ok.$1, _ok.$2)),
        KeyEventResult.handled,
      );
      expect(toggles, 0);
      expect(
        input.handleKeyEvent(_repeat(_ok.$1, _ok.$2)),
        KeyEventResult.handled,
      );
      expect(input.handleKeyEvent(_up(_ok.$1, _ok.$2)), KeyEventResult.handled);
      expect(toggles, 0);
    });

    test('long OK toggles playback once and does not confirm', () {
      input.handleKeyEvent(_down(_ok.$1, _ok.$2));
      expect(toggles, 0);
      clock.fireActive();
      expect(toggles, 1);
      expect(
        input.handleKeyEvent(_repeat(_ok.$1, _ok.$2)),
        KeyEventResult.handled,
      );
      expect(input.handleKeyEvent(_up(_ok.$1, _ok.$2)), KeyEventResult.handled);
      expect(toggles, 1);
    });

    test('enter, numpadEnter and gameButtonA are OK too', () {
      for (final (p, k) in [
        (PhysicalKeyboardKey.enter, LogicalKeyboardKey.enter),
        (PhysicalKeyboardKey.numpadEnter, LogicalKeyboardKey.numpadEnter),
        (PhysicalKeyboardKey.gameButtonA, LogicalKeyboardKey.gameButtonA),
      ]) {
        input.handleKeyEvent(_down(p, k));
        clock.fireActive();
        input.handleKeyEvent(_up(p, k));
      }
      expect(toggles, 3);
    });

    test('inactive handler ignores everything', () {
      active = false;
      expect(
        input.handleKeyEvent(_down(_right.$1, _right.$2)),
        KeyEventResult.ignored,
      );
      expect(clock.active, isEmpty);
      expect(
        input.handleKeyEvent(_down(_ok.$1, _ok.$2)),
        KeyEventResult.ignored,
      );
      expect(clock.active, isEmpty);
      expect(input.handleKeyEvent(_up(_ok.$1, _ok.$2)), KeyEventResult.ignored);
      expect(prev + next + toggles, 0);
    });

    test('bypassed handler passes keys through and drops a pending press', () {
      var bypass = false;
      final b = TvInput(
        onPrev: () => prev++,
        onNext: () => next++,
        onTogglePlay: () => toggles++,
        isActive: () => active,
        isTyping: () => typing,
        isBypassed: () => bypass,
        timerFactory: clock.create,
      );
      // Holding OK, then the page that decodes the remote itself opens: the
      // pending long press is dropped and nothing fires on release.
      expect(b.handleKeyEvent(_down(_ok.$1, _ok.$2)), KeyEventResult.handled);
      bypass = true;
      expect(b.handleKeyEvent(_up(_ok.$1, _ok.$2)), KeyEventResult.ignored);
      expect(clock.active, isEmpty);
      expect(toggles, 0);
      // While bypassed every key passes through untouched, long holds too.
      for (final (p, k) in [_left, _right, _ok]) {
        expect(b.handleKeyEvent(_down(p, k)), KeyEventResult.ignored);
        expect(b.handleKeyEvent(_repeat(p, k)), KeyEventResult.ignored);
        expect(b.handleKeyEvent(_up(p, k)), KeyEventResult.ignored);
      }
      expect(clock.active, isEmpty);
      expect(prev + next + toggles, 0);
      // Once the bypass lifts the state machine works again.
      bypass = false;
      expect(
        b.handleKeyEvent(_down(_right.$1, _right.$2)),
        KeyEventResult.ignored,
      );
      expect(clock.active, hasLength(1));
      clock.fireActive();
      expect(next, 1);
    });

    test('typing in a text field passes every key through', () {
      typing = true;
      for (final (p, k) in [_left, _right, _ok]) {
        expect(input.handleKeyEvent(_down(p, k)), KeyEventResult.ignored);
        expect(input.handleKeyEvent(_repeat(p, k)), KeyEventResult.ignored);
        expect(clock.active, isEmpty);
        expect(input.handleKeyEvent(_up(p, k)), KeyEventResult.ignored);
      }
      expect(prev + next + toggles, 0);
    });

    test('losing the active state mid-hold cancels the pending action', () {
      input.handleKeyEvent(_down(_ok.$1, _ok.$2));
      active = false;
      expect(
        input.handleKeyEvent(_repeat(_ok.$1, _ok.$2)),
        KeyEventResult.ignored,
      );
      expect(clock.active, isEmpty);
      expect(toggles, 0);
    });
  });

  group('TV volume default', () {
    testWidgets('defaults to full scale on TV and keeps an explicit volume', (
      tester,
    ) async {
      tvLayout = false;
      final app = AppState();
      addTearDown(() {
        app.dispose();
        tvLayout = false;
      });
      // Let the constructor's async TV detection settle (not a TV in tests)
      await tester.pump();
      expect(tvLayout, isFalse);
      final initial = app.volume;

      // Switching to the TV layout raises an untouched volume to 100 %
      await app.setTvMode('on');
      expect(tvLayout, isTrue);
      expect(app.volume, 1.0);

      // A stored volume is kept when the TV layout is re-applied
      app.setVolume(0.4);
      await tester.pump(const Duration(milliseconds: 600));
      await app.setTvMode('auto');
      expect(tvLayout, isFalse);
      await app.setTvMode('on');
      expect(app.volume, 0.4);

      // Phones keep the non-TV default when no volume was stored
      if (initial != 1.0) expect(initial, 0.72);
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group('installTvInput', () {
    tearDown(() {
      uninstallTvInput();
      tvLayout = false;
    });

    test('installs once and replaces a previous installation', () {
      final a = installTvInput(
        onPrev: () {},
        onNext: () {},
        onTogglePlay: () {},
      );
      expect(tvInputInstalled, isTrue);
      expect(a.attached, isTrue);
      final b = installTvInput(
        onPrev: () {},
        onNext: () {},
        onTogglePlay: () {},
      );
      expect(a.attached, isFalse);
      expect(b.attached, isTrue);
      uninstallTvInput();
      expect(tvInputInstalled, isFalse);
      expect(b.attached, isFalse);
    });

    testWidgets('short OK activates the focused Tap on release', (
      tester,
    ) async {
      tvLayout = true;
      var taps = 0, toggles = 0;
      installTvInput(
        onPrev: () {},
        onNext: () {},
        onTogglePlay: () => toggles++,
      );
      await tester.pumpWidget(
        _app(
          Center(
            child: Tap(
              autofocus: true,
              onTap: () => taps++,
              builder: (_, _, _) =>
                  const SizedBox(width: 120, height: 40, child: Text('A')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 50));
      expect(taps, 0, reason: 'the press is decided on release');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(taps, 1);
      expect(toggles, 0);
    });

    testWidgets('long OK toggles playback and does not activate the Tap', (
      tester,
    ) async {
      tvLayout = true;
      var taps = 0, toggles = 0;
      installTvInput(
        onPrev: () {},
        onNext: () {},
        onTogglePlay: () => toggles++,
      );
      await tester.pumpWidget(
        _app(
          Center(
            child: Tap(
              autofocus: true,
              onTap: () => taps++,
              builder: (_, _, _) =>
                  const SizedBox(width: 120, height: 40, child: Text('A')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 700));
      expect(toggles, 1);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(taps, 0);
      expect(toggles, 1);
    });

    testWidgets(
      'short arrows move focus; long arrows skip tracks; focus restored',
      (tester) async {
        tvLayout = true;
        var prev = 0, next = 0;
        installTvInput(
          onPrev: () => prev++,
          onNext: () => next++,
          onTogglePlay: () {},
        );
        await tester.pumpWidget(_app(Center(child: row())));
        await tester.pumpAndSettle();
        expect(find.text('A focused'), findsOneWidget);

        // Short right: normal focus movement, no track change
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(find.text('B focused'), findsOneWidget);
        expect(next, 0);

        // Long left: focus goes back right after the initial move, prev fires once
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('A focused'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 600));
        expect(prev, 1);
        await tester.pump();
        expect(find.text('B focused'), findsOneWidget);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();
        expect(prev, 1);

        // Long right: next fires once
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump(const Duration(milliseconds: 700));
        expect(next, 1);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(next, 1);
      },
    );

    testWidgets('inactive when tvLayout is off: OK activates on key-down', (
      tester,
    ) async {
      tvLayout = false;
      var taps = 0, toggles = 0;
      installTvInput(
        onPrev: () {},
        onNext: () {},
        onTogglePlay: () => toggles++,
      );
      await tester.pumpWidget(
        _app(
          Center(
            child: Tap(
              autofocus: true,
              onTap: () => taps++,
              builder: (_, _, _) =>
                  const SizedBox(width: 120, height: 40, child: Text('A')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(taps, 1, reason: 'not intercepted when not in TV layout');
      await tester.pump(const Duration(milliseconds: 700));
      expect(toggles, 0);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await tester.pump();
    });

    testWidgets('keys pass through while an EditableText is focused', (
      tester,
    ) async {
      tvLayout = true;
      var prev = 0, next = 0, toggles = 0;
      installTvInput(
        onPrev: () => prev++,
        onNext: () => next++,
        onTogglePlay: () => toggles++,
      );
      final controller = TextEditingController(text: 'abc');
      final focusNode = FocusNode();
      addTearDown(() {
        controller.dispose();
        focusNode.dispose();
      });
      await tester.pumpWidget(
        _app(
          MediaQuery(
            data: const MediaQueryData(),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Align(
                alignment: Alignment.topLeft,
                child: EditableText(
                  controller: controller,
                  focusNode: focusNode,
                  style: const TextStyle(
                    color: Color(0xFF000000),
                    fontSize: 14,
                  ),
                  cursorColor: const Color(0xFF000000),
                  backgroundCursorColor: const Color(0xFF888888),
                ),
              ),
            ),
          ),
        ),
      );
      focusNode.requestFocus();
      await tester.pump();

      // Long OK in a text field must not toggle playback
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await tester.pump();
      // Long arrows in a text field must not skip tracks
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(prev, 0);
      expect(next, 0);
      expect(toggles, 0);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}

Widget row() => Row(
  mainAxisSize: MainAxisSize.min,
  children: [
    Tap(
      autofocus: true,
      onTap: () {},
      builder: (_, h, _) =>
          SizedBox(width: 120, height: 40, child: Text(h ? 'A focused' : 'A')),
    ),
    Tap(
      onTap: () {},
      builder: (_, h, _) =>
          SizedBox(width: 120, height: 40, child: Text(h ? 'B focused' : 'B')),
    ),
  ],
);
