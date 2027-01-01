// NpCoverArt: radius clamp, play/pause scale (preserved with animations
// disabled), 360 ms track crossfade — both still animate on TV under
// reduceMotion with platform animations disabled.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/motion.dart';
import 'package:yesplaymusic/tv/np/np_cover.dart';
import 'package:yesplaymusic/ui/icons.dart' show Cover;

Widget _host(Widget child) => Directionality(
  textDirection: TextDirection.ltr,
  child: Center(child: child),
);

NpCoverArt _art(
  String id, {
  double size = 268,
  double scale = 1.0,
  double radiusFactor = 0.055,
  bool shadow = true,
  VoidCallback? onTap,
}) => NpCoverArt(
  coverId: id,
  size: size,
  scale: scale,
  radiusFactor: radiusFactor,
  shadow: shadow,
  onTap: onTap,
);

/// Current rendered scale of the artwork's Transform.
double _renderedScale(WidgetTester t) {
  final transform = t.widget<Transform>(
    find
        .ancestor(
          of: find.byType(Cover).first,
          matching: find.byType(Transform),
        )
        .first,
  );
  // Axis 0 of the scale matrix (getMaxScaleOnAxis would be 1.0 from z).
  return transform.transform.storage[0];
}

/// Radius passed to the Cover inside layer [i]'s ClipRSuperellipse.
double _coverRadius(WidgetTester t) {
  final cover = t.widget<Cover>(find.byType(Cover).first);
  return cover.r;
}

