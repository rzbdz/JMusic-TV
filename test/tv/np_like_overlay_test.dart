// NpLikeOverlay: pure full-screen long-press like mask (scrim + frosted lens +
// floating NpHeartPainter). Covers structure, BackdropFilter placement, lens
// diameter, appear gating (opacity/scale/scrim), painter forwarding for liking
// vs unliking, pass-through of inputs and the no-ticker contract.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/tv/np/np_heart.dart';
import 'package:yesplaymusic/tv/np/np_like_overlay.dart';

const double _w = 1280;
const double _h = 720;

/// Colourful striped background so a blur would be visible (and to verify the
/// overlay lets taps through to the page below).
class _StripesPainter extends CustomPainter {
  const _StripesPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const colors = [
      Color(0xFFE53935),
      Color(0xFF43A047),
      Color(0xFF1E88E5),
      Color(0xFFFFB300),
    ];
    final stripe = size.width / 16;
    for (var i = 0; i < 16; i++) {
      canvas.drawRect(
        Rect.fromLTWH(i * stripe, 0, stripe + 1, size.height),
        Paint()..color = colors[i % colors.length],
      );
    }
  }

  @override
  bool shouldRepaint(covariant _StripesPainter oldDelegate) => false;
}

Widget _host({
  required double appear,
  required double progress,
  required bool liked,
  required double burst,
  bool grey = false,
  VoidCallback? onBackgroundTap,
}) {
  return Directionality(
    textDirection: TextDirection.ltr,
    child: Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            key: const ValueKey('page-bg'),
            behavior: HitTestBehavior.opaque,
            onTap: onBackgroundTap,
            child: const CustomPaint(painter: _StripesPainter()),
          ),
        ),
        NpLikeOverlay(
          appear: appear,
          progress: progress,
          liked: liked,
          burst: burst,
          grey: grey,
        ),
      ],
    ),
  );
}

Future<void> _setSurface(WidgetTester tester) async {
  tester.view.physicalSize = const Size(_w, _h);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

NpHeartPainter _heartPainter(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.byKey(const ValueKey('np-like-heart-paint')),
  );
  return paint.painter! as NpHeartPainter;
}

