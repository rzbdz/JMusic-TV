// Adapted from AM for TV (MIT) — see THIRD_PARTY_NOTICES.md.
//
// Apple Music–style like heart for the TV Now Playing page (dark theme).
// Vector-only (no images, no fonts), so it stays crisp at 1080p and every
// other pixel density.
//
// Usage (what the integrator passes):
//   liked  : the CURRENT app liked state (app.isLiked) — false = the gesture
//            is liking (outline fills in), true = the gesture is unliking
//            (solid drains out).
//   trace  : the raw long-press gesture progress v, 0 → 1 RISING, whatever the
//            gesture will do (do NOT flip it to `1 - v` when liked).
//              · liking   (liked=false): v rises 0 → 1. The outline dims to
//                α0.30 and a bright `#FF2442` stroke sweeps from the bottom
//                tip up the right side (clockwise: false) or the left side
//                (clockwise: true), over the top and back to the tip.
//              · unliking (liked=true) : v rises 0 → 1. The solid fill fades
//                to α(1 − v) while the same bright trace sweeps around; by
//                v = 1 the heart is back to the plain resting outline, so the
//                final `liked → false, trace → 0` is seamless. With the
//                overlay's `grey: true` the cancel is symmetric to the like:
//                the red fill drains while a bright RED stroke (full at the
//                start) disappears counter-clockwise from the bottom tip and
//                the neutral grey outline rises underneath; t = 1 leaves the
//                resting grey outline held after the cancel lands.
//            After the toggle lands pass trace back to 0.
//   burst  : 0..1 burst clock, 0 when idle. Play 0 → 1 once when a like lands
//            (particles + ring expanding from the centre to ~1.6× the heart
//            box, fading out by 1). Pass 0 when idle or after it completes.
//   clockwise : direction of the trace stroke. false (default) = bottom tip →
//            right side → top → left side (visually counter-clockwise, the
//            original look). true = bottom tip → left side → top → right side
//            (visually clockwise). Silhouette/fill/outline/burst unchanged.
//   grey   : false (default) = the red heart above. true = the neutral grey
//            "cancel like" look: resting/dim outline `#9A9AA2`, trace stroke
//            `#D0D0D6`, solid fill `#8E8E96`. On unliking the red fill drains
//            under a bright red stroke that is erased counter-clockwise while
//            the grey outline rises, ending on the resting grey outline; the
//            like burst is suppressed. Used by NpLikeOverlay for the whole
//            unliking gesture, including the grey resting outline held after
//            the cancel lands.
//   onTap  : short OK / pointer tap → toggle the like immediately.
//
// Resting look: thin outline in `#F42850`, stroke
// `max(1.6, size * 0.062)`. Liked: flat solid fill in `#F42850`. The painter
// draws outside its box for the burst, so NpHeart must not be clipped (no
// ClipRect here, and the caller's slot should use `Clip.none` if it is a
// Stack; CustomPaint itself never clips).

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Reference Apple-Music heart red: resting outline and the solid liked fill.
const Color npHeartRed = Color(0xFFF42850);

/// Bright trace red: the lit part of the outline while OK is held.
const Color npHeartFillRed = Color(0xFFFF2442);

/// Neutral grey resting outline / dim outline of the `grey: true` palette.
const Color npHeartGrey = Color(0xFF9A9AA2);

/// Light grey trace stroke of the `grey: true` palette (reads on the lens).
const Color npHeartFillGrey = Color(0xFFD0D0D6);

/// Solid fill grey of the `grey: true` palette (unliking start / drain).
const Color npHeartSolidGrey = Color(0xFF8E8E96);

