// Apple Music–style "fancy floating mask" shown while a long-press like /
// unlike gesture is held on the TV Now Playing page.
//
// Pure: no controllers, no tickers, no implicit animations. Every bit of
// motion comes from the values the page passes in, so the overlay never
// schedules frames when the page is idle. It is intentionally NOT gated by
// `reduceMotion`: this is a user-initiated gesture (the page's own
// AnimationControllers use AnimationBehavior.preserve).

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'np_heart.dart';

/// Lens diameter as a fraction of the available height (≈432 at 720).
const double npLikeLensDiameterFactor = 0.6;

/// Backdrop blur sigma of the frosted lens.
const double npLikeLensBlurSigma = 28;

/// Upper bound for the big floating heart's box edge, in logical pixels.
const double npLikeBigHeartSize = 200;

/// Lower / upper clamp for the lens diameter (logical pixels).
const double npLikeLensMinDiameter = 260;
const double npLikeLensMaxDiameter = 460;

/// Big heart box edge as a fraction of the lens diameter.
const double npLikeHeartToLensFactor = 0.46;

/// Page scrim at full [NpLikeOverlay.appear] (`#000000` at α 0x59 ≈ 0.35).
const Color npLikeScrimColor = Color(0x59000000);

/// Translucent white tint inside the lens (`#FFFFFF` at α 0x0F ≈ 0.06).
const Color npLikeLensTint = Color(0x0FFFFFFF);

/// Thin white ring around the lens (`#FFFFFF` at α 0x1F ≈ 0.12).
const Color npLikeLensRingColor = Color(0x1FFFFFFF);

/// Stroke width of the lens ring, logical pixels.
const double npLikeLensRingWidth = 1.5;

/// Start scale of the overlay as it appears (0 → 1 eases to 1.0).
const double npLikeAppearStartScale = 0.86;

/// Full-screen dim + centred frosted lens + big floating heart for the
/// long-press like gesture.
///
/// Mount as a direct child of the page's `Stack`, ABOVE the page content:
///
/// ```dart
/// Stack(children: [
///   pageContent,
///   NpLikeOverlay(
///     key: const ValueKey('tv-np-like-overlay'),
///     appear: _overlayAppear.value,   // 0..1
///     progress: _likeFill.value,      // 0..1 raw hold progress
///     liked: app.isLiked,             // CURRENT app state before the toggle
///     burst: burst >= 1 ? 0.0 : burst,// 0..1 burst clock
///     grey: _unlikeGesture,           // true for the whole unliking gesture
///   ),
/// ])
/// ```
///
/// It returns `Positioned.fill(...)` itself, so the parent must be a `Stack`
/// (any size; it fills the stack). It is wrapped in `IgnorePointer`, so it
/// never steals focus / pointer events from the page below.
///
/// [liked] is the CURRENT liked state (`app.isLiked`), NOT the target:
///   · liked == false → the gesture is LIKING: the heart is the dim outline and
///     [progress] lights the bright red trace CLOCKWISE from the bottom tip.
///   · liked == true  → the gesture is UNLIKING: the solid fill drains while
///     the bright trace sweeps COUNTER-CLOCKWISE from the bottom tip.
/// These are exactly [NpHeartPainter]'s semantics, so the big heart is just
/// `NpHeartPainter(liked: liked, trace: progress, burst: burst,
/// clockwise: !liked, grey: grey)`.
///
/// Completion: once the toggle lands pass the NEW state and reset progress,
/// i.e. liking done → `liked: true, progress: 0, burst: 0→1` (solid fill +
/// burst); unliking done → `liked: false, progress: 0` (resting outline).
///
/// [grey] selects the neutral "cancel like" palette for the whole unliking
/// gesture. The page keeps it true from the moment the unlike gesture starts
/// (liked == true) until the overlay closes, so the draining fill, the
/// counter-clockwise trace AND the resting outline held after the cancel
/// completes (liked == false, progress == 0 during the overlay's hold) are
/// all grey instead of red. With `grey == true` the big heart is painted
/// grey with `clockwise: false` (counter-clockwise); with `grey == false`
/// (default) it is the red heart with `clockwise: !liked` — exactly the
/// original look. Like bursts are never painted grey ([NpHeartPainter.grey]).
///
/// All inputs are clamped, so out-of-range animation values are safe.
class NpLikeOverlay extends StatelessWidget {
  const NpLikeOverlay({
    super.key,
    required this.appear,
    required this.progress,
    required this.liked,
    required this.burst,
    this.grey = false,
  });

