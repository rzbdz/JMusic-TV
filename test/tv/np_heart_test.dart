// NpHeart: vector Apple-Music-style like heart for TV Now Playing.
// Covers the path geometry, resting outline, bright trace, solid liked fill,
// unlike drain, burst (painted outside the box), tap and repaint contract.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/tv/np/np_heart.dart';

class _Px {
  const _Px(this.r, this.g, this.b, this.a);
  final int r, g, b, a;
}

/// Renders [painter] into a [canvasSize]² image with the box's top-left at
/// ([ox], [oy]) and returns an RGBA pixel reader.
Future<_Px Function(int, int)> _render(
  NpHeartPainter painter, {
  required int canvasSize,
  int ox = 0,
  int oy = 0,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.translate(ox.toDouble(), oy.toDouble());
  painter.paint(canvas, Size(painter.size, painter.size));
  final image = await recorder.endRecording().toImage(canvasSize, canvasSize);
  final data =
      (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
  final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  _Px at(int x, int y) {
    final i = (y * canvasSize + x) * 4;
    return _Px(bytes[i], bytes[i + 1], bytes[i + 2], bytes[i + 3]);
  }

  image.dispose();
  return at;
}

bool _isTinted(_Px p) => p.a > 24 && p.r > p.g + 30 && p.r > p.b + 20;

/// Full-strength bright trace red (`#FF2442`), distinguishable from the
/// slightly softer `#F42850` outline/solid (whose blue is 80 vs 66).
bool _isBrightFillRed(_Px p) =>
    p.a >= 100 && p.r >= 240 && p.g <= 60 && p.b <= 73;

bool _isHeartRed(_Px p) =>
    p.a > 24 && (p.r - p.g) > 80 && p.r > 120 && p.g < 120;

/// Neutral ink: visible and R ≈ G ≈ B (within 12/255).
bool _isNeutral(_Px p) {
  final hi = p.r >= p.g ? (p.r >= p.b ? p.r : p.b) : (p.g >= p.b ? p.g : p.b);
  final lo = p.r <= p.g ? (p.r <= p.b ? p.r : p.b) : (p.g <= p.b ? p.g : p.b);
  return p.a > 24 && hi - lo <= 12;
}

/// Visible neutral ink that is not white (traces/outlines filled at α1).
bool _isNeutralInk(_Px p) => _isNeutral(p) && p.r < 240;

int _count(_Px Function(int, int) at, int w, int h, bool Function(_Px) test) {
  var n = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (test(at(x, y))) n++;
    }
  }
  return n;
}

Future<Uint8List> _captureBoundary(WidgetTester tester, GlobalKey key) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await tester.runAsync(() => boundary.toImage());
  final data = (await tester.runAsync(
    () => image!.toByteData(format: ui.ImageByteFormat.rawStraightRgba),
  ))!;
  image!.dispose();
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