/// The heart silhouette fitted inside [rect]: 92% of its width, 86% of its
/// height, centred.
///
/// With `clockwise: false` (default) it starts at the bottom tip (the trace
/// origin), runs up the right side, over the top, down the left side and back
/// to the tip. With `clockwise: true` the exact same cubic segments are
/// emitted in reverse order (bottom tip → left → top → right → tip), so the
/// filled silhouette is identical and only the path direction (and therefore
/// the direction a traced stroke travels) flips.
Path npHeartPath(Rect rect, {bool clockwise = false}) {
  final w = rect.width * NpHeartPainter.widthFactor;
  final h = rect.height * NpHeartPainter.heightFactor;
  final l = rect.left + (rect.width - w) / 2;
  final t = rect.top + (rect.height - h) / 2;
  double x(double u) => l + u * w;
  double y(double v) => t + v * h;
  if (clockwise) {
    // Reverse of the default cubic segments (control points swapped):
    // Bottom tip → up the left side to the widest point.
    return Path()
      ..moveTo(x(0.5), y(1.0))
      // Bottom tip → left side (reverse of "left side → bottom tip").
      ..cubicTo(x(0.44), y(0.93), x(0.0), y(0.70), x(0.0), y(0.32))
      // Left side → left lobe crown (reverse of "left lobe → left side").
      ..cubicTo(x(0.0), y(0.13), x(0.14), y(0.0), x(0.32), y(0.0))
      // Left lobe crown → centre cleft (reverse of "centre cleft → left").
      ..cubicTo(x(0.40), y(0.0), x(0.47), y(0.05), x(0.5), y(0.15))
      // Centre cleft → right lobe crown (reverse of "right lobe → cleft").
      ..cubicTo(x(0.53), y(0.05), x(0.60), y(0.0), x(0.68), y(0.0))
      // Right lobe crown → right side (reverse of "right side → right lobe").
      ..cubicTo(x(0.86), y(0.0), x(1.0), y(0.13), x(1.0), y(0.32))
      // Right side → bottom tip (reverse of "bottom tip → right side").
      ..cubicTo(x(1.0), y(0.70), x(0.56), y(0.93), x(0.5), y(1.0))
      ..close();
  }
  return Path()
    ..moveTo(x(0.5), y(1.0))
    // Bottom tip → up the right side to the widest point.
    ..cubicTo(x(0.56), y(0.93), x(1.0), y(0.70), x(1.0), y(0.32))
    // Right side → right lobe.
    ..cubicTo(x(1.0), y(0.13), x(0.86), y(0.0), x(0.68), y(0.0))
    // Right lobe crown → centre cleft.
    ..cubicTo(x(0.60), y(0.0), x(0.53), y(0.05), x(0.5), y(0.15))
    // Centre cleft → left lobe crown.
    ..cubicTo(x(0.47), y(0.05), x(0.40), y(0.0), x(0.32), y(0.0))
    // Left lobe → left side.
    ..cubicTo(x(0.14), y(0.0), x(0.0), y(0.13), x(0.0), y(0.32))
    // Left side → bottom tip.
    ..cubicTo(x(0.0), y(0.70), x(0.44), y(0.93), x(0.5), y(1.0))
    ..close();
}

/// Paints the heart into the outer box `Size(size, size)`; the burst may paint
/// outside that box. Fields are public so tests can inspect what was requested.
class NpHeartPainter extends CustomPainter {
  const NpHeartPainter({
    required this.size,
    required this.liked,
    this.trace = 0.0,
    this.burst = 0.0,
    this.clockwise = false,
    this.grey = false,
  });

  /// Outer box edge in logical pixels (the heart itself is smaller, see
  /// [widthFactor] / [heightFactor]).
  final double size;

  /// The CURRENT liked state. True → solid filled (until/unless [trace]
  /// drains it, i.e. the gesture is unliking); false → resting outline (which
  /// [trace] lights up, i.e. the gesture is liking).
  final bool liked;

  /// 0..1 long-press progress (see the file header for the exact contract).
  final double trace;

  /// 0..1 burst clock; 0 or 1 = no burst painted.
  final double burst;

  /// Trace stroke direction: false = bottom tip → right → top → left
  /// (visually counter-clockwise); true = bottom tip → left → top → right
  /// (visually clockwise). Fill, resting outline and burst are unaffected.
  final bool clockwise;

  /// True → paint the neutral grey "cancel like" palette ([npHeartGrey]
  /// outline, [npHeartFillGrey] trace stroke, [npHeartSolidGrey] solid fill)
  /// instead of red. Default false keeps the red heart unchanged. When grey,
  /// the like burst is not painted (burst petals are for likes only).
  final bool grey;

  /// Heart width as a fraction of [size].
  static const double widthFactor = 0.92;

  /// Heart height as a fraction of [size].
  static const double heightFactor = 0.86;

  /// Overall opacity of the thin resting outline.
  static const double restingOpacity = 1.0;

