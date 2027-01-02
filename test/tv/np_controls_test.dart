// Tests for lib/tv/np/np_controls.dart: the Apple Music–style progress line,
// controls chrome fade, rounded-square control button and the three-bar
// "now playing" indicator.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/motion.dart';
import 'package:yesplaymusic/theme.dart';
import 'package:yesplaymusic/tv/np/np_controls.dart';
import 'package:yesplaymusic/ui/icons.dart';

const _kProgress = ValueKey('np-progress');
const _kLine = ValueKey('np-progress-line');
const _kElapsed = ValueKey('np-progress-elapsed');
const _kRemaining = ValueKey('np-progress-remaining');
const _kThumb = ValueKey('np-progress-thumb');

/// Full 800×600 test surface with [child] flush at the bottom edge, so global
/// coordinates equal screen coordinates.
Widget _bottomStage(Widget child) => Directionality(
  textDirection: TextDirection.ltr,
  child: SizedBox(
    width: 800,
    height: 600,
    child: Stack(
      children: [
        Positioned(left: 0, right: 0, bottom: 0, child: child),
      ],
    ),
  ),
);

Widget _centered(Widget child) => Directionality(
  textDirection: TextDirection.ltr,
  child: Center(child: child),
);

Color _fillOf(WidgetTester t, Finder button) => (t
        .widget<DecoratedBox>(
          find.descendant(
            of: button,
            matching: find.byKey(const ValueKey('np-control-fill')),
          ),
        )
        .decoration as ShapeDecoration)
    .color!;

double _scaleOf(WidgetTester t, Finder button) =>
    t
        .widget<Transform>(
          find.descendant(
            of: button,
            matching: find.byKey(const ValueKey('np-control-scale')),
          ),
        )
        .transform
        .storage[0];

double _alpha(Color c) => c.a;

void _disablePlatformAnimations(WidgetTester t) {
  t.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
}