void main() {
  group('npHeartPath', () {
    test('is non-empty and fits inside the rect (92% x 86%, centred)', () {
      const rect = Rect.fromLTWH(0, 0, 100, 100);
      final path = npHeartPath(rect);
      final metrics = path.computeMetrics().toList();
      expect(metrics, hasLength(1));
      expect(metrics.first.length, greaterThan(100));

      final b = path.getBounds();
      expect(b.left, closeTo(4, 1e-6));
      expect(b.right, closeTo(96, 1e-6));
      expect(b.top, closeTo(7, 1e-6));
      expect(b.bottom, closeTo(93, 1e-6));
      expect(b.width, closeTo(92, 1e-6));
      expect(b.height, closeTo(86, 1e-6));
      expect(b.left, greaterThanOrEqualTo(rect.left));
      expect(b.top, greaterThanOrEqualTo(rect.top));
      expect(b.right, lessThanOrEqualTo(rect.right));
      expect(b.bottom, lessThanOrEqualTo(rect.bottom));
      expect(path.contains(const Offset(50, 40)), isTrue);
      expect(path.contains(const Offset(2, 2)), isFalse);
      expect(path.contains(const Offset(50, 99)), isFalse);
    });

    test('honours an offset rect', () {
      const rect = Rect.fromLTWH(200, 100, 50, 50);
      final b = npHeartPath(rect).getBounds();
      expect(b.left, closeTo(202, 1e-6));
      expect(b.right, closeTo(248, 1e-6));
      expect(b.top, closeTo(103.5, 1e-6));
      expect(b.bottom, closeTo(146.5, 1e-6));
    });

    test('starts at the bottom tip, right side first', () {
      const rect = Rect.fromLTWH(0, 0, 100, 100);
      final metric = npHeartPath(rect).computeMetrics().first;
      final start = metric.getTangentForOffset(0)!.position;
      expect(start.dx, closeTo(50, 0.01));
      expect(start.dy, closeTo(93, 0.01));
      // Right side first: a point 15% along the path sits on the right half.
      final early = metric.getTangentForOffset(metric.length * 0.15)!.position;
      expect(early.dx, greaterThan(50));
      // Late in the path we are on the left half (down the left side).
      final late = metric.getTangentForOffset(metric.length * 0.8)!.position;
      expect(late.dx, lessThan(50));
    });
  });

  group('stroke width', () {
    test('is thin: max(1.6, size * 0.062), well under the old stroke', () {
      expect(NpHeartPainter.strokeWidthFor(32), closeTo(1.984, 1e-9));
      expect(NpHeartPainter.strokeWidthFor(24), closeTo(1.6, 1e-9));
      expect(NpHeartPainter.strokeWidthFor(48), closeTo(2.976, 1e-9));
      // At/above the 1.6 px floor (size ≥ ~26) the stroke is ≤ 6.2% of the box.
      for (final s in [26.0, 32.0, 40.0, 48.0, 64.0, 96.0]) {
        final sw = NpHeartPainter.strokeWidthFor(s);
        expect(sw, lessThanOrEqualTo(s * 0.062 + 1e-9));
        expect(sw, greaterThanOrEqualTo(1.6));
      }
      // Below the floor the clamp keeps it at 1.6 px, never thicker.
      expect(NpHeartPainter.strokeWidthFor(16), closeTo(1.6, 1e-9));
      // Old heart used 2.2–2.6 px at TV sizes; a 32 px box stays under that.
      expect(NpHeartPainter.strokeWidthFor(32), lessThan(2.2));
    });
  });

  group('colors', () {
    test('reference constants', () {
      expect(npHeartRed, const Color(0xFFF42850));
      expect(npHeartFillRed, const Color(0xFFFF2442));
      // Grey ("cancel like") palette.
      expect(npHeartGrey, const Color(0xFF9A9AA2));
      expect(npHeartFillGrey, const Color(0xFFD0D0D6));
      expect(npHeartSolidGrey, const Color(0xFF8E8E96));
    });
  });

  group('grey palette (grey: true)', () {
    test('constants are neutral (R ≈ G ≈ B) and default stays red', () {
      for (final c in [npHeartGrey, npHeartFillGrey, npHeartSolidGrey]) {
        expect((c.r - c.g).abs(), lessThan(0.05), reason: '$c');
        expect((c.g - c.b).abs(), lessThan(0.05), reason: '$c');
      }
      // Sanity: the red palette is clearly not neutral.
      expect(npHeartRed.r - npHeartRed.g, greaterThan(0.5));
      expect(npHeartFillRed.r - npHeartFillRed.g, greaterThan(0.5));
    });

    test('resting outline (liked=false, trace=0, grey): neutral grey edges, '
        'no red anywhere', () async {
      const size = 64.0;
      final grey = await _render(
        const NpHeartPainter(size: size, liked: false, grey: true),
        canvasSize: 96,
        ox: 16,
        oy: 16,
      );
      final red = await _render(
        const NpHeartPainter(size: size, liked: false),
        canvasSize: 96,
        ox: 16,
        oy: 16,
      );
      // Centre empty for the outline.
      expect(grey(16 + 32, 16 + 32).a, 0);
      // The right widest edge is inked, opaque-ish and neutral.
      var maxA = 0;
      _Px? strongest;
      for (var y = 16 + 14; y <= 16 + 28; y++) {
        for (var x = 16 + 57; x <= 16 + 64; x++) {
          final p = grey(x, y);
          if (p.a > maxA) {
            maxA = p.a;
            strongest = p;
          }
        }
      }
      expect(maxA, greaterThan(200));
      expect(strongest, isNotNull);
      final greyStrong = strongest!;
      expect(_isNeutral(greyStrong), isTrue, reason: '$greyStrong');
      // The grey outline is mid-grey: noticeably darker than the white-ish
      // trace but clearly brighter than black.
      expect(greyStrong.r, greaterThan(120));
      expect(greyStrong.r, lessThan(190));
      // Nothing red-dominant in the grey render, and plenty in the default.
      expect(_count(grey, 96, 96, _isTinted), 0);
      expect(_count(grey, 96, 96, _isBrightFillRed), 0);
      expect(_count(red, 96, 96, _isTinted), greaterThan(0));
      // The default (no grey) resting outline is still red-dominant.
      _Px? redStrong;
      var redMaxA = 0;
      for (var y = 16 + 8; y <= 16 + 28; y++) {
        for (var x = 16 + 48; x <= 16 + 64; x++) {
          final p = red(x, y);
          if (p.a > redMaxA) {
            redMaxA = p.a;
            redStrong = p;
          }
        }
      }
      expect(redMaxA, greaterThan(200));
      expect(redStrong, isNotNull);
      expect(redStrong!.r, greaterThan(redStrong.g + 30));
    });

    test('liking trace (liked=false, grey) is grey + lighter trace, not red',
        () async {
      const size = 64.0;
      Future<int> neutral(double t) async {
        final at = await _render(
          NpHeartPainter(size: size, liked: false, trace: t, grey: true),
          canvasSize: 96,
          ox: 16,
          oy: 16,
        );
        return _count(at, 96, 96, _isNeutralInk);
      }

      final n0 = await neutral(0.0);
      final n50 = await neutral(0.5);
      final n100 = await neutral(1.0);
      expect(n0, greaterThan(50));
      expect(n50, greaterThan(n0)); // lit trace adds neutral pixels
      expect(n100, greaterThan(n50));
      for (final t in [0.0, 0.25, 0.5, 1.0]) {
        final at = await _render(
          NpHeartPainter(size: size, liked: false, trace: t, grey: true),
          canvasSize: 96,
          ox: 16,
          oy: 16,
        );
        expect(_count(at, 96, 96, _isTinted), 0, reason: 't=$t red');
        expect(_count(at, 96, 96, _isBrightFillRed), 0, reason: 't=$t bright');
      }
      // The traced segment is lighter than the dim untraced outline: at 0.15
      // the right side (traced) has a brighter neutral peak than the left.
      final at15 = await _render(
        const NpHeartPainter(
          size: size,
          liked: false,
          trace: 0.15,
          grey: true,
        ),
        canvasSize: 96,
        ox: 16,
        oy: 16,
      );
      // The traced side has lighter (brighter-grey) ink than the untraced
      // side: the trace colour (#D0D0D6) vs the dim outline (#9A9AA2 at low
      // alpha). Compare the lightest neutral R value on each half.
      int brightest(bool right) {
        var best = 0;
        for (var y = 0; y < 96; y++) {
          for (var x = 0; x < 96; x++) {
            if (right != (x + 0.5 > 16 + 32 + 3.0)) continue;
            final p = at15(x, y);
            if (p.a < 40 || !_isNeutral(p)) continue;
            if (p.r > best) best = p.r;
          }
        }
        return best;
      }

      // Untraced dim outline blends to ~#81; the lit trace reaches ~#B0+.
      expect(brightest(true), greaterThanOrEqualTo(brightest(false)));
    });

    test('unlike stroke (liked=true, grey): red fill drains while a bright '
        'red stroke disappears counter-clockwise and the grey outline rises',
        () async {
      const size = 64.0;
      Future<_Px> centre(double t) async {
        final at = await _render(
          NpHeartPainter(size: size, liked: true, trace: t, grey: true),
          canvasSize: 96,
          ox: 16,
          oy: 16,
        );
        return at(16 + 32, 16 + 32);
      }

      // t = 0: the solid red fill (the gesture starts from the liked heart).
      final c0 = await centre(0.0);
      expect(c0.a, 255);
      expect(c0.r, 0xF4);
      expect(c0.g, 0x28);
      expect(_isTinted(c0), isTrue);
      // Mid-gesture: the red fill drains.
      final c50 = await centre(0.5);
      // Halfway: the fill has faded to ~50 % alpha and its red is diluted
      // (visibly giving way to the grey heart).
      expect(c50.a, closeTo(128, 6));
      expect(c50.a, lessThan(255));
      expect(c50.r - c50.g, greaterThan(40));
      expect(c50.r - c50.g, lessThan(c0.r - c0.g));
      expect((await centre(1.0)).a, 0);

      // A bright red stroke (the same bright red as the like trace) is lit
      // mid-gesture and gets shorter as t grows (it is being erased).
      Future<int> stroke(int step) async {
        final at = await _render(
          NpHeartPainter(
            size: size,
            liked: true,
            trace: step / 8,
            grey: true,
          ),
          canvasSize: 96,
          ox: 16,
          oy: 16,
        );
        return _count(at, 96, 96, _isBrightFillRed);
      }

      final s1 = await stroke(1);
      final s3 = await stroke(3);
      final s6 = await stroke(6);
      expect(s1, greaterThan(40));
      expect(s3, lessThan(s1));
      expect(s6, lessThan(s3));
      expect(await stroke(8), 0);

      // The remaining stroke is the counter-clockwise tail: at t = 0.25 the
      // right side (first part of the counter-clockwise path, from the bottom
      // tip) is already erased while the left side is still lit.
      final at2 = await _render(
        const NpHeartPainter(size: size, liked: true, trace: 0.25, grey: true),
        canvasSize: 96,
        ox: 16,
        oy: 16,
      );
      var left = 0, right = 0;
      for (var y = 0; y < 96; y++) {
        for (var x = 0; x < 96; x++) {
          final p = at2(x, y);
          if (!_isBrightFillRed(p) && !_isTinted(p)) continue;
          // Bright stroke only (exclude the softer fill red).
          if (p.r < 250 || p.g > 50) continue;
          final dx = x + 0.5 - (16 + 32.0);
          if (dx < -3.0) left++;
          if (dx > 3.0) right++;
        }
      }
      expect(left, greaterThan(10));
      expect(right, greaterThan(0)); // the stroke still wraps the top right
      expect(right, lessThan(left));

      // Mid-gesture the grey outline is visible underneath (neutral ink),
      // and once the stroke is gone (t = 1) only the resting grey outline is
      // left — identical to the post-cancel resting look.
      final atMid = await _render(
        const NpHeartPainter(size: size, liked: true, trace: 0.6, grey: true),
        canvasSize: 96,
        ox: 16,
        oy: 16,
      );
      expect(_count(atMid, 96, 96, _isNeutralInk), greaterThan(50));
      final drained = await _render(
        const NpHeartPainter(size: size, liked: true, trace: 1.0, grey: true),
        canvasSize: 96,
        ox: 16,
        oy: 16,
      );
      final resting = await _render(
        const NpHeartPainter(size: size, liked: false, grey: true),
        canvasSize: 96,
        ox: 16,
        oy: 16,
      );
      expect(_count(drained, 96, 96, _isNeutralInk),
          _count(resting, 96, 96, _isNeutralInk));
      expect(_count(drained, 96, 96, _isTinted), 0);
      expect(_count(drained, 96, 96, _isBrightFillRed), 0);

      // Default (red palette, grey false) still drains as before.
      final redDrain = await _render(
        const NpHeartPainter(size: size, liked: true, trace: 0.5),
        canvasSize: 96,
        ox: 16,
        oy: 16,
      );
      expect(_count(redDrain, 96, 96, _isBrightFillRed), greaterThan(0));
    });

    test('grey suppresses the burst (petals are for likes only)', () async {
      const box = 64.0;
      const canvasSize = 160;
      const ox = 48, oy = 48;
      var outsideInk = 0;
      final at = await _render(
        const NpHeartPainter(
          size: box,
          liked: true,
          burst: 0.5,
          grey: true,
        ),
        canvasSize: canvasSize,
        ox: ox,
        oy: oy,
      );
      for (var y = 0; y < canvasSize; y++) {
        for (var x = 0; x < canvasSize; x++) {
          if (x >= ox && x < ox + box && y >= oy && y < oy + box) continue;
          if (at(x, y).a > 0) outsideInk++;
        }
      }
      expect(outsideInk, 0);
      // Same painter without grey still bursts outside the box in red.
      final red = await _render(
        const NpHeartPainter(size: box, liked: true, burst: 0.5),
        canvasSize: canvasSize,
        ox: ox,
        oy: oy,
      );
      var redOutside = 0;
      for (var y = 0; y < canvasSize; y++) {
        for (var x = 0; x < canvasSize; x++) {
          if (x >= ox && x < ox + box && y >= oy && y < oy + box) continue;
          if (_isTinted(red(x, y))) redOutside++;
        }
      }
      expect(redOutside, greaterThan(20));
    });

    test('shouldRepaint when grey changes (both directions)', () {
      const red = NpHeartPainter(size: 32.0, liked: false, trace: 0.2);
      const grey = NpHeartPainter(
        size: 32.0,
        liked: false,
        trace: 0.2,
        grey: true,
      );
      expect(red.grey, isFalse);
      expect(grey.grey, isTrue);
      expect(red.shouldRepaint(grey), isTrue);
      expect(grey.shouldRepaint(red), isTrue);
      expect(
        red.shouldRepaint(
          const NpHeartPainter(size: 32.0, liked: false, trace: 0.2),
        ),
        isFalse,
      );
      expect(
        grey.shouldRepaint(
          const NpHeartPainter(
            size: 32.0,
            liked: false,
            trace: 0.2,
            grey: true,
          ),
        ),
        isFalse,
      );
    });

    testWidgets('NpHeart forwards grey (default false)', (tester) async {
      NpHeartPainter painterOf() => tester
          .widget<CustomPaint>(find.byKey(const ValueKey('np-heart-paint')))
          .painter! as NpHeartPainter;

      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: Center(child: NpHeart(size: 32, liked: false)),
        ),
      );
      expect(painterOf().grey, isFalse);

      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: NpHeart(size: 32, liked: false, grey: true),
          ),
        ),
      );
      expect(painterOf().grey, isTrue);
    });
  });

  group('resting outline (liked=false, trace=0)', () {
    test('is outline only: centre transparent, edge in soft #F42850', () async {
      const size = 64.0;
      final at = await _render(
        const NpHeartPainter(size: size, liked: false),
        canvasSize: 96,
        ox: 16,
        oy: 16,
      );
      // Centre of the box is the heart body → empty for an outline.
      final centre = at(16 + 32, 16 + 32);
      expect(centre.a, 0);
      // The widest point of the right side (box x ≈ 61.4) has ink.
      var tinted = 0;
      var maxA = 0;
      var maxB = 0;
      for (var y = 16 + 14; y <= 16 + 28; y++) {
        for (var x = 16 + 57; x <= 16 + 64; x++) {
          final p = at(x, y);
          if (_isTinted(p)) tinted++;
          if (p.a > maxA) {
            maxA = p.a;
            maxB = p.b;
          }
        }
      }
      expect(tinted, greaterThan(0));
      // Full-opacity resting outline (anti-aliasing can lower the edge, so
      // only a ceiling).
      expect(maxA, lessThanOrEqualTo(255));
      expect(maxA, greaterThan(200));
      expect(maxB, greaterThanOrEqualTo(70));
      // No bright trace colours at rest.
      final bright = _count(at, 96, 96, _isBrightFillRed);
      expect(bright, 0);
    });

    test('outline covers far fewer pixels than the solid fill', () async {
      const size = 64.0;
      final outline = await _render(
        const NpHeartPainter(size: size, liked: false),
        canvasSize: 96,
        ox: 16,
        oy: 16,
      );
      final solid = await _render(
        const NpHeartPainter(size: size, liked: true),
        canvasSize: 96,
        ox: 16,
        oy: 16,
      );
      final total = _count(outline, 96, 96, _isTinted);
      final filled = _count(solid, 96, 96, _isTinted);
      expect(total, greaterThan(50));
      // A slightly firmer outline still covers well under half the solid fill.
      expect(total, lessThan(filled * 0.40));
    });
  });

  group('liked solid', () {
    test('fills the body with #F42850', () async {
      const size = 64.0;
      final at = await _render(
        const NpHeartPainter(size: size, liked: true),
        canvasSize: 96,
        ox: 16,
        oy: 16,
      );
      final centre = at(16 + 32, 16 + 32);
      expect(centre.a, 255);
      expect(centre.r, 0xF4);
      expect(centre.g, 0x28);
      expect(centre.b, 0x50);
      expect(_count(at, 96, 96, _isBrightFillRed), 0);
      // Inside the lobes too.
      expect(at(16 + 21, 16 + 22).a, 255);
      expect(at(16 + 43, 16 + 22).a, 255);
      // Outside the silhouette nothing.
      expect(at(16 + 2, 16 + 2).a, 0);
      expect(at(16 + 62, 16 + 62).a, 0);
    });
  });

  group('trace (liked=false, trace>0)', () {
    test('0 → 0.5 → 1 lights up more of the outline in #FF2442', () async {
      const size = 64.0;
      Future<int> bright(double t) async {
        final at = await _render(
          NpHeartPainter(size: size, liked: false, trace: t),
          canvasSize: 96,
          ox: 16,
          oy: 16,
        );
        return _count(at, 96, 96, _isBrightFillRed);
      }

      Future<int> tinted(double t) async {
        final at = await _render(
          NpHeartPainter(size: size, liked: false, trace: t),
          canvasSize: 96,
          ox: 16,
          oy: 16,
        );
        return _count(at, 96, 96, _isTinted);
      }

      final b0 = await bright(0.0);
      final b25 = await bright(0.25);
      final b50 = await bright(0.5);
      final b100 = await bright(1.0);
      expect(b0, 0);
      expect(b25, greaterThan(0));
      expect(b50, greaterThan(b25));
      expect(b100, greaterThan(b50));

      // While tracing, ink is present both as the dim outline and the lit segment.
      final t50 = await tinted(0.5);
      expect(t50, greaterThan(100));
    });

    test('trace 0.35 lights the right side first, not the left', () async {
      const size = 64.0;
      final at = await _render(
        const NpHeartPainter(size: size, liked: false, trace: 0.35),
        canvasSize: 96,
        ox: 16,
        oy: 16,
      );
      var rightBright = 0;
      var leftBright = 0;
      for (var y = 0; y < 96; y++) {
        for (var x = 0; x < 96; x++) {
          final p = at(x, y);
          if (!_isBrightFillRed(p)) continue;
          if (x > 16 + 32 + 4) rightBright++;
          if (x < 16 + 32 - 4) leftBright++;
        }
      }
      expect(rightBright, greaterThan(0));
      expect(leftBright, 0);
    });

    test('untraced part keeps a dim outline, not the resting stroke', () async {
      const size = 64.0;
      final at = await _render(
        const NpHeartPainter(size: size, liked: false, trace: 0.05),
        canvasSize: 96,
        ox: 16,
        oy: 16,
      );
      // Left widest point (box x ≈ 2.6 → canvas x ≈ 18-20) is untraced: ink is
      // present but dimmer than the resting α1.0 outline.
      var maxA = 0;
      for (var y = 16; y < 16 + 45; y++) {
        for (var x = 16; x < 16 + 8; x++) {
          final a = at(x, y).a;
          if (a > maxA) maxA = a;
        }
      }
      expect(maxA, greaterThan(40));
      expect(maxA, lessThan(150));
    });
  });

  group('unlike drain (liked=true, trace>0)', () {
    test('solid fades with (1 - trace); at trace=1 only outline remains',
        () async {
      const size = 64.0;
      Future<_Px> centre(double t) async {
        final at = await _render(
          NpHeartPainter(size: size, liked: true, trace: t),
          canvasSize: 96,
          ox: 16,
          oy: 16,
        );
        return at(16 + 32, 16 + 32);
      }

      final c0 = await centre(0.0);
      expect(c0.a, 255);
      final c25 = await centre(0.25);
      expect(c25.a, closeTo(255 * 0.75, 3));
      final c50 = await centre(0.5);
      expect(c50.a, closeTo(128, 3));
      final c100 = await centre(1.0);
      expect(c100.a, 0);
      // Still the same hue while fading (straight RGBA; ±1 rounding).
      expect(c50.r, closeTo(0xF4, 2));
      expect(c50.g, closeTo(0x28, 2));
      expect(c50.b, closeTo(0x50, 2));
    });

    test('trace=1 while liked visually matches the resting outline', () async {
      const size = 64.0;
      final draining = await _render(
        const NpHeartPainter(size: size, liked: true, trace: 1.0),
        canvasSize: 96,
        ox: 16,
        oy: 16,
      );
      final resting = await _render(
        const NpHeartPainter(size: size, liked: false),
        canvasSize: 96,
        ox: 16,
        oy: 16,
      );
      final a = _count(draining, 96, 96, _isTinted);
      final b = _count(resting, 96, 96, _isTinted);
      expect(a, b);
      expect(_count(draining, 96, 96, _isBrightFillRed), 0);
    });

    test('mid drain shows bright trace growing from the tip', () async {
      final at = await _render(
        const NpHeartPainter(size: 64.0, liked: true, trace: 0.5),
        canvasSize: 96,
        ox: 16,
        oy: 16,
      );
      final bright = _count(at, 96, 96, _isBrightFillRed);
      expect(bright, greaterThan(0));
    });
  });

  group('burst', () {
    test('paints outside the box in #FF2442/#F42850, nothing at 0 or 1',
        () async {
      const box = 64.0;
      const canvasSize = 160;
      const ox = 48, oy = 48; // box occupies 48..112

      Future<int> outside(double b) async {
        final at = await _render(
          NpHeartPainter(size: box, liked: true, burst: b),
          canvasSize: canvasSize,
          ox: ox,
          oy: oy,
        );
        var n = 0;
        for (var y = 0; y < canvasSize; y++) {
          for (var x = 0; x < canvasSize; x++) {
            if (x >= ox && x < ox + box && y >= oy && y < oy + box) continue;
            if (_isTinted(at(x, y))) n++;
          }
        }
        return n;
      }

      expect(await outside(0.0), 0);
      expect(await outside(1.0), 0);
      final mid = await outside(0.5);
      expect(mid, greaterThan(20));

      // The ring is red, and both burst colours are used somewhere.
      final at = await _render(
        const NpHeartPainter(size: box, liked: true, burst: 0.5),
        canvasSize: canvasSize,
        ox: ox,
        oy: oy,
      );
      var brightOutside = 0;
      var redOutside = 0;
      for (var y = 0; y < canvasSize; y++) {
        for (var x = 0; x < canvasSize; x++) {
          if (x >= ox && x < ox + box && y >= oy && y < oy + box) continue;
          final p = at(x, y);
          if (_isBrightFillRed(p)) brightOutside++;
          if (_isHeartRed(p)) redOutside++;
        }
      }
      expect(brightOutside, greaterThan(0));
      expect(redOutside, greaterThan(0));
    });

    test('expands outward as burst runs 0.25 → 0.75', () async {
      const box = 64.0;
      const canvasSize = 160;
      const ox = 48, oy = 48;
      Future<double> maxDist(double b) async {
        final px = await _render(
          NpHeartPainter(size: box, liked: true, burst: b),
          canvasSize: canvasSize,
          ox: ox,
          oy: oy,
        );
        final c = ox + box / 2;
        var best = 0.0;
        for (var y = 0; y < canvasSize; y++) {
          for (var x = 0; x < canvasSize; x++) {
            if (!_isTinted(px(x, y))) continue;
            final d = Offset(x + 0.5 - c, y + 0.5 - c).distance;
            if (d > best) best = d;
          }
        }
        return best;
      }

      final d25 = await maxDist(0.25);
      final d75 = await maxDist(0.75);
      expect(d75, greaterThan(d25));
      // Reaches roughly out to the ~1.6x heart box scale but stays finite.
      expect(d25, greaterThan(box * 0.46));
      expect(d75, lessThan(box * 0.95));
    });
  });

  group('shouldRepaint', () {
    test('only when an input changes', () {
      const a = NpHeartPainter(size: 32.0, liked: false, trace: 0.2, burst: 0.1);
      const same =
          NpHeartPainter(size: 32.0, liked: false, trace: 0.2, burst: 0.1);
      expect(a.shouldRepaint(same), isFalse);
      expect(
        a.shouldRepaint(
          const NpHeartPainter(size: 32.0, liked: true, trace: 0.2, burst: 0.1),
        ),
        isTrue,
      );
      expect(
        a.shouldRepaint(
          const NpHeartPainter(size: 32.0, liked: false, trace: 0.3, burst: 0.1),
        ),
        isTrue,
      );
      expect(
        a.shouldRepaint(
          const NpHeartPainter(size: 32.0, liked: false, trace: 0.2, burst: 0.2),
        ),
        isTrue,
      );
      expect(
        a.shouldRepaint(
          const NpHeartPainter(size: 40.0, liked: false, trace: 0.2, burst: 0.1),
        ),
        isTrue,
      );
    });
  });

  group('NpHeart widget', () {
    testWidgets('exposes painter + keys and passes inputs through', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: NpHeart(
              size: 40,
              liked: true,
              trace: 0.3,
              burst: 0.4,
              onTap: () => taps++,
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('np-heart')), findsOneWidget);
      final paint = tester.widget<CustomPaint>(
        find.byKey(const ValueKey('np-heart-paint')),
      );
      final painter = paint.painter! as NpHeartPainter;
      expect(painter.size, 40);
      expect(painter.liked, isTrue);
      expect(painter.trace, 0.3);
      expect(painter.burst, 0.4);
      expect(paint.size, const Size(40, 40));
      // Box is the outer size.
      expect(
        tester.getSize(find.byKey(const ValueKey('np-heart'))),
        const Size(40, 40),
      );

      await tester.tap(find.byKey(const ValueKey('np-heart')));
      expect(taps, 1);
      await tester.tap(find.byKey(const ValueKey('np-heart')));
      expect(taps, 2);
    });

    testWidgets('defaults: resting outline, trace 0, burst 0, null onTap', (
      tester,
    ) async {
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: Center(child: NpHeart(size: 32, liked: false)),
        ),
      );
      final paint = tester.widget<CustomPaint>(
        find.byKey(const ValueKey('np-heart-paint')),
      );
      final painter = paint.painter! as NpHeartPainter;
      expect(painter.liked, isFalse);
      expect(painter.trace, 0.0);
      expect(painter.burst, 0.0);
      expect(painter.size, 32);
      // Tap with no callback is harmless.
      await tester.tap(find.byKey(const ValueKey('np-heart')));
    });

    testWidgets('updates painter when inputs change', (tester) async {
      Widget build({required bool liked, required double trace}) =>
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: NpHeart(size: 32, liked: liked, trace: trace),
            ),
          );
      await tester.pumpWidget(build(liked: false, trace: 0.0));
      await tester.pumpWidget(build(liked: false, trace: 0.6));
      var painter = tester
          .widget<CustomPaint>(find.byKey(const ValueKey('np-heart-paint')))
          .painter! as NpHeartPainter;
      expect(painter.trace, 0.6);
      await tester.pumpWidget(build(liked: true, trace: 0.0));
      painter = tester
          .widget<CustomPaint>(find.byKey(const ValueKey('np-heart-paint')))
          .painter! as NpHeartPainter;
      expect(painter.liked, isTrue);
      expect(painter.trace, 0.0);
    });

    testWidgets('burst paints outside the box, no clip', (tester) async {
      final key = GlobalKey();
      const area = 160.0;
      const box = 64.0;
      const origin = 48.0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: key,
              child: SizedBox(
                width: area,
                height: area,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: const [
                    Positioned(
                      left: origin,
                      top: origin,
                      child: NpHeart(size: box, liked: true, burst: 0.5),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final bytes = await _captureBoundary(tester, key);
      var outsideRed = 0;
      for (var y = 0; y < area; y++) {
        for (var x = 0; x < area; x++) {
          if (x >= origin &&
              x < origin + box &&
              y >= origin &&
              y < origin + box) {
            continue;
          }
          final i = (y * area.toInt() + x) * 4;
          final r = bytes[i], g = bytes[i + 1], b = bytes[i + 2], a = bytes[i + 3];
          if (a > 24 && r > g + 30 && r > b + 20) outsideRed++;
        }
      }
      expect(outsideRed, greaterThan(0));
      // Centre is the solid fill.
      final ci =
          ((origin + box / 2).toInt() * area.toInt() + (origin + box / 2).toInt()) * 4;
      expect(bytes[ci], 0xF4);
      expect(bytes[ci + 1], 0x28);
      expect(bytes[ci + 2], 0x50);
      expect(bytes[ci + 3], 255);
    });

    testWidgets('renders liked solid vs resting outline pixels', (tester) async {
      final key = GlobalKey();
      Future<Uint8List> capture(bool liked) async {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: RepaintBoundary(
                key: key,
                child: SizedBox(
                  width: 80,
                  height: 80,
                  child: Center(child: NpHeart(size: 64.0, liked: liked)),
                ),
              ),
            ),
          ),
        );
        return _captureBoundary(tester, key);
      }

      final liked = await capture(true);
      final resting = await capture(false);
      int at(Uint8List b, int x, int y) => (y * 80 + x) * 4;
      // Centre: opaque red when liked, empty when resting.
      expect(liked[at(liked, 40, 40) + 3], 255);
      expect(resting[at(resting, 40, 40) + 3], 0);
      // Right edge has ink in the resting outline.
      var edgeInk = 0;
      for (var y = 20; y < 45; y++) {
        for (var x = 55; x < 68; x++) {
          if (resting[at(resting, x, y) + 3] > 40) edgeInk++;
        }
      }
      expect(edgeInk, greaterThan(0));
    });
  });

  group("npHeartPath clockwise", () {
    test("has the same silhouette as the default path", () {
      const rect = Rect.fromLTWH(0, 0, 100, 100);
      final ccw = npHeartPath(rect);
      final cw = npHeartPath(rect, clockwise: true);
      expect(cw.getBounds().left, closeTo(ccw.getBounds().left, 1e-6));
      expect(cw.getBounds().right, closeTo(ccw.getBounds().right, 1e-6));
      expect(cw.getBounds().top, closeTo(ccw.getBounds().top, 1e-6));
      expect(cw.getBounds().bottom, closeTo(ccw.getBounds().bottom, 1e-6));
      final mCcw = ccw.computeMetrics().toList();
      final mCw = cw.computeMetrics().toList();
      expect(mCw, hasLength(1));
      expect(mCw.first.length, closeTo(mCcw.first.length, 1e-6));
      // Same inside/outside classification at sample points.
      for (final p in const [
        Offset(50, 40),
        Offset(30, 30),
        Offset(70, 30),
        Offset(50, 15),
        Offset(50, 85),
        Offset(2, 2),
        Offset(98, 98),
        Offset(50, 99),
        Offset(8, 50),
        Offset(92, 50),
      ]) {
        expect(cw.contains(p), ccw.contains(p), reason: "at $p");
      }
    });

    test("is the exact reverse traversal of the default cubics", () {
      const rect = Rect.fromLTWH(0, 0, 100, 100);
      final ccw = npHeartPath(rect).computeMetrics().first;
      final cw = npHeartPath(rect, clockwise: true).computeMetrics().first;
      expect(cw.length, closeTo(ccw.length, 1e-6));
      for (final s in [0.0, 0.1, 0.25, 0.4, 0.5, 0.63, 0.8, 0.95, 1.0]) {
        final a = ccw.getTangentForOffset(ccw.length * s)!.position;
        final b = cw.getTangentForOffset(cw.length * (1.0 - s))!.position;
        expect(b.dx, closeTo(a.dx, 0.05), reason: "s=$s dx");
        expect(b.dy, closeTo(a.dy, 0.05), reason: "s=$s dy");
      }
    });

    test("starts at the bottom tip, left side first", () {
      const rect = Rect.fromLTWH(0, 0, 100, 100);
      final metric = npHeartPath(rect, clockwise: true).computeMetrics().first;
      final start = metric.getTangentForOffset(0)!.position;
      expect(start.dx, closeTo(50, 0.01));
      expect(start.dy, closeTo(93, 0.01));
      // Left side first: a point 15% along sits on the left half.
      final early = metric.getTangentForOffset(metric.length * 0.15)!.position;
      expect(early.dx, lessThan(50));
      // Late in the path we are on the right half.
      final late = metric.getTangentForOffset(metric.length * 0.8)!.position;
      expect(late.dx, greaterThan(50));
    });
  });

  group("trace direction (clockwise)", () {
    test("early clockwise trace is on the LEFT half, counter-clockwise RIGHT",
        () async {
      const size = 64.0;
      const centre = 16 + 32.0; // canvas centre x

      Future<({double meanX, int count})> traceStats({
        required bool clockwise,
        double trace = 0.15,
        bool liked = false,
      }) async {
        final at = await _render(
          NpHeartPainter(
            size: size,
            liked: liked,
            trace: trace,
            clockwise: clockwise,
          ),
          canvasSize: 96,
          ox: 16,
          oy: 16,
        );
        var sum = 0.0;
        var n = 0;
        for (var y = 0; y < 96; y++) {
          for (var x = 0; x < 96; x++) {
            if (!_isBrightFillRed(at(x, y))) continue;
            sum += x + 0.5;
            n++;
          }
        }
        return (meanX: n == 0 ? double.nan : sum / n, count: n);
      }

      final cw = await traceStats(clockwise: true);
      final ccw = await traceStats(clockwise: false);
      expect(cw.count, greaterThan(10));
      expect(ccw.count, greaterThan(10));

      // Clockwise starts up the left side → bright pixels left of centre.
      expect(cw.meanX, lessThan(centre - 3.0));
      // Counter-clockwise starts up the right side → right of centre.
      expect(ccw.meanX, greaterThan(centre + 3.0));
      // The two early traces mirror each other around the heart axis.
      expect((cw.meanX + ccw.meanX) / 2, closeTo(centre, 2.0));

      // Side counts: no bright stroke pixels on the opposite side at 15%.
      Future<({int left, int right})> sides(bool clockwise) async {
        final at = await _render(
          NpHeartPainter(
            size: size,
            liked: false,
            trace: 0.15,
            clockwise: clockwise,
          ),
          canvasSize: 96,
          ox: 16,
          oy: 16,
        );
        var left = 0, right = 0;
        for (var y = 0; y < 96; y++) {
          for (var x = 0; x < 96; x++) {
            if (!_isBrightFillRed(at(x, y))) continue;
            final dx = x + 0.5 - centre;
            // The round stroke cap bleeds ~half the trace width (~2.3 px)
            // past the bottom tip, so ignore a 3 px band around the axis.
            if (dx < -3.0) left++;
            if (dx > 3.0) right++;
          }
        }
        return (left: left, right: right);
      }

      final cwSides = await sides(true);
      final ccwSides = await sides(false);
      expect(cwSides.left, greaterThan(10));
      expect(cwSides.right, 0);
      expect(ccwSides.right, greaterThan(10));
      expect(ccwSides.left, 0);
    });

    test("clockwise trace still fills the heart and lights the same amount",
        () async {
      const size = 64.0;
      Future<int> bright(bool clockwise, double t) async {
        final at = await _render(
          NpHeartPainter(
            size: size,
            liked: false,
            trace: t,
            clockwise: clockwise,
          ),
          canvasSize: 96,
          ox: 16,
          oy: 16,
        );
        return _count(at, 96, 96, _isBrightFillRed);
      }

      expect(await bright(true, 0.0), 0);
      final b25 = await bright(true, 0.25);
      final b50 = await bright(true, 0.5);
      final b100 = await bright(true, 1.0);
      expect(b25, greaterThan(0));
      expect(b50, greaterThan(b25));
      expect(b100, greaterThan(b50));
      expect(b100, closeTo(await bright(false, 1.0), 3));
    });

    test("unliking drain with clockwise: false traces counter-clockwise",
        () async {
      const size = 64.0;
      final at = await _render(
        const NpHeartPainter(
          size: size,
          liked: true,
          trace: 0.15,
          clockwise: false,
        ),
        canvasSize: 96,
        ox: 16,
        oy: 16,
      );
      // The drain trace is #FF2442 at alpha (1 - t) ≈ 0.85; over the fading
      // solid the still-bright pixels sit on the right half early on.
      var right = 0, left = 0;
      for (var y = 0; y < 96; y++) {
        for (var x = 0; x < 96; x++) {
          final p = at(x, y);
          if (!(p.a >= 150 && p.r >= 250 && p.g <= 55 && p.b <= 73)) continue;
          // Only count pixels outside the translucent solid (the solid is
          // #F42850, b = 80, so the filter above already excludes it).
          // 3 px band around the axis for the round cap at the tip.
          if (x + 0.5 > 16 + 32 + 3.0) right++;
          if (x + 0.5 < 16 + 32 - 3.0) left++;
        }
      }
      expect(right, greaterThan(10));
      expect(left, 0);
      // At trace=1 the drain is complete regardless of direction.
      final at1 = await _render(
        const NpHeartPainter(
          size: size,
          liked: true,
          trace: 1.0,
          clockwise: false,
        ),
        canvasSize: 96,
        ox: 16,
        oy: 16,
      );
      expect(_count(at1, 96, 96, _isBrightFillRed), 0);
    });
  });

  group("clockwise plumbing", () {
    test("shouldRepaint when clockwise changes", () {
      const a = NpHeartPainter(size: 32.0, liked: false, trace: 0.2);
      const b = NpHeartPainter(
        size: 32.0,
        liked: false,
        trace: 0.2,
        clockwise: true,
      );
      expect(a.clockwise, isFalse);
      expect(b.clockwise, isTrue);
      expect(a.shouldRepaint(b), isTrue);
      expect(
        b.shouldRepaint(
          const NpHeartPainter(
            size: 32.0,
            liked: false,
            trace: 0.2,
            clockwise: true,
          ),
        ),
        isFalse,
      );
    });

    testWidgets("NpHeart forwards clockwise (default false)", (tester) async {
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: Center(child: NpHeart(size: 32, liked: false)),
        ),
      );
      var painter = tester
          .widget<CustomPaint>(find.byKey(const ValueKey("np-heart-paint")))
          .painter! as NpHeartPainter;
      expect(painter.clockwise, isFalse);

      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: NpHeart(size: 32, liked: false, clockwise: true),
          ),
        ),
      );
      painter = tester
          .widget<CustomPaint>(find.byKey(const ValueKey("np-heart-paint")))
          .painter! as NpHeartPainter;
      expect(painter.clockwise, isTrue);
    });
  });
}
