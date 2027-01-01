import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/motion.dart';
import 'package:yesplaymusic/tv.dart' as tv;
import 'package:yesplaymusic/ui/glass.dart';
import 'package:yesplaymusic/ui/misc.dart';

void main() {
  tearDown(() {
    debugSetReduceMotionPref(kReduceMotionAuto);
    tv.tvLayout = false;
  });

  group('reduceMotion helpers', () {
    test('auto follows tvLayout', () {
      debugSetReduceMotionPref(kReduceMotionAuto);
      tv.tvLayout = false;
      expect(reduceMotion, isFalse);
      expect(
        motion(const Duration(milliseconds: 300)),
        const Duration(milliseconds: 300),
      );
      expect(motionMs(120), const Duration(milliseconds: 120));
      expect(motionCurve(Curves.easeOut), Curves.easeOut);

      tv.tvLayout = true;
      expect(reduceMotion, isTrue);
      expect(motionEnabled, isFalse);
      expect(motion(const Duration(milliseconds: 300)), Duration.zero);
      expect(motionMs(120), Duration.zero);
      expect(motionCurve(Curves.easeOut), Curves.linear);
      expect(motionShadows(const [BoxShadow()]), isNull);
    });

    test('explicit preference overrides tvLayout', () {
      tv.tvLayout = false;
      debugSetReduceMotionPref(kReduceMotionOn);
      expect(reduceMotion, isTrue);
      tv.tvLayout = true;
      debugSetReduceMotionPref(kReduceMotionOff);
      expect(reduceMotion, isFalse);
    });

    test('normalize falls back to auto for unknown values', () {
      expect(normalizeReduceMotionPref(null), kReduceMotionAuto);
      expect(normalizeReduceMotionPref('bogus'), kReduceMotionAuto);
      expect(normalizeReduceMotionPref('on'), kReduceMotionOn);
      expect(normalizeReduceMotionPref('off'), kReduceMotionOff);
    });
  });

  group('widgets honor reduceMotion', () {
    Widget host(Widget child) =>
        Directionality(textDirection: TextDirection.ltr, child: child);

    testWidgets('GlassPanel drops the backdrop blur', (tester) async {
      tv.tvLayout = true;
      await tester.pumpWidget(
        host(const GlassPanel(child: SizedBox(width: 10, height: 10))),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(DecoratedBox), findsOneWidget);
    });

    testWidgets('GlassSheet drops the backdrop blur', (tester) async {
      tv.tvLayout = true;
      await tester.pumpWidget(
        host(const GlassSheet(child: SizedBox(width: 10, height: 10))),
      );
      expect(find.byType(BackdropFilter), findsNothing);

      tv.tvLayout = false;
      await tester.pumpWidget(
        host(const GlassSheet(child: SizedBox(width: 10, height: 10))),
      );
      expect(find.byType(BackdropFilter), findsOneWidget);
    });

    testWidgets('FadeIn renders its child without an entrance tween', (
      tester,
    ) async {
      tv.tvLayout = true;
      await tester.pumpWidget(host(const FadeIn(child: Text('row'))));
      expect(find.byType(TweenAnimationBuilder<double>), findsNothing);
      expect(find.text('row'), findsOneWidget);

      tv.tvLayout = false;
      await tester.pumpWidget(host(const FadeIn(child: Text('row'))));
      expect(find.byType(TweenAnimationBuilder<double>), findsOneWidget);
    });

    testWidgets('Spinner does not schedule frames', (tester) async {
      tv.tvLayout = true;
      await tester.pumpWidget(
        host(const Center(child: Spinner(delay: Duration.zero))),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  });
}