void main() {
  setUp(() {
    debugSetReduceMotionPref(kReduceMotionOff);
  });
  tearDown(() {
    debugSetReduceMotionPref(kReduceMotionAuto);
  });

  group('NpProgressLine', () {
    testWidgets('at rest: 3 px edge-to-edge line at the very bottom, no labels '
        'or thumb', (t) async {
      await t.pumpWidget(
        _bottomStage(
          const NpProgressLine(
            progress: 0.4,
            elapsedLabel: '1:23',
            remainingLabel: '−2:45',
            shown: false,
            focused: false,
          ),
        ),
      );
      final root = t.getRect(find.byKey(_kProgress));
      expect(root.height, closeTo(20, 0.01));
      expect(root.bottom, closeTo(600, 0.01));
      expect(root.width, closeTo(800, 0.01));

      final line = t.getRect(find.byKey(_kLine));
      expect(line.left, closeTo(0, 0.01));
      expect(line.right, closeTo(800, 0.01));
      expect(line.height, closeTo(3, 0.01));
      expect(line.bottom, closeTo(600, 0.01));

      final decos = t
          .widgetList<DecoratedBox>(
            find.descendant(of: find.byKey(_kLine), matching: find.byType(DecoratedBox)),
          )
          .toList();
      expect(decos, hasLength(2));
      final track = (decos[0].decoration as BoxDecoration).color!;
      final played = (decos[1].decoration as BoxDecoration).color!;
      expect(_alpha(track), closeTo(0.22, 0.001));
      expect(_alpha(played), closeTo(0.92, 0.001));

      expect(find.byKey(_kElapsed), findsNothing);
      expect(find.byKey(_kRemaining), findsNothing);
      expect(find.byKey(_kThumb), findsNothing);
    });

    testWidgets('shown + unfocused: labels 16 px from the screen edges, 6 px '
        'above the line, tnum 16 w700', (t) async {
      await t.pumpWidget(
        _bottomStage(
          const NpProgressLine(
            progress: 0.5,
            elapsedLabel: '1:23',
            remainingLabel: '−2:45',
            shown: true,
            focused: false,
          ),
        ),
      );
      final root = t.getRect(find.byKey(_kProgress));
      expect(root.height, closeTo(44, 0.01));
      expect(root.bottom, closeTo(600, 0.01));

      final line = t.getRect(find.byKey(_kLine));
      expect(line.height, closeTo(3, 0.01));
      expect(line.bottom, closeTo(600, 0.01));

      final elapsed = t.getRect(find.byKey(_kElapsed));
      final remaining = t.getRect(find.byKey(_kRemaining));
      expect(elapsed.left, closeTo(16, 0.01));
      expect(remaining.right, closeTo(800 - 16, 0.01));
      // Labels sit above the line with a 6 px gap.
      expect(elapsed.bottom, closeTo(line.top - 6, 0.01));
      expect(remaining.bottom, closeTo(line.top - 6, 0.01));
      expect(elapsed.bottom, lessThanOrEqualTo(line.top));
      expect(remaining.bottom, lessThanOrEqualTo(line.top));

      final elapsedText = t.widget<Text>(find.byKey(_kElapsed));
      final remainingText = t.widget<Text>(find.byKey(_kRemaining));
      expect(elapsedText.data, '1:23');
      expect(remainingText.data, '−2:45');
      expect(remainingText.data!.codeUnitAt(0), 0x2212);
      final st = elapsedText.style!;
      expect(st.fontSize, 16);
      expect(st.fontWeight, FontWeight.w700);
      expect(st.fontFeatures!.any((f) => f.feature == 'tnum'), isTrue);
      expect(_alpha(st.color!), closeTo(0.62, 0.001));
      expect(_alpha(remainingText.style!.color!), closeTo(0.62, 0.001));
    });

    testWidgets('focused: line grows 3 → 7 px over 150 ms (even with platform '
        'animations disabled), thumb sits >= 4 px above the bottom edge, '
        'labels turn white', (t) async {
      _disablePlatformAnimations(t);
      await t.pumpWidget(
        _bottomStage(
          const NpProgressLine(
            progress: 0.5,
            elapsedLabel: '1:23',
            remainingLabel: '−2:45',
            shown: true,
            focused: false,
          ),
        ),
      );
      expect(t.getRect(find.byKey(_kLine)).height, closeTo(3, 0.01));

      await t.pumpWidget(
        _bottomStage(
          const NpProgressLine(
            progress: 0.5,
            elapsedLabel: '1:23',
            remainingLabel: '−2:45',
            shown: true,
            focused: true,
          ),
        ),
      );
      await t.pump(const Duration(milliseconds: 60));
      final mid = t.getRect(find.byKey(_kLine)).height;
      // Preserve behaviour: at 60/150 ms the line is only part-way grown
      // (easeOutCubic ≈ 0.78 → ~6.1 px). Without preserve it would be 7.
      expect(mid, greaterThan(3.2));
      expect(mid, lessThan(6.95));

      await t.pump(const Duration(milliseconds: 100));
      await t.pump();

      final line = t.getRect(find.byKey(_kLine));
      expect(line.height, closeTo(7, 0.01));
      expect(line.bottom, closeTo(600 - 10, 0.01));

      final thumb = t.getRect(find.byKey(_kThumb));
      expect(thumb.width, closeTo(14, 0.01));
      expect(thumb.height, closeTo(14, 0.01));
      // Centred on the playhead.
      expect(thumb.center.dx, closeTo(0.5 * 800, 0.01));
      expect(thumb.center.dy, closeTo(line.center.dy, 0.01));
      // Not clipped by the screen bottom: at least 4 px clear.
      expect(thumb.bottom, lessThanOrEqualTo(600 - 4 + 0.01));
      expect(thumb.top, greaterThanOrEqualTo(0));

      final lineDecos = t
          .widgetList<DecoratedBox>(
            find.descendant(of: find.byKey(_kLine), matching: find.byType(DecoratedBox)),
          )
          .toList();
      expect(
        _alpha((lineDecos[0].decoration as BoxDecoration).color!),
        closeTo(0.30, 0.001),
      );
      expect(
        _alpha((lineDecos[1].decoration as BoxDecoration).color!),
        closeTo(0.96, 0.001),
      );

      final elapsed = t.getRect(find.byKey(_kElapsed));
      final remaining = t.getRect(find.byKey(_kRemaining));
      expect(elapsed.bottom, closeTo(line.top - 6, 0.01));
      expect(remaining.bottom, closeTo(line.top - 6, 0.01));
      expect(_alpha(t.widget<Text>(find.byKey(_kElapsed)).style!.color!), 1.0);
      expect(_alpha(t.widget<Text>(find.byKey(_kRemaining)).style!.color!), 1.0);
    });

    testWidgets('focused thumb stays horizontally inside the line at the ends',
        (t) async {
      await t.pumpWidget(
        _bottomStage(
          const NpProgressLine(
            progress: 1.0,
            elapsedLabel: '3:00',
            remainingLabel: '−0:00',
            shown: true,
            focused: true,
          ),
        ),
      );
      await t.pump();
      final thumb = t.getRect(find.byKey(_kThumb));
      expect(thumb.left, greaterThanOrEqualTo(0));
      expect(thumb.right, lessThanOrEqualTo(800 + 0.01));
      expect(thumb.right, closeTo(800, 0.01));
    });

    testWidgets('under reduceMotion the focus growth still animates over '
        '150 ms (TV default)', (t) async {
      debugSetReduceMotionPref(kReduceMotionOn);
      _disablePlatformAnimations(t);
      const base = NpProgressLine(
        progress: 0.5,
        elapsedLabel: '1:23',
        remainingLabel: '−2:45',
        shown: true,
        focused: false,
      );
      await t.pumpWidget(_bottomStage(base));
      expect(t.getRect(find.byKey(_kLine)).height, closeTo(3, 0.01));
      await t.pumpWidget(
        _bottomStage(
          const NpProgressLine(
            progress: 0.5,
            elapsedLabel: '1:23',
            remainingLabel: '−2:45',
            shown: true,
            focused: true,
          ),
        ),
      );
      await t.pump(const Duration(milliseconds: 60));
      final mid = t.getRect(find.byKey(_kLine)).height;
      expect(mid, greaterThan(3.2));
      expect(mid, lessThan(6.95));
      await t.pump(const Duration(milliseconds: 100));
      await t.pump();
      expect(t.getRect(find.byKey(_kLine)).height, closeTo(7, 0.01));
      expect(find.byKey(_kThumb), findsOneWidget);
    });

    testWidgets('tap on the bottom strip reports the fraction along the full '
        'width', (t) async {
      final fractions = <double>[];
      final previews = <double?>[];
      await t.pumpWidget(
        _bottomStage(
          NpProgressLine(
            progress: 0.3,
            elapsedLabel: '0:10',
            remainingLabel: '−0:20',
            shown: true,
            focused: false,
            onSeekFraction: fractions.add,
            onSeekPreview: previews.add,
          ),
        ),
      );
      // Tap near the top of the 44 px strip (above the labels) — the whole
      // strip is the target.
      await t.tapAt(const Offset(200, 560));
      expect(fractions, hasLength(1));
      expect(fractions.single, closeTo(0.25, 0.002));
      expect(previews, hasLength(2));
      expect(previews[0], closeTo(0.25, 0.002));
      expect(previews[1], isNull);

      fractions.clear();
      previews.clear();
      await t.tapAt(const Offset(600, 595));
      expect(fractions.single, closeTo(0.75, 0.002));
    });

    testWidgets('drag previews live and reports the release fraction once',
        (t) async {
      final fractions = <double>[];
      final previews = <double?>[];
      await t.pumpWidget(
        _bottomStage(
          NpProgressLine(
            progress: 0.3,
            elapsedLabel: '0:10',
            remainingLabel: '−0:20',
            shown: true,
            focused: false,
            onSeekFraction: fractions.add,
            onSeekPreview: previews.add,
          ),
        ),
      );
      final g = await t.startGesture(const Offset(160, 590));
      await t.pump();
      await g.moveBy(const Offset(200, 0));
      await t.pump();
      await g.moveBy(const Offset(200, 0));
      await t.pump();
      expect(fractions, isEmpty);
      expect(previews, isNotEmpty);
      expect(previews.last, closeTo(560 / 800, 0.002));

      await g.up();
      await t.pump();
      expect(fractions, hasLength(1));
      expect(fractions.single, closeTo(560 / 800, 0.01));
      expect(previews.last, isNull);
    });

    testWidgets('not shown: no tap target, no seek callbacks', (t) async {
      final fractions = <double>[];
      await t.pumpWidget(
        _bottomStage(
          NpProgressLine(
            progress: 0.3,
            elapsedLabel: '0:10',
            remainingLabel: '−0:20',
            shown: false,
            focused: false,
            onSeekFraction: fractions.add,
          ),
        ),
      );
      await t.tapAt(const Offset(400, 595));
      expect(fractions, isEmpty);
    });
  });

  group('NpChromeFade', () {
    testWidgets('keeps the child in the tree and fades in 280 ms / out 360 ms '
        'even with platform animations disabled', (t) async {
      _disablePlatformAnimations(t);
      Widget stage(bool visible, {double slide = 20}) => Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: NpChromeFade(
            visible: visible,
            slide: slide,
            child: const SizedBox(width: 100, height: 40, child: Text('chrome')),
          ),
        ),
      );

      Opacity opacity() => t.widget<Opacity>(
        find.descendant(of: find.byType(NpChromeFade), matching: find.byType(Opacity)),
      );
      Transform transform() => t.widget<Transform>(
        find.descendant(of: find.byType(NpChromeFade), matching: find.byType(Transform)),
      );

      await t.pumpWidget(stage(false));
      expect(find.text('chrome'), findsOneWidget);
      expect(opacity().opacity, 0);
      expect(transform().transform.getTranslation().y, closeTo(20, 0.01));

      // Enter: 280 ms.
      await t.pumpWidget(stage(true));
      await t.pump(const Duration(milliseconds: 140));
      final midIn = opacity().opacity;
      expect(midIn, greaterThan(0.2));
      expect(midIn, lessThan(0.99));
      expect(transform().transform.getTranslation().y, greaterThan(0));
      await t.pump(const Duration(milliseconds: 140));
      expect(opacity().opacity, closeTo(1, 0.001));
      expect(transform().transform.getTranslation().y, closeTo(0, 0.01));

      // Exit: 360 ms — still partly visible at 300 ms.
      await t.pumpWidget(stage(false));
      await t.pump(const Duration(milliseconds: 100));
      final midOut = opacity().opacity;
      expect(midOut, greaterThan(0.01));
      expect(midOut, lessThan(0.99));
      await t.pump(const Duration(milliseconds: 200));
      expect(opacity().opacity, greaterThan(0.0001));
      await t.pump(const Duration(milliseconds: 60));
      expect(opacity().opacity, closeTo(0, 0.0001));
      // Child is still mounted while hidden.
      expect(find.text('chrome'), findsOneWidget);
    });

    testWidgets('still animates under reduceMotion with platform animations '
        'disabled (TV default)', (t) async {
      debugSetReduceMotionPref(kReduceMotionOn);
      _disablePlatformAnimations(t);
      Widget stage(bool visible) => Directionality(
        textDirection: TextDirection.ltr,
        child: NpChromeFade(visible: visible, child: const Text('chrome')),
      );
      Opacity opacity() => t.widget<Opacity>(
        find.descendant(of: find.byType(NpChromeFade), matching: find.byType(Opacity)),
      );
      await t.pumpWidget(stage(false));
      expect(opacity().opacity, 0);

      await t.pumpWidget(stage(true));
      await t.pump();
      expect(opacity().opacity, closeTo(0, 0.001));
      expect(t.binding.transientCallbackCount, 1);
      await t.pump(const Duration(milliseconds: 140));
      expect(opacity().opacity, greaterThan(0.0));
      expect(opacity().opacity, lessThan(1.0));
      await t.pump(const Duration(milliseconds: 141));
      await t.pump();
      expect(opacity().opacity, closeTo(1, 0.001));
      expect(t.binding.transientCallbackCount, 0);

      // Exit: 360 ms.
      await t.pumpWidget(stage(false));
      await t.pump(const Duration(milliseconds: 140));
      final midOut = opacity().opacity;
      expect(midOut, greaterThan(0.0));
      expect(midOut, lessThan(1.0));
      await t.pump(const Duration(milliseconds: 221));
      expect(opacity().opacity, closeTo(0, 0.001));
    });
  });

  group('NpControlButton', () {
    const kBtn = ValueKey('btn');

    testWidgets('unfocused: translucent fill + white glyph; active raises '
        'the fill to white α .22', (t) async {
      await t.pumpWidget(
        _centered(
          const NpControlButton(
            key: kBtn,
            icon: 'previous',
            size: 48,
            focused: false,
          ),
        ),
      );
      expect(_alpha(_fillOf(t, find.byKey(kBtn))), closeTo(0.14, 0.001));
      expect(_scaleOf(t, find.byKey(kBtn)), closeTo(1.0, 1e-6));
      final ico = t.widget<Ico>(
        find.descendant(of: find.byKey(kBtn), matching: find.byType(Ico)),
      );
      expect(ico.color, white);
      expect(ico.size, closeTo(48 * 0.52, 0.01));

      await t.pumpWidget(
        _centered(
          const NpControlButton(
            key: kBtn,
            icon: 'shuffle',
            size: 48,
            focused: false,
            active: true,
          ),
        ),
      );
      expect(_alpha(_fillOf(t, find.byKey(kBtn))), closeTo(0.22, 0.001));
    });

    testWidgets('focused: solid white fill, dark glyph, 1.07 scale over 140 ms '
        '(preserve on TV)', (t) async {
      debugSetReduceMotionPref(kReduceMotionOn);
      _disablePlatformAnimations(t);
      Widget btn(bool focused) => _centered(
        NpControlButton(
          key: kBtn,
          icon: 'next',
          size: 48,
          focused: focused,
        ),
      );
      await t.pumpWidget(btn(false));
      await t.pumpWidget(btn(true));
      await t.pump(const Duration(milliseconds: 70));
      final mid = _scaleOf(t, find.byKey(kBtn));
      expect(mid, greaterThan(1.005));
      expect(mid, lessThan(1.065));

      await t.pump(const Duration(milliseconds: 80));
      await t.pump();
      expect(_scaleOf(t, find.byKey(kBtn)), closeTo(1.07, 1e-3));
      expect(_fillOf(t, find.byKey(kBtn)), white);
      final ico = t.widget<Ico>(
        find.descendant(of: find.byKey(kBtn), matching: find.byType(Ico)),
      );
      expect(ico.color, const Color(0xFF141416));
    });

    testWidgets('press scales to 0.972 over 80 ms and fires onTap', (t) async {
      debugSetReduceMotionPref(kReduceMotionOn);
      _disablePlatformAnimations(t);
      var taps = 0;
      await t.pumpWidget(
        _centered(
          NpControlButton(
            key: kBtn,
            icon: 'play',
            size: 48,
            focused: false,
            onTap: () => taps++,
          ),
        ),
      );
      final g = await t.startGesture(t.getCenter(find.byKey(kBtn)));
      await t.pump();
      await t.pump(const Duration(milliseconds: 40));
      final midPress = _scaleOf(t, find.byKey(kBtn));
      expect(midPress, lessThan(1.0));
      expect(midPress, greaterThan(0.972));
      await t.pump(const Duration(milliseconds: 40));
      await t.pump();
      expect(_scaleOf(t, find.byKey(kBtn)), closeTo(0.972, 1e-3));
      expect(taps, 0);
      await g.up();
      await t.pump();
      await t.pump(const Duration(milliseconds: 80));
      await t.pump();
      expect(taps, 1);
      expect(_scaleOf(t, find.byKey(kBtn)), closeTo(1.0, 1e-3));
    });

    testWidgets('primary enlarges the glyph; label replaces the icon; active + '
        'focused shows the accent dot; badge is overlaid', (t) async {
      await t.pumpWidget(
        _centered(
          const NpControlButton(
            key: kBtn,
            icon: 'play',
            size: 48,
            focused: false,
            primary: true,
          ),
        ),
      );
      final primaryIco = t.widget<Ico>(
        find.descendant(of: find.byKey(kBtn), matching: find.byType(Ico)),
      );
      expect(primaryIco.size, greaterThan(48 * 0.52));

      await t.pumpWidget(
        _centered(
          const NpControlButton(
            key: kBtn,
            icon: '',
            size: 48,
            focused: true,
            active: true,
            label: '译',
            badge: SizedBox(key: ValueKey('my-badge'), width: 6, height: 6),
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 160));
      await t.pump();
      expect(find.byKey(const ValueKey('my-badge')), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(kBtn), matching: find.byType(Ico)),
        findsNothing,
      );
      expect(find.text('译'), findsOneWidget);
      expect(find.byKey(const ValueKey('np-control-active-dot')), findsOneWidget);
      expect(_fillOf(t, find.byKey(kBtn)), white);
    });
  });

  group('NpBandIndicator', () {
    NpBandPainter painterOf(WidgetTester t) =>
        t
                .widget<CustomPaint>(
                  find.descendant(
                    of: find.byType(NpBandIndicator),
                    matching: find.byType(CustomPaint),
                  ),
                )
                .painter!
            as NpBandPainter;

    testWidgets('animates on a ticker while playing, decays and stops when '
        'paused', (t) async {
      await t.pumpWidget(_centered(const NpBandIndicator(playing: true)));
      final size = t.getSize(find.byType(NpBandIndicator));
      expect(size, const Size(16, 16));
      await t.pump(const Duration(milliseconds: 250));
      expect(t.binding.transientCallbackCount, 1);
      final painter = painterOf(t);
      expect(painter.levels.any((v) => v > 0.05), isTrue);
      expect(painter.levels.every((v) => v >= 0 && v <= 1), isTrue);

      await t.pumpWidget(_centered(const NpBandIndicator(playing: false)));
      // Within 180 ms the bars have shrunk to the three rest dots and the
      // ticker has stopped.
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 40));
      }
      expect(painter.levels, npBandStaticLevels(playing: false));
      expect(painter.levels, [0.0, 0.0, 0.0]);
      expect(t.binding.transientCallbackCount, 0);
      expect(t.binding.hasScheduledFrame, isFalse);
      await t.pumpAndSettle();
    });

    testWidgets('reduceMotion: still moves while playing by cycling three '
        'arrangements (no ticker), three dots when paused', (t) async {
      debugSetReduceMotionPref(kReduceMotionOn);
      expect(npBandArrangements.length, 3);
      // The three arrangements are distinct shapes.
      expect(npBandArrangements.toSet().length, 3);
      for (final a in npBandArrangements) {
        expect(a.length, 3);
        expect(a.every((v) => v >= 0 && v <= 1), isTrue);
      }
      await t.pumpWidget(_centered(const NpBandIndicator(playing: true)));
      await t.pump(const Duration(milliseconds: 10));
      final seen = <String>[];
      void record() {
        final k = painterOf(t).levels.join(',');
        if (seen.isEmpty || seen.last != k) seen.add(k);
      }

      record();
      expect(painterOf(t).levels, npBandArrangements[0]);
      expect(npBandStaticLevels(playing: true), npBandArrangements[0]);
      // No ticker runs under reduceMotion...
      expect(t.binding.transientCallbackCount, 0);
      // ...but over a few periods the timer steps through all three shapes.
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 100));
        record();
        expect(t.binding.transientCallbackCount, 0);
      }
      expect(seen.length, greaterThanOrEqualTo(3));
      expect(seen.toSet(), {
        for (final a in npBandArrangements) a.join(','),
      });

      await t.pumpWidget(_centered(const NpBandIndicator(playing: false)));
      await t.pump();
      expect(t.binding.transientCallbackCount, 0);
      expect(painterOf(t).levels, npBandStaticLevels(playing: false));
      expect(npBandStaticLevels(playing: false), [0.0, 0.0, 0.0]);
      // Paused: the cycle timer stops; the bars stay on the three dots.
      await t.pump(const Duration(seconds: 2));
      expect(painterOf(t).levels, [0.0, 0.0, 0.0]);
      expect(t.binding.transientCallbackCount, 0);
      await t.pumpAndSettle();
    });

    testWidgets('starts paused: no ticker at all', (t) async {
      await t.pumpWidget(_centered(const NpBandIndicator(playing: false)));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.binding.transientCallbackCount, 0);
      expect(painterOf(t).levels, npBandStaticLevels(playing: false));
    });

    testWidgets('synthetic mix is bounded 0..1 and differs between bars',
        (t) async {
      for (final ms in [0.0, 250.0, 700.0, 1400.0, 12345.0]) {
        final a = npBandSyntheticLevel(0, ms);
        final b = npBandSyntheticLevel(1, ms);
        final c = npBandSyntheticLevel(2, ms);
        for (final v in [a, b, c]) {
          expect(v, inInclusiveRange(0.0, 1.0));
        }
        expect(a == b && b == c, isFalse);
      }
    });
  });
}