void main() {
  tearDown(() {
    debugSetReduceMotionPref(kReduceMotionAuto);
  });

  group('radius', () {
    test('size * radiusFactor clamped to 10..24', () {
      expect(npCoverRadius(268, 0.06), closeTo(16.08, 1e-9));
      expect(npCoverRadius(268, 0.055), closeTo(14.74, 1e-9));
      // Below the floor.
      expect(npCoverRadius(100, 0.06), 10.0);
      expect(npCoverRadius(0, 0.06), 10.0);
      // Above the ceiling.
      expect(npCoverRadius(1000, 0.06), 24.0);
      expect(npCoverRadius(268, 1.0), 24.0);
    });

    testWidgets('applied to the cover: size*0.06 clamped', (t) async {
      await t.pumpWidget(_host(_art('a', size: 268, radiusFactor: 0.06)));
      expect(_coverRadius(t), closeTo(16.08, 1e-9));
      await t.pumpWidget(_host(_art('a', size: 100, radiusFactor: 0.06)));
      expect(_coverRadius(t), 10.0);
      await t.pumpWidget(_host(_art('a', size: 900, radiusFactor: 0.06)));
      expect(_coverRadius(t), 24.0);
    });

    testWidgets('default radiusFactor 0.055 gives ~15 px at 268', (t) async {
      await t.pumpWidget(_host(_art('a', size: 268)));
      expect(_coverRadius(t), closeTo(268 * 0.055, 1e-9));
    });
  });

  group('scale', () {
    testWidgets(
      'animates from 1.0 to 0.91 over 300 ms easeOut decelerate curve',
      (t) async {
        await t.pumpWidget(_host(_art('a', scale: 1.0)));
        expect(_renderedScale(t), closeTo(1.0, 1e-6));

        await t.pumpWidget(_host(_art('a', scale: 0.91)));
        await t.pump(); // start the ticker
        expect(_renderedScale(t), closeTo(1.0, 1e-3));

        await t.pump(const Duration(milliseconds: 150));
        final mid = _renderedScale(t);
        expect(mid, lessThan(1.0));
        expect(mid, greaterThan(0.91));
        // 1 - (1 - 0.5)^2.4 ≈ 0.81 → 1.0 - 0.09 * 0.81 ≈ 0.927.
        expect(mid, closeTo(0.927, 0.002));

        await t.pump(const Duration(milliseconds: 150));
        expect(_renderedScale(t), closeTo(0.91, 1e-6));
      },
    );

    testWidgets('still animates when the system disables animations', (
      t,
    ) async {
      t.binding.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        t.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );

      await t.pumpWidget(_host(_art('a', scale: 1.0)));
      await t.pumpWidget(_host(_art('a', scale: 0.91)));
      await t.pump();
      expect(_renderedScale(t), closeTo(1.0, 1e-3));

      await t.pump(const Duration(milliseconds: 150));
      final mid = _renderedScale(t);
      expect(mid, greaterThan(0.91));
      expect(mid, lessThan(1.0));

      await t.pump(const Duration(milliseconds: 150));
      expect(_renderedScale(t), closeTo(0.91, 1e-6));
    });

    testWidgets('round trip 0.91 → 1.0 animates from the current value', (
      t,
    ) async {
      await t.pumpWidget(_host(_art('a', scale: 0.91)));
      expect(_renderedScale(t), closeTo(0.91, 1e-6));
      await t.pumpWidget(_host(_art('a', scale: 1.0)));
      await t.pump();
      expect(_renderedScale(t), closeTo(0.91, 1e-3));
      await t.pump(const Duration(milliseconds: 150));
      expect(_renderedScale(t), greaterThan(0.91));
      expect(_renderedScale(t), lessThan(1.0));
      await t.pump(const Duration(milliseconds: 150));
      expect(_renderedScale(t), closeTo(1.0, 1e-6));
    });
  });

  group('crossfade', () {
    testWidgets('same coverId keeps a single layer', (t) async {
      await t.pumpWidget(_host(_art('a')));
      expect(find.byType(Cover), findsOneWidget);
      expect(find.byKey(const ValueKey('np-cover-layer-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-cover-layer-1')), findsNothing);

      await t.pumpWidget(_host(_art('a', scale: 0.95)));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byType(Cover), findsOneWidget);
      expect(find.byKey(const ValueKey('np-cover-layer-1')), findsNothing);
    });

    testWidgets(
      'new coverId keeps 2 layers during the 360 ms crossfade, then new only',
      (t) async {
        t.binding.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          t.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );

        await t.pumpWidget(_host(_art('a')));
        expect(find.byType(Cover), findsOneWidget);
        expect(t.widget<Cover>(find.byType(Cover)).id, 'a');

        await t.pumpWidget(_host(_art('b')));
        await t.pump();
        expect(find.byType(Cover), findsNWidgets(2));
        expect(find.byKey(const ValueKey('np-cover-layer-0')), findsOneWidget);
        expect(find.byKey(const ValueKey('np-cover-layer-1')), findsOneWidget);
        // Previous stays underneath, new fades in over it.
        final covers0 = t
            .widgetList<Cover>(
              find.descendant(
                of: find.byKey(const ValueKey('np-cover-layer-0')),
                matching: find.byType(Cover),
              ),
            )
            .toList();
        final covers1 = t
            .widgetList<Cover>(
              find.descendant(
                of: find.byKey(const ValueKey('np-cover-layer-1')),
                matching: find.byType(Cover),
              ),
            )
            .toList();
        expect(covers0.single.id, 'a');
        expect(covers1.single.id, 'b');

        // Mid-fade: the incoming layer is partially transparent.
        await t.pump(const Duration(milliseconds: 180));
        final fade = t.widget<FadeTransition>(
          find
              .ancestor(
                of: find.descendant(
                  of: find.byKey(const ValueKey('np-cover-layer-1')),
                  matching: find.byType(Cover),
                ),
                matching: find.byType(FadeTransition),
              )
              .first,
        );
        expect(fade.opacity.value, greaterThan(0.0));
        expect(fade.opacity.value, lessThan(1.0));
        expect(find.byType(Cover), findsNWidgets(2));

        // Still two layers just before the 360 ms mark (proves the
        // crossfade is not collapsed by disabled animations).
        await t.pump(const Duration(milliseconds: 170));
        expect(find.byType(Cover), findsNWidgets(2));

        // Crossfade completes: previous layer is dropped, new cover remains.
        await t.pump(const Duration(milliseconds: 20));
        await t.pump();
        expect(find.byType(Cover), findsOneWidget);
        expect(t.widget<Cover>(find.byType(Cover)).id, 'b');
        expect(find.byKey(const ValueKey('np-cover-layer-0')), findsOneWidget);
        expect(find.byKey(const ValueKey('np-cover-layer-1')), findsNothing);
        expect(_renderedScale(t), closeTo(1.0, 1e-6));
      },
    );

    testWidgets('fade curve is easeOutCubic over 360 ms', (t) async {
      await t.pumpWidget(_host(_art('a')));
      await t.pumpWidget(_host(_art('b')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 90)); // t = 0.25
      final fade = t.widget<FadeTransition>(find.byType(FadeTransition).first);
      // easeOutCubic(0.25) = 1 - 0.75^3 = 0.578125 (one frame of slack).
      // Linear would be ~0.26, so this distinguishes the easing curve.
      expect(fade.opacity.value, greaterThan(0.55));
      expect(fade.opacity.value, lessThan(0.70));
    });
  });

  group('reduceMotion', () {
    testWidgets('scale and crossfade still animate under reduceMotion with '
        'platform animations disabled (TV default)', (t) async {
      setReduceMotionPref(kReduceMotionOn);
      addTearDown(() => setReduceMotionPref(kReduceMotionAuto));
      t.binding.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        t.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );

      await t.pumpWidget(_host(_art('a', scale: 1.0)));
      expect(find.byType(Cover), findsOneWidget);
      expect(_renderedScale(t), closeTo(1.0, 1e-6));

      await t.pumpWidget(_host(_art('b', scale: 0.91)));
      await t.pump();
      expect(find.byType(Cover), findsNWidgets(2));
      expect(_renderedScale(t), closeTo(1.0, 1e-3));

      await t.pump(const Duration(milliseconds: 150));
      final mid = _renderedScale(t);
      expect(mid, greaterThan(0.91));
      expect(mid, lessThan(1.0));
      final fade = t.widget<FadeTransition>(find.byType(FadeTransition).first);
      expect(fade.opacity.value, greaterThan(0.0));
      expect(fade.opacity.value, lessThan(1.0));

      await t.pump(const Duration(milliseconds: 150));
      expect(_renderedScale(t), closeTo(0.91, 1e-6));
      // 360 ms crossfade: still two layers at 300 ms.
      expect(find.byType(Cover), findsNWidgets(2));

      await t.pump(const Duration(milliseconds: 60));
      await t.pump(const Duration(milliseconds: 1));
      await t.pump();
      expect(find.byType(Cover), findsOneWidget);
      expect(t.widget<Cover>(find.byType(Cover)).id, 'b');
    });

    testWidgets('motion pref on → off keeps animating', (t) async {
      setReduceMotionPref(kReduceMotionOn);
      await t.pumpWidget(_host(_art('a', scale: 1.0)));
      await t.pumpWidget(_host(_art('b', scale: 0.91)));
      await t.pump();
      expect(find.byType(Cover), findsNWidgets(2));
      await t.pump(const Duration(milliseconds: 400));
      await t.pump();
      expect(find.byType(Cover), findsOneWidget);

      setReduceMotionPref(kReduceMotionAuto);
      await t.pumpWidget(_host(_art('c', scale: 1.0)));
      await t.pump();
      expect(find.byType(Cover), findsNWidgets(2));
      await t.pump(const Duration(milliseconds: 150));
      expect(_renderedScale(t), lessThan(1.0));
      expect(_renderedScale(t), greaterThan(0.91));
      await t.pump(const Duration(milliseconds: 400));
      await t.pump();
      expect(find.byType(Cover), findsOneWidget);
      expect(t.widget<Cover>(find.byType(Cover)).id, 'c');
    });
  });

  group('chrome', () {
    testWidgets('root + layer keys, shadow toggle, tap callback', (t) async {
      var taps = 0;
      await t.pumpWidget(_host(_art('a', onTap: () => taps++)));
      expect(find.byKey(const ValueKey('np-cover')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-cover-layer-0')), findsOneWidget);
      final box = t.getSize(find.byKey(const ValueKey('np-cover')));
      expect(box, const Size(268, 268));

      // Drop shadow is a BoxDecoration on a DecoratedBox outside the cover clip.
      final shadows = t
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .map((d) => d.decoration)
          .whereType<BoxDecoration>()
          .expand((d) => d.boxShadow ?? const <BoxShadow>[])
          .toList();
      expect(shadows, hasLength(1));
      expect(shadows.single.blurRadius, closeTo(268 * 0.08, 1e-9));
      expect(shadows.single.offset, Offset(0, 268 * 0.035));

      await t.tap(find.byKey(const ValueKey('np-cover')));
      expect(taps, 1);
    });

    testWidgets('shadow: false removes the drop shadow', (t) async {
      await t.pumpWidget(_host(_art('a', shadow: false)));
      final shadows = t
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .map((d) => d.decoration)
          .whereType<BoxDecoration>()
          .expand((d) => d.boxShadow ?? const <BoxShadow>[])
          .toList();
      expect(shadows, isEmpty);
    });

    testWidgets('no BackdropFilter / live blur', (t) async {
      await t.pumpWidget(_host(_art('a')));
      expect(find.byType(BackdropFilter), findsNothing);
    });
  });
}