void main() {
  testWidgets('fills the stack: Positioned.fill + IgnorePointer, blur inside '
      'a ClipOval lens of 0.6 x height', (tester) async {
    await _setSurface(tester);
    await tester.pumpWidget(
      _host(appear: 1.0, progress: 0.4, liked: false, burst: 0.0),
    );

    // Overlay fills the whole 1280x720 stack.
    expect(
      tester.getSize(find.byType(NpLikeOverlay)),
      const Size(_w, _h),
    );
    // Root is a Positioned.fill.
    expect(
      find.descendant(
        of: find.byType(NpLikeOverlay),
        matching: find.byType(Positioned),
      ),
      findsWidgets,
    );
    // IgnorePointer wraps the content (so taps reach the page below).
    expect(
      find.descendant(
        of: find.byType(NpLikeOverlay),
        matching: find.byType(IgnorePointer),
      ),
      findsWidgets,
    );

    // Exactly one BackdropFilter, inside the ClipOval.
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(find.byType(ClipOval), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ClipOval),
        matching: find.byType(BackdropFilter),
      ),
      findsOneWidget,
    );
    final filter = tester
        .widget<BackdropFilter>(find.byType(BackdropFilter))
        .filter
        .toString();
    expect(filter, contains('blur'));
    expect(npLikeLensBlurSigma, 28);

    // Lens diameter ≈ 0.6 * height = 432 at 720.
    final lensSize = tester.getSize(find.byType(ClipOval));
    expect(lensSize.width, closeTo(_h * npLikeLensDiameterFactor, 0.01));
    expect(lensSize.height, closeTo(432, 0.01));
    expect(npLikeLensDiameterFactor, 0.6);
    expect(tester.getSize(find.byKey(const ValueKey('np-like-lens'))),
        const Size(432, 432));
    // Centred in the 1280x720 surface.
    final centre = tester.getCenter(find.byType(ClipOval));
    expect(centre.dx, closeTo(_w / 2, 0.5));
    expect(centre.dy, closeTo(_h / 2, 0.5));
  });

  testWidgets('diameter clamps to 260..460 on other screen heights',
      (tester) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _host(appear: 1.0, progress: 0.4, liked: false, burst: 0.0),
    );
    // 360 * 0.6 = 216 → clamped up to 260.
    expect(tester.getSize(find.byType(ClipOval)).width, closeTo(260, 0.01));

    tester.view.physicalSize = const Size(1600, 1200);
    await tester.pumpWidget(
      _host(appear: 1.0, progress: 0.4, liked: false, burst: 0.0),
    );
    // 1200 * 0.6 = 720 → clamped down to 460.
    expect(tester.getSize(find.byType(ClipOval)).width, closeTo(460, 0.01));
  });

  testWidgets('appear = 0 paints nothing visible (opacity 0, scrim alpha 0)',
      (tester) async {
    await _setSurface(tester);
    await tester.pumpWidget(
      _host(appear: 0.0, progress: 0.5, liked: false, burst: 0.0),
    );
    final opacity = tester.widget<Opacity>(
      find.byKey(const ValueKey('np-like-opacity')),
    );
    expect(opacity.opacity, 0.0);
    final scrim = tester.widget<ColoredBox>(
      find.byKey(const ValueKey('np-like-scrim')),
    );
    expect(scrim.color.a, 0.0);
    // Still the same tree (no structural flicker), no ticker running.
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('scrim alpha grows with appear and matches 0x59 at full appear',
      (tester) async {
    await _setSurface(tester);
    final alphas = <double>[];
    for (final a in [0.0, 0.25, 0.5, 0.75, 1.0]) {
      await tester.pumpWidget(
        _host(appear: a, progress: 0.5, liked: false, burst: 0.0),
      );
      final scrim = tester.widget<ColoredBox>(
        find.byKey(const ValueKey('np-like-scrim')),
      );
      alphas.add(scrim.color.a);
      final opacity = tester.widget<Opacity>(
        find.byKey(const ValueKey('np-like-opacity')),
      );
      expect(opacity.opacity, closeTo(a, 1e-9));
    }
    for (var i = 1; i < alphas.length; i++) {
      expect(alphas[i], greaterThan(alphas[i - 1]));
    }
    // 0x59 / 255 ≈ 0.349 at appear 1.
    expect(alphas.last, closeTo(0x59 / 255, 1e-6));
    expect(alphas[2], closeTo(0x59 / 255 * 0.5, 1e-6));
    // RGB stays black.
    final scrim = tester.widget<ColoredBox>(
      find.byKey(const ValueKey('np-like-scrim')),
    );
    expect(scrim.color.r, 0.0);
    expect(scrim.color.g, 0.0);
    expect(scrim.color.b, 0.0);
  });

  testWidgets('appear drives easeOutCubic scale 0.86 → 1.0', (tester) async {
    await _setSurface(tester);
    Future<double> scaleAt(double a) async {
      await tester.pumpWidget(
        _host(appear: a, progress: 0.5, liked: false, burst: 0.0),
      );
      final t = tester.widget<Transform>(
        find.byKey(const ValueKey('np-like-scale')),
      );
      // x/y scale entry (z stays 1.0, so getMaxScaleOnAxis would be 1).
      return t.transform.entry(0, 0);
    }

    expect(await scaleAt(0.0), closeTo(0.86, 1e-3));
    expect(await scaleAt(1.0), closeTo(1.0, 1e-3));
    final mid = await scaleAt(0.5);
    final expected = 0.86 + 0.14 * Curves.easeOutCubic.transform(0.5);
    expect(mid, closeTo(expected, 1e-3));
    expect(mid, greaterThan(0.86));
    expect(mid, lessThan(1.0));
    // easeOutCubic front-loads: more than halfway at appear = 0.5.
    expect(mid, greaterThan((0.86 + 1.0) / 2));
  });

  testWidgets('liking (liked=false): clockwise heart, trace/burst forwarded',
      (tester) async {
    await _setSurface(tester);
    await tester.pumpWidget(
      _host(appear: 1.0, progress: 0.42, liked: false, burst: 0.25),
    );
    final paint = tester.widget<CustomPaint>(
      find.byKey(const ValueKey('np-like-heart-paint')),
    );
    final painter = paint.painter! as NpHeartPainter;
    expect(painter.clockwise, isTrue);
    expect(painter.liked, isFalse);
    expect(painter.trace, 0.42);
    expect(painter.burst, 0.25);
    // Default (grey omitted) = the red liking look, flag false.
    expect(painter.grey, isFalse);
    // Big heart ≈ 200 logical (min(432 * 0.46, 200) = 198.72 at 720).
    expect(painter.size, closeTo(npLikeBigHeartSize, 2.0));
    expect(painter.size, closeTo(mathMin(432 * 0.46, npLikeBigHeartSize), 1e-6));
    expect(paint.size, Size.square(painter.size));
    // Centred in the screen.
    final c = tester.getCenter(
      find.byKey(const ValueKey('np-like-heart-paint')),
    );
    expect(c.dx, closeTo(_w / 2, 0.5));
    expect(c.dy, closeTo(_h / 2, 0.5));
  });

  testWidgets('unliking (liked=true): counter-clockwise heart, trace/burst '
      'forwarded', (tester) async {
    await _setSurface(tester);
    await tester.pumpWidget(
      _host(appear: 1.0, progress: 0.63, liked: true, burst: 0.0),
    );
    final painter = _heartPainter(tester);
    expect(painter.clockwise, isFalse);
    expect(painter.liked, isTrue);
    expect(painter.trace, 0.63);
    expect(painter.burst, 0.0);
    // Without the explicit `grey: true` flag the overlay keeps today's red look.
    expect(painter.grey, isFalse);
  });

  testWidgets('unliking config (grey=true): grey big heart, counter-clockwise, '
      'inputs forwarded', (tester) async {
    await _setSurface(tester);
    await tester.pumpWidget(
      _host(appear: 1.0, progress: 0.63, liked: true, burst: 0.0, grey: true),
    );
    final painter = _heartPainter(tester);
    expect(painter.grey, isTrue);
    expect(painter.clockwise, isFalse);
    expect(painter.liked, isTrue);
    expect(painter.trace, 0.63);
    expect(painter.burst, 0.0);
  });

  testWidgets('unlike-done hold (liked=false, progress=0, grey=true): resting '
      'outline stays grey, still counter-clockwise', (tester) async {
    await _setSurface(tester);
    await tester.pumpWidget(
      _host(appear: 1.0, progress: 0.0, liked: false, burst: 0.0, grey: true),
    );
    final painter = _heartPainter(tester);
    expect(painter.grey, isTrue);
    expect(painter.clockwise, isFalse);
    expect(painter.liked, isFalse);
    expect(painter.trace, 0.0);
    expect(painter.burst, 0.0);

    // Same new state WITHOUT grey (a like that just landed): red, clockwise.
    await tester.pumpWidget(
      _host(appear: 1.0, progress: 0.0, liked: false, burst: 0.0),
    );
    final red = _heartPainter(tester);
    expect(red.grey, isFalse);
    expect(red.clockwise, isTrue);
  });

  testWidgets('liking config (grey=false): clockwise + red, not grey',
      (tester) async {
    await _setSurface(tester);
    await tester.pumpWidget(
      _host(appear: 1.0, progress: 0.2, liked: false, burst: 0.0, grey: false),
    );
    final painter = _heartPainter(tester);
    expect(painter.grey, isFalse);
    expect(painter.clockwise, isTrue);
    expect(painter.liked, isFalse);
    expect(painter.trace, 0.2);
  });

  testWidgets('grey=true always traces counter-clockwise even with liked=false '
      '(unlike done hold), burst stays forwarded', (tester) async {
    await _setSurface(tester);
    await tester.pumpWidget(
      _host(appear: 1.0, progress: 0.8, liked: false, burst: 0.3, grey: true),
    );
    final painter = _heartPainter(tester);
    expect(painter.clockwise, isFalse);
    expect(painter.grey, isTrue);
    expect(painter.trace, 0.8);
    expect(painter.burst, 0.3);
  });

  testWidgets('completed like (liked=true, progress=0, burst>0): filled heart '
      '+ burst', (tester) async {
    await _setSurface(tester);
    await tester.pumpWidget(
      _host(appear: 1.0, progress: 0.0, liked: true, burst: 0.4),
    );
    final painter = _heartPainter(tester);
    expect(painter.liked, isTrue);
    expect(painter.trace, 0.0);
    expect(painter.burst, 0.4);
  });

  testWidgets('heals out-of-range inputs by clamping', (tester) async {
    await _setSurface(tester);
    await tester.pumpWidget(
      _host(appear: 2.0, progress: 1.7, liked: false, burst: -0.5),
    );
    final painter = _heartPainter(tester);
    expect(painter.trace, 1.0);
    expect(painter.burst, 0.0);
    final opacity = tester.widget<Opacity>(
      find.byKey(const ValueKey('np-like-opacity')),
    );
    expect(opacity.opacity, 1.0);
  });

  testWidgets('tap reaches the page below (IgnorePointer)', (tester) async {
    await _setSurface(tester);
    var taps = 0;
    await tester.pumpWidget(
      _host(
        appear: 1.0,
        progress: 0.5,
        liked: false,
        burst: 0.0,
        onBackgroundTap: () => taps++,
      ),
    );
    await tester.tapAt(const Offset(_w / 2, _h / 2));
    expect(taps, 1);
  });

  testWidgets('is pure: no tickers / scheduled frames while idle',
      (tester) async {
    await _setSurface(tester);
    await tester.pumpWidget(
      _host(appear: 1.0, progress: 0.3, liked: false, burst: 0.0),
    );
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}

double mathMin(double a, double b) => a < b ? a : b;