  /// 0..1 fade/scale-in of the whole overlay; 0 = fully hidden (nothing is
  /// painted, not even the backdrop blur). Scrim alpha, lens opacity and the
  /// 0.86 → 1.0 easeOutCubic scale all follow it.
  final double appear;

  /// 0..1 raw trace progress of the long-press hold (rising 0 → 1 for both
  /// liking and unliking). Forwarded verbatim to [NpHeartPainter.trace].
  final double progress;

  /// CURRENT app liked state (`app.isLiked`): false = gesture is liking
  /// (clockwise trace), true = gesture is unliking (counter-clockwise trace).
  final bool liked;

  /// 0..1 burst clock, forwarded to [NpHeartPainter.burst].
  final double burst;

  /// True for the whole UNLIKING gesture (from the moment it starts until the
  /// overlay closes, including the resting outline held after the cancel
  /// landed): the big heart uses the neutral grey palette and always traces
  /// counter-clockwise ([NpHeartPainter.clockwise] false). False (default) =
  /// the red heart, clockwise trace when liking. The page passes
  /// `grey: _unlikeGesture`.
  final bool grey;

  @override
  Widget build(BuildContext context) {
    final a = appear.clamp(0.0, 1.0).toDouble();
    final p = progress.clamp(0.0, 1.0).toDouble();
    final b = burst.clamp(0.0, 1.0).toDouble();
    return Positioned.fill(
      child: IgnorePointer(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final height = constraints.hasBoundedHeight && constraints.maxHeight > 0
                ? constraints.maxHeight
                : 720.0;
            final diameter = (height * npLikeLensDiameterFactor)
                .clamp(npLikeLensMinDiameter, npLikeLensMaxDiameter)
                .toDouble();
            final heartSize =
                math.min(diameter * npLikeHeartToLensFactor, npLikeBigHeartSize);
            final ease = Curves.easeOutCubic.transform(a);
            final scale = npLikeAppearStartScale +
                (1.0 - npLikeAppearStartScale) * ease;

            return Stack(
              fit: StackFit.expand,
              children: [
                // Mild scrim over the whole page; its alpha follows `appear`
                // (0 → nothing painted).
                ColoredBox(
                  key: const ValueKey('np-like-scrim'),
                  color: npLikeScrimColor.withValues(
                    alpha: npLikeScrimColor.a * a,
                  ),
                ),
                Center(
                  child: Transform.scale(
                    key: const ValueKey("np-like-scale"),
                    scale: scale,
                    child: Opacity(
                      key: const ValueKey("np-like-opacity"),
                      // Opacity 0 skips painting the subtree entirely, so at
                      // appear == 0 the BackdropFilter does not blur the page.
                      opacity: a,
                      child: SizedBox(
                        key: const ValueKey('np-like-lens'),
                        width: diameter,
                        height: diameter,
                        child: ClipOval(
                          child: BackdropFilter(
                            filter: ui.ImageFilter.blur(
                              sigmaX: npLikeLensBlurSigma,
                              sigmaY: npLikeLensBlurSigma,
                            ),
                            child: CustomPaint(
                              foregroundPainter:
                                  const _NpLikeLensRingPainter(),
                              child: ColoredBox(
                                color: npLikeLensTint,
                                child: Center(
                                  child: CustomPaint(
                                    key: const ValueKey(
                                      'np-like-heart-paint',
                                    ),
                                    size: Size.square(heartSize),
                                    painter: NpHeartPainter(
                                      size: heartSize,
                                      liked: liked,
                                      trace: p,
                                      burst: b,
                                      // Unliking gesture: grey, counter-
                                      // clockwise. Otherwise the original red
                                      // heart (clockwise while liking).
                                      clockwise: grey ? false : !liked,
                                      grey: grey,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Thin white ring painted just inside the lens edge (the ClipOval would cut
/// half of a decorated border, so draw it inset by half the stroke width).
class _NpLikeLensRingPainter extends CustomPainter {
  const _NpLikeLensRingPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.min(size.width, size.height) / 2;
    if (r <= npLikeLensRingWidth) return;
    canvas.drawCircle(
      Offset(size.width / 2, size.height / 2),
      r - npLikeLensRingWidth / 2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = npLikeLensRingWidth
        ..color = npLikeLensRingColor,
    );
  }

  @override
  bool shouldRepaint(covariant _NpLikeLensRingPainter oldDelegate) => false;
}