  /// Opacity of the untraced outline while a trace is running.
  static const double dimOpacity = 0.30;

  /// The bright trace stroke is this much thicker than the resting outline.
  static const double traceThickness = 1.15;

  /// Resting outline stroke width for an outer box of [size] logical pixels.
  /// Thin (`size * 0.062` ≈ 2.0 px at a 32 px box, floor 1.6 px) — still much
  /// lighter than the old 2.2–2.6 px ring, but thick enough to read as red on
  /// 1080p TV output.
  static double strokeWidthFor(double size) => math.max(1.6, size * 0.062);

  @override
  void paint(Canvas canvas, Size canvasSize) {
    final box = size > 0 ? size : canvasSize.shortestSide;
    if (box <= 0) return;
    final t = trace.clamp(0.0, 1.0).toDouble();
    final b = burst.clamp(0.0, 1.0).toDouble();
    final path = npHeartPath(
      Rect.fromLTWH(0, 0, box, box),
      clockwise: clockwise,
    );
    final sw = strokeWidthFor(box);
    // Palette: red by default, neutral grey for the "cancel like" gesture.
    final outlineColor = grey ? npHeartGrey : npHeartRed;
    final traceColor = grey ? npHeartFillGrey : npHeartFillRed;
    // A liked heart is always solid red at t = 0: the cancel-like gesture
    // starts from the red heart it is undoing and drains it to grey.
    final solidColor = npHeartRed;

    if (liked) {
      if (t <= 0) {
        // Liked at rest: flat solid fill (red, or the neutral grey solid while
        // the overlay holds after an unliking gesture).
        canvas.drawPath(path, Paint()..color = solidColor);
      } else if (grey) {
        // Cancel-like gesture, symmetric to the like trace: the red solid
        // fill drains away while a bright RED stroke — full at the start —
        // disappears COUNTER-CLOCKWISE from the bottom tip (the remaining arc
        // is drawn along the counter-clockwise path), and the neutral grey
        // outline rises underneath so the heart turns grey. At t = 1 only the
        // resting grey outline is left, matching the held post-cancel state.
        canvas.drawPath(
          path,
          Paint()..color = npHeartRed.withValues(alpha: 1.0 - t),
        );
        _outline(
          canvas,
          path,
          npHeartGrey.withValues(
            alpha: dimOpacity + (restingOpacity - dimOpacity) * t,
          ),
          sw,
        );
        _traceTail(
          canvas,
          path,
          t,
          npHeartFillRed,
          sw * traceThickness,
        );
      } else {
        // Unliking drain (red palette): solid fades out while the bright trace
        // sweeps the edge; the dim outline rises to the resting opacity so
        // that t = 1 looks exactly like the plain resting outline.
        canvas.drawPath(
          path,
          Paint()..color = solidColor.withValues(alpha: 1.0 - t),
        );
        _outline(
          canvas,
          path,
          outlineColor.withValues(
            alpha: dimOpacity + (restingOpacity - dimOpacity) * t,
          ),
          sw,
        );
        _traceStroke(
          canvas,
          path,
          t,
          traceColor.withValues(alpha: 1.0 - t),
          sw * traceThickness,
        );
      }
    } else if (t <= 0) {
      // Resting: a single thin, slightly soft outline.
      _outline(
        canvas,
        path,
        outlineColor.withValues(alpha: restingOpacity),
        sw,
      );
    } else {
      // Liking trace: dim full outline + bright lit segment from the tip,
      // travelling in the path's direction (clockwise when `clockwise`).
      _outline(canvas, path, outlineColor.withValues(alpha: dimOpacity), sw);
      _traceStroke(canvas, path, t, traceColor, sw * traceThickness);
    }

    // Burst petals are for likes only: never painted in the grey palette.
    if (!grey && b > 0 && b < 1) _paintBurst(canvas, box, b);
  }

  void _outline(Canvas canvas, Path path, Color color, double width) {
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  /// Counter-clockwise disappearing stroke: the remaining lit arc is
  /// `[len * t, len]` along the path, so the stroke retreats (is erased) from
  /// the path's start — the bottom tip — towards its end. Used by the
  /// cancel-like gesture (bright red stroke vanishing counter-clockwise).
  void _traceTail(
    Canvas canvas,
    Path path,
    double t,
    Color color,
    double width,
  ) {
    final k = t.clamp(0.0, 1.0).toDouble();
    if (k >= 1) return;
    final it = path.computeMetrics().iterator;
    if (!it.moveNext()) return;
    final metric = it.current;
    final len = metric.length;
    if (len <= 0) return;
    final seg = metric.extractPath(len * k, len);
    canvas.drawPath(
      seg,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  void _traceStroke(
    Canvas canvas,
    Path path,
    double t,
    Color color,
    double width,
  ) {
    if (t <= 0) return;
    // PathMetrics is single-pass: pull the first contour via its iterator.
    // extractPath(0..len*t) walks the path in its own direction, so the lit
    // segment starts at the bottom tip and follows whichever direction the
    // path was built with (`clockwise`).
    final it = path.computeMetrics().iterator;
    if (!it.moveNext()) return;
    final metric = it.current;
    final len = metric.length;
    if (len <= 0) return;
    final seg = metric.extractPath(0, len * t.clamp(0.0, 1.0));
    canvas.drawPath(
      seg,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  /// Expanding ring + eight petals from the heart centre, reaching ~1.6× the
  /// heart box at t = 1 and fading to nothing. Flat colours, no blur/Layer.
  void _paintBurst(Canvas canvas, double box, double t) {
    final c = Offset(box / 2, box / 2);
    final inv = 1.0 - t;
    final k = 1.0 - inv * inv * inv; // easeOutCubic
    final fade = inv;

    final ringR = box * (0.46 + 0.34 * k);
    canvas.drawCircle(
      c,
      ringR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidthFor(box) * 1.3 * fade + 0.4
        ..color = npHeartRed.withValues(alpha: 0.80 * fade),
    );

    for (var i = 0; i < 8; i++) {
      final a = -math.pi / 2 + i * math.pi / 4;
      final d = box * (0.40 + 0.38 * k);
      final p = c + Offset(math.cos(a), math.sin(a)) * d;
      final pr = box * 0.048 * (1.0 - 0.45 * k);
      canvas.drawCircle(
        p,
        pr,
        Paint()
          ..color = (i.isEven ? npHeartFillRed : npHeartRed).withValues(
            alpha: fade,
          ),
      );
    }
  }

  @override
  bool shouldRepaint(covariant NpHeartPainter oldDelegate) =>
      oldDelegate.size != size ||
      oldDelegate.liked != liked ||
      oldDelegate.trace != trace ||
      oldDelegate.burst != burst ||
      oldDelegate.clockwise != clockwise ||
      oldDelegate.grey != grey;
}

/// The Now Playing like heart. [size] is the outer square box; the heart
/// itself is ≈ size × 0.92 wide and ≈ size × 0.86 tall, centred. Pointer-only
/// (tap to toggle); the remote long-press is handled by the page, which drives
/// [trace] and [burst].
class NpHeart extends StatelessWidget {
  const NpHeart({
    super.key,
    required this.size,
    required this.liked,
    this.trace = 0.0,
    this.burst = 0.0,
    this.clockwise = false,
    this.grey = false,
    this.onTap,
  });

  /// Outer box edge in logical pixels.
  final double size;

  /// True → solid filled in [npHeartRed]. The current liked state.
  final bool liked;

  /// 0..1 long-press gesture progress, rising 0 → 1 for both liking and
  /// unliking; 0 = no gesture.
  final double trace;

  /// 0..1 one-shot burst clock when a like lands; 0 (or 1) = none.
  final double burst;

  /// Trace stroke direction; see [NpHeartPainter.clockwise]. Default false
  /// (counter-clockwise, right side first) keeps existing callers unchanged.
  final bool clockwise;

  /// True → neutral grey "cancel like" palette instead of red; see
  /// [NpHeartPainter.grey]. Default false keeps the red heart.
  final bool grey;

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final s = size <= 0 ? 0.0 : size;
    return GestureDetector(
      key: const ValueKey('np-heart'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: s,
        height: s,
        child: CustomPaint(
          key: const ValueKey('np-heart-paint'),
          size: Size(s, s),
          painter: NpHeartPainter(
            size: s,
            liked: liked,
            trace: trace,
            burst: burst,
            clockwise: clockwise,
            grey: grey,
          ),
        ),
      ),
    );
  }
}
