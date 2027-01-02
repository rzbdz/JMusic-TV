// Adapted from AM for TV (MIT) — see THIRD_PARTY_NOTICES.md.
//
// Apple Music–style Now Playing controls pieces (previous-gen Apple look:
// solid fills, no glass, no blur):
//
//   NpProgressLine   bottom persistent progress line. At rest: 3 px
//                    edge-to-edge line at the very bottom, subdued so it only
//                    faintly shows on the dark backdrop: cool grey played
//                    rgb(.80 .84 .90) α .34 over a faint white α .12 track.
//                    Controls shown: elapsed/remaining labels 16 px from the
//                    screen edges, 6 px above the line (white α .70), and the
//                    line steps up a little (same grey α .52, track α .16).
//                    Focused: line grows to a 7 px capsule lifted 10 px off
//                    the edge (150 ms tween, AnimationBehavior.preserve so it
//                    still runs when the TV reports animations disabled) in
//                    near-pure white (played α .96, track α .30, labels white)
//                    with a 14 px white thumb centred on the playhead, at
//                    least 4 px above the bottom edge. Pointer: tap/drag
//                    anywhere on the bottom strip reports the fraction along
//                    the full width (onSeekPreview during, onSeekFraction on
//                    release).
//
//   NpChromeFade     opacity fade helper for the controls chrome: 280 ms in,
//                    360 ms out, Cubic(0.39, 0.575, 0.565, 1), preserve
//                    behaviour, so it still runs on TV (where reduceMotion is
//                    on by default). Keeps the child in the tree so layout
//                    never changes. Optional slide-in.
//
//   NpControlButton  Apple Music rounded-square transport button. Unfocused:
//                    white α .14 fill, white glyph (active → white α .22).
//                    Focused: solid white fill, dark glyph, 1.07 scale
//                    (140 ms easeOutCubic). Press: 0.972 over 80 ms.
//                    `primary` enlarges the glyph (play/pause). `label`
//                    swaps the icon for a glyph (e.g. '译'). `badge` is an
//                    optional overlay widget.
//
//   NpBandIndicator  3-bar "now playing" indicator beside the artist. Runs a
//                    synthetic smooth rhythm on a Ticker while playing. Pause
//                    decays to the rest dots in <= 180 ms and stops the
//                    ticker. Under `reduceMotion` (TV) it still moves: a
//                    periodic timer steps through three bar arrangements (no
//                    ticker). No microphone / spectrum permission is used.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/widgets.dart';

import '../../motion.dart';
import '../../theme.dart';
import '../../ui/icons.dart';

// ───────────── NpProgressLine ─────────────

/// The played-segment tint of the bottom progress line in its resting /
/// controls-shown states: a cool, slightly greyed bluish-white instead of
/// pure white. A pure white at rest (the old α .92) read as a glaring bar
/// over the dark, bottom-vignetted cover backdrop; pulling the channels to
/// 80 / 84 / 90 % grey makes the line sit *in* the backdrop (it only gently
/// lifts the vignette) while the cool bias keeps it looking like light rather
/// than dirt. The focused scrubber returns to [white] so seeking stays easy.
const Color _npProgressRestTint = Color.fromRGBO(204, 214, 230, 1.0);

/// The single source of truth for [NpProgressLine]'s colours.
///
/// Three states, keyed by whether the controls are [shown] and the focus
/// tween `t` (0 = not focused, 1 = scrubber focused, animated over 150 ms by
/// [_NpProgressBodyState] with [AnimationBehavior.preserve]):
///
/// | state            | played                        | track          | time label |
/// |------------------|-------------------------------|----------------|------------|
/// | rest (hidden)    | grey tint α .34               | white α .12    | (hidden)   |
/// | shown, no focus  | grey tint α .52               | white α .16    | white α .70|
/// | focused (`t`=1)  | near-pure white α .96         | white α .30    | white α 1  |
///
/// Rationale for the alphas over the dark bottom vignette (black up to α .45
/// over the bottom 35 % of the screen, plus the blurred cover):
///
/// * Rest: 3 px of played grey at α .34 over near-black composites to about
///   10 % luminance — *faintly* visible, the played fraction still reads
///   against the almost invisible α .12 track (≈ 4 % lift, a ~22-point gap
///   in effective alpha), and it never competes with the lyrics or cover.
/// * Shown: the elapsed / remaining labels appear, so the line steps up
///   (α .34 → .52, track .12 → .16) to relate to them, still well short of
///   the old α .92.
/// * Focused: the line grows to a 7 px lifted capsule with a thumb and
///   interpolates both the tint and the alphas to pure white α .96 / .30 so
///   the seek target is unmistakable. The tint is lerped as a [Color] so
///   mid-tween frames blend smoothly through the same cool grey → white
///   ramp instead of popping.
///
/// Passing [t] = 1 short-circuits to the focused colours; the endpoint
/// alphas are written as literals (not `Color.lerp` of the double alphas) so
/// they stay exact under `closeTo(…, 0.005)` tests.
@visibleForTesting
({Color played, Color track, Color time}) npProgressColors({
  required bool shown,
  required double t,
}) {
  final c = t.clamp(0.0, 1.0).toDouble();
  if (c >= 1.0) {
    // Focused scrubber: bright as before.
    return (
      played: white.withValues(alpha: 0.96),
      track: white.withValues(alpha: 0.30),
      time: white,
    );
  }
  final shownBlend = (shown ? 1.0 : 0.0) * (1.0 - c);
  final playedAlpha = 0.34 + 0.18 * shownBlend + 0.44 * c;
  final trackAlpha = 0.12 + 0.04 * shownBlend + 0.14 * c;
  final timeAlpha = 0.70 + 0.30 * c;
  final playedTint = Color.lerp(_npProgressRestTint, white, c)!;
  return (
    played: playedTint.withValues(alpha: playedAlpha),
    track: white.withValues(alpha: trackAlpha),
    time: white.withValues(alpha: timeAlpha),
  );
}

/// Bottom persistent progress line for the TV Now Playing page.
///
/// Place it flush at the bottom of the page (`Positioned(left: 0, right: 0,
/// bottom: 0)`). The widget owns its invisible hit strip (44 px when [shown],
/// 20 px when hidden) and keeps the line itself at the bottom edge.
class NpProgressLine extends StatelessWidget {
  const NpProgressLine({
    super.key,
    required this.progress,
    required this.elapsedLabel,
    required this.remainingLabel,
    required this.shown,
    required this.focused,
    this.onSeekFraction,
    this.onSeekPreview,
  });

  /// Playhead, 0..1.
  final double progress;

  /// Left label, e.g. `1:23`.
  final String elapsedLabel;

  /// Right label, e.g. `−2:45` (U+2212).
  final String remainingLabel;

  /// Controls visible → labels + tap/drag target, and the line steps up to
  /// the slightly stronger "shown" palette (see [npProgressColors]).
  final bool shown;

  /// Scrubber focused → thicker near-white line + thumb + white labels.
  final bool focused;

  /// Tap / drag release: fraction 0..1 along the full width.
  final ValueChanged<double>? onSeekFraction;

  /// Drag / press preview fraction (null on release).
  final ValueChanged<double?>? onSeekPreview;

  @override
  Widget build(BuildContext context) => _NpProgressBody(
    progress: progress,
    elapsedLabel: elapsedLabel,
    remainingLabel: remainingLabel,
    shown: shown,
    focused: focused,
    onSeekFraction: onSeekFraction,
    onSeekPreview: onSeekPreview,
  );
}

class _NpProgressBody extends StatefulWidget {
  const _NpProgressBody({
    required this.progress,
    required this.elapsedLabel,
    required this.remainingLabel,
    required this.shown,
    required this.focused,
    required this.onSeekFraction,
    required this.onSeekPreview,
  });

  final double progress;
  final String elapsedLabel;
  final String remainingLabel;
  final bool shown;
  final bool focused;
  final ValueChanged<double>? onSeekFraction;
  final ValueChanged<double?>? onSeekPreview;

  @override
  State<_NpProgressBody> createState() => _NpProgressBodyState();
}

class _NpProgressBodyState extends State<_NpProgressBody>
    with SingleTickerProviderStateMixin {
  static const Duration _grow = Duration(milliseconds: 150);
  static const double _shownHeight = 44.0;
  static const double _hiddenHeight = 20.0;
  static const double _labelInset = 16.0;
  static const double _thumb = 14.0;

  late final AnimationController _focusC = AnimationController(
    vsync: this,
    value: widget.focused ? 1.0 : 0.0,
    animationBehavior: AnimationBehavior.preserve,
  );

  /// Last previewed fraction while a press / drag is in flight.
  double? _scrub;

  @override
  void didUpdateWidget(_NpProgressBody old) {
    super.didUpdateWidget(old);
    _syncFocus();
  }

  void _syncFocus() {
    final target = widget.focused ? 1.0 : 0.0;
    if (_focusC.value != target && !_focusC.isAnimating) {
      _focusC.animateTo(target, duration: _grow, curve: Curves.easeOutCubic);
    } else if (_focusC.isAnimating) {
      // Focus toggled mid-tween: retarget from the current value.
      final heading = _focusC.status == AnimationStatus.forward;
      if ((heading && target == 0.0) || (!heading && target == 1.0)) {
        _focusC.animateTo(target, duration: _grow, curve: Curves.easeOutCubic);
      }
    }
  }

  @override
  void dispose() {
    _focusC.dispose();
    super.dispose();
  }

  double _frac(double dx, double width) {
    if (!(width > 0)) return 0;
    return (dx / width).clamp(0.0, 1.0).toDouble();
  }

  void _preview(double f) {
    _scrub = f;
    widget.onSeekPreview?.call(f);
  }

  void _commit(double? f) {
    _scrub = null;
    if (f == null) {
      widget.onSeekPreview?.call(null);
      return;
    }
    widget.onSeekFraction?.call(f);
    widget.onSeekPreview?.call(null);
  }

  @override
  Widget build(BuildContext context) {
    final stripH = widget.shown ? _shownHeight : _hiddenHeight;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : (MediaQuery.maybeSizeOf(context)?.width ?? 0.0);
        final f = widget.progress.isFinite
            ? widget.progress.clamp(0.0, 1.0).toDouble()
            : 0.0;
        final strip = AnimatedBuilder(
          animation: _focusC,
          builder: (context, _) {
            final t = _focusC.value;
            final lineH = 3.0 + 4.0 * t;
            final lineBottom = 10.0 * t;
            final labelBottom = lineBottom + lineH + 6.0;
            final colors = npProgressColors(shown: widget.shown, t: t);
            final timeColor = colors.time;
            final trackColor = colors.track;
            final playedColor = colors.played;
            final radius = BorderRadius.circular(lineH / 2 * t);
            final labelStyle = ts(
              16,
              w: w700,
              c: timeColor,
              tnum: true,
              h: 1.0,
            ).copyWith(shadows: _npTextShadow);
            final thumbLeft = (f * width - _thumb / 2)
                .clamp(0.0, math.max(0.0, width - _thumb))
                .toDouble();
            final thumbBottom = math.max(
              4.0,
              lineBottom + lineH / 2 - _thumb / 2,
            );
            return SizedBox(
              key: const ValueKey('np-progress'),
              width: width,
              height: stripH,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  if (widget.shown)
                    Positioned(
                      left: _labelInset,
                      bottom: labelBottom,
                      child: Text(
                        widget.elapsedLabel,
                        key: const ValueKey('np-progress-elapsed'),
                        style: labelStyle,
                        maxLines: 1,
                        softWrap: false,
                      ),
                    ),
                  if (widget.shown)
                    Positioned(
                      right: _labelInset,
                      bottom: labelBottom,
                      child: Text(
                        widget.remainingLabel,
                        key: const ValueKey('np-progress-remaining'),
                        style: labelStyle,
                        maxLines: 1,
                        softWrap: false,
                      ),
                    ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: lineBottom,
                    height: lineH,
                    child: SizedBox(
                      key: const ValueKey('np-progress-line'),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: trackColor,
                              borderRadius: radius,
                            ),
                          ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor: f,
                              heightFactor: 1,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: playedColor,
                                  borderRadius: radius,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (widget.focused)
                    Positioned(
                      left: thumbLeft,
                      bottom: thumbBottom,
                      width: _thumb,
                      height: _thumb,
                      child: Opacity(
                        opacity: ((t - 0.5) / 0.5).clamp(0.0, 1.0).toDouble(),
                        child: const DecoratedBox(
                          key: ValueKey('np-progress-thumb'),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        );
        if (!widget.shown) return strip;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _preview(_frac(d.localPosition.dx, width)),
          onTapUp: (d) => _commit(_frac(d.localPosition.dx, width)),
          onTapCancel: () {
            // A drag took over: the drag handlers own the preview now.
          },
          onHorizontalDragStart: (d) =>
              _preview(_frac(d.localPosition.dx, width)),
          onHorizontalDragUpdate: (d) =>
              _preview(_frac(d.localPosition.dx, width)),
          onHorizontalDragEnd: (_) => _commit(_scrub),
          onHorizontalDragCancel: () {
            // Only a real scrub has something to clear: when a tap wins the
            // arena the rejected drag recognizer cancels before onTapDown.
            if (_scrub == null) return;
            _scrub = null;
            widget.onSeekPreview?.call(null);
          },
          child: strip,
        );
      },
    );
  }
}

const List<Shadow> _npTextShadow = [
  Shadow(color: Color(0x59000000), blurRadius: 8, offset: Offset(0, 2)),
];

// ───────────── NpChromeFade ─────────────

/// Opacity fade for the Now Playing controls chrome.
///
/// The child always stays in the tree (so layout never jumps); only opacity
/// (and an optional vertical slide) animates. Fade-in 280 ms, fade-out 360 ms,
/// `Cubic(0.39, 0.575, 0.565, 1)`, with [AnimationBehavior.preserve] so the
/// fade still runs on TV where [reduceMotion] is on by default and the system
/// may report animations disabled. While hidden the child ignores pointers.
class NpChromeFade extends StatelessWidget {
  const NpChromeFade({
    super.key,
    required this.visible,
    required this.child,
    this.slide = 0,
  });

  /// Whether the chrome is shown.
  final bool visible;

  /// Content that stays mounted either way.
  final Widget child;

  /// Vertical slide (logical px) on enter: translates from +[slide] (below)
  /// to 0. 0 disables the slide.
  final double slide;

  @override
  Widget build(BuildContext context) =>
      _NpChromeFadeBody(visible: visible, slide: slide, child: child);
}

const Curve _npChromeCurve = Cubic(0.39, 0.575, 0.565, 1);
const Duration _npChromeIn = Duration(milliseconds: 280);
const Duration _npChromeOut = Duration(milliseconds: 360);

class _NpChromeFadeBody extends StatefulWidget {
  const _NpChromeFadeBody({
    required this.visible,
    required this.slide,
    required this.child,
  });

  final bool visible;
  final double slide;
  final Widget child;

  @override
  State<_NpChromeFadeBody> createState() => _NpChromeFadeBodyState();
}

class _NpChromeFadeBodyState extends State<_NpChromeFadeBody>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    value: widget.visible ? 1.0 : 0.0,
    animationBehavior: AnimationBehavior.preserve,
  );

  @override
  void didUpdateWidget(_NpChromeFadeBody old) {
    super.didUpdateWidget(old);
    final target = widget.visible ? 1.0 : 0.0;
    if (widget.visible != old.visible) {
      _c.animateTo(
        target,
        duration: widget.visible ? _npChromeIn : _npChromeOut,
        curve: _npChromeCurve,
      );
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final t = _c.value;
        Widget out = Opacity(opacity: t, child: child);
        if (widget.slide != 0) {
          out = Transform.translate(
            offset: Offset(0, widget.slide * (1 - t)),
            child: out,
          );
        }
        return IgnorePointer(ignoring: !widget.visible, child: out);
      },
    );
  }
}

// ───────────── NpControlButton ─────────────

const Color _npButtonFocusedInk = Color(0xFF141416);
const Color _npButtonAccent = Color(0xFFFA2D55);

/// Apple Music–style rounded-square transport button.
///
/// * Unfocused: white α .14 fill (hover .20, [active] .22), white glyph.
/// * Focused: solid white fill, dark glyph (`0xFF141416`), 1.07 scale over
///   140 ms easeOutCubic. The white fill is the focus state — no focus ring,
///   no tray/background container.
/// * Press: 0.972 scale over 80 ms.
/// * [primary] (play/pause): larger glyph.
/// * [active] + focused: a small accent dot under the glyph keeps the
///   toggled-on state readable on the white fill.
/// * [label]: glyph text shown instead of [icon] (e.g. the 译 button).
/// * [badge]: optional overlay widget pinned to the top-right corner.
///
/// Focus / press tweens use [AnimationBehavior.preserve], so they still run
/// on TV (where [reduceMotion] is on by default and the system may report
/// animations disabled). The button scales up past its box, so the row must
/// not clip.
class NpControlButton extends StatelessWidget {
  const NpControlButton({
    super.key,
    required this.icon,
    required this.size,
    required this.focused,
    this.active = false,
    this.primary = false,
    this.badge,
    this.onTap,
    this.label,
  });

  /// Icon name for [Ico] (e.g. 'play', 'pause', 'previous', 'next', 'queue').
  final String icon;

  /// Side of the square button (logical px).
  final double size;

  /// Whether this button holds the focus.
  final bool focused;

  /// Toggled on (e.g. shuffle on, translation on).
  final bool active;

  /// Play/pause: larger glyph.
  final bool primary;

  /// Optional overlay widget drawn at the top-right corner of the button.
  final Widget? badge;

  /// Pointer / OK activation.
  final VoidCallback? onTap;

  /// Glyph text shown instead of [icon] (e.g. '译').
  final String? label;

  @override
  Widget build(BuildContext context) => _NpControlButtonBody(
    icon: icon,
    size: size,
    focused: focused,
    active: active,
    primary: primary,
    badge: badge,
    onTap: onTap,
    label: label,
  );
}

class _NpControlButtonBody extends StatefulWidget {
  const _NpControlButtonBody({
    required this.icon,
    required this.size,
    required this.focused,
    required this.active,
    required this.primary,
    required this.badge,
    required this.onTap,
    required this.label,
  });

  final String icon;
  final double size;
  final bool focused;
  final bool active;
  final bool primary;
  final Widget? badge;
  final VoidCallback? onTap;
  final String? label;

  @override
  State<_NpControlButtonBody> createState() => _NpControlButtonBodyState();
}

class _NpControlButtonBodyState extends State<_NpControlButtonBody>
    with TickerProviderStateMixin {
  static const Duration _focusDur = Duration(milliseconds: 140);
  static const Duration _pressDur = Duration(milliseconds: 80);
  static const double _focusScale = 0.07;
  static const double _pressScale = 0.028; // 1 − 0.028 = 0.972

  late final AnimationController _focusC = AnimationController(
    vsync: this,
    value: widget.focused ? 1.0 : 0.0,
    animationBehavior: AnimationBehavior.preserve,
  );
  late final AnimationController _pressC = AnimationController(
    vsync: this,
    animationBehavior: AnimationBehavior.preserve,
  );
  bool _hover = false;

  @override
  void didUpdateWidget(_NpControlButtonBody old) {
    super.didUpdateWidget(old);
    final target = widget.focused ? 1.0 : 0.0;
    if (widget.focused != old.focused) {
      _focusC.animateTo(
        target,
        duration: _focusDur,
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _focusC.dispose();
    _pressC.dispose();
    super.dispose();
  }

  void _press(bool down) {
    _pressC.animateTo(down ? 1.0 : 0.0, duration: _pressDur);
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final radius = size * 0.22;
    return MouseRegion(
      cursor: widget.onTap == null
          ? MouseCursor.defer
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _press(true),
        onTapUp: (_) => _press(false),
        onTapCancel: () => _press(false),
        onTap: widget.onTap,
        child: AnimatedBuilder(
          animation: Listenable.merge([_focusC, _pressC]),
          builder: (context, _) {
            final t = _focusC.value;
            final scale =
                (1 + _focusScale * t) * (1 - _pressScale * _pressC.value);
            final unfocusedFill = wa(
              widget.active ? 0.22 : (_hover ? 0.20 : 0.14),
            );
            final fill = Color.lerp(unfocusedFill, white, t)!;
            final ink = Color.lerp(white, _npButtonFocusedInk, t)!;
            final glyphSize = size * (widget.primary ? 0.62 : 0.52);
            return Transform.scale(
              key: const ValueKey('np-control-scale'),
              scale: scale,
              child: SizedBox(
                width: size,
                height: size,
                child: Stack(
                  alignment: Alignment.center,
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: DecoratedBox(
                        key: const ValueKey('np-control-fill'),
                        decoration: squircle(radius, color: fill),
                      ),
                    ),
                    if (widget.label != null)
                      CjkText(
                        widget.label!,
                        style: ts(glyphSize, w: w800, c: ink, h: 1.0),
                      )
                    else
                      Ico(widget.icon, size: glyphSize, color: ink),
                    if (widget.focused && widget.active)
                      Positioned(
                        bottom: size * 0.1,
                        child: DecoratedBox(
                          key: const ValueKey('np-control-active-dot'),
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: _npButtonAccent,
                          ),
                          child: SizedBox(width: 5, height: 5),
                        ),
                      ),
                    if (widget.badge != null)
                      Positioned(
                        right: 3,
                        top: 3,
                        child: IgnorePointer(child: widget.badge!),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

// ───────────── NpBandIndicator ─────────────

/// The three bar-level arrangements (0..1 above the rest dot height) that
/// [NpBandIndicator] cycles through while playing under [reduceMotion] (the
/// TV default): a low-frame-cost "equaliser" that steps between three
/// distinct shapes on a timer (no ticker, no per-frame repaint). Paused shows
/// three equal dots instead (the bars shrink to the rest height, like am_atv's
/// indicator decaying on pause).
@visibleForTesting
const List<List<double>> npBandArrangements = [
  [0.55, 0.90, 0.40],
  [0.90, 0.35, 0.75],
  [0.30, 0.70, 1.00],
];

/// Step interval between [npBandArrangements] while playing under
/// [reduceMotion].
@visibleForTesting
const Duration npBandCyclePeriod = Duration(milliseconds: 420);

/// Static bar levels (0..1 above the rest dot height) used by
/// [NpBandIndicator] when no ticker runs: the first arrangement while
/// playing under [reduceMotion] (the page then steps through
/// [npBandArrangements] every [npBandCyclePeriod]), and three equal dots
/// when paused.
@visibleForTesting
List<double> npBandStaticLevels({required bool playing}) =>
    playing ? npBandArrangements[0] : const [0.0, 0.0, 0.0];

/// Synthetic "now playing" bar levels for [NpBandIndicator] (0..1 above the
/// rest height). Three unrelated sine mixes so the bars never move in
/// step and the pattern does not read as a short loop.
@visibleForTesting
double npBandSyntheticLevel(int band, double clockMs) {
  const loopMs = 50400.0; // every period divides this, so the wrap is seamless
  const slowPeriodMs = [1400.0, 1050.0, 1200.0];
  const fastPeriodMs = [560.0, 420.0, 360.0];
  const phase = [0.0, 2.1, 4.2];
  final c = clockMs % loopMs;
  final slow = math.sin(2 * math.pi * c / slowPeriodMs[band] + phase[band]);
  final fast = math.sin(
    2 * math.pi * c / fastPeriodMs[band] + phase[band] * 1.7,
  );
  final level = (0.46 + 0.26 * slow + 0.18 * fast).clamp(0.08, 0.92);
  return ((level - 0.08) / (0.92 - 0.08)).clamp(0.0, 1.0).toDouble();
}

/// Three-bar "now playing" indicator shown right of the artist name.
///
/// While [playing] and motion is enabled, three rounded bars (each `size/5`
/// wide, with `size/5` gaps) move on a synthetic smooth rhythm driven by a
/// [Ticker]: slow periods 1400/1050/1200 ms, fast 560/420/360 ms, phases
/// 0/2.1/4.2, level `0.46 + 0.26·slow + 0.18·fast`. Bar height runs from 15 %
/// (rest dashes) to 100 %. On pause the bars decay to the rest dashes within
/// 180 ms and the ticker stops. Under [reduceMotion] (TV default) the bars
/// still move while playing: no ticker, instead a periodic timer steps
/// through the three [npBandArrangements] every [npBandCyclePeriod] so the
/// indicator visibly "dances" at a tiny repaint cost; paused shows three
/// rest dots and the timer stops.
class NpBandIndicator extends StatefulWidget {
  const NpBandIndicator({
    super.key,
    required this.playing,
    this.size = 16,
    this.color,
  });

  /// Whether music is playing.
  final bool playing;

  /// Square edge of the indicator (logical px).
  final double size;

  /// Bar colour; defaults to white α .76.
  final Color? color;

  @override
  State<NpBandIndicator> createState() => _NpBandIndicatorState();
}

class _NpBandIndicatorState extends State<NpBandIndicator>
    with SingleTickerProviderStateMixin {
  /// Paused height of each bar as a fraction of the box: 0.20 × 16 px =
  /// 3.2 px, the bar's own width → three round dots.
  static const double _restFraction = 0.20;
  static const double _loopMs = 50400.0;

  final List<double> _level = [0.0, 0.0, 0.0];
  final ValueNotifier<int> _repaint = ValueNotifier<int>(0);
  late final Ticker _ticker = createTicker(_onTick);
  Duration? _last;
  double _clockMs = 0;

  // reduceMotion path: steps through [npBandArrangements] on a timer.
  Timer? _cycleTimer;
  int _cycleIndex = 0;
  bool _wasPlaying = false;

  bool get _animated => widget.playing && !reduceMotion;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(NpBandIndicator old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _stopCycle();
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  void _stopCycle() {
    _cycleTimer?.cancel();
    _cycleTimer = null;
  }

  void _sync() {
    final started = widget.playing && !_wasPlaying;
    _wasPlaying = widget.playing;
    if (started) _cycleIndex = 0;
    if (_animated) {
      // Ticker runs while playing with motion enabled, starting from whatever
      // the bars currently show.
      _stopCycle();
      if (!_ticker.isActive) {
        _last = null;
        _ticker.start();
      }
      return;
    }
    if (widget.playing) {
      // Playing under reduceMotion: no ticker; step through the three
      // arrangements on a timer so the bars still visibly move.
      _stopTicker();
      if (_cycleTimer == null) {
        _setLevels(npBandArrangements[_cycleIndex]);
        _cycleTimer = Timer.periodic(npBandCyclePeriod, (_) {
          _cycleIndex = (_cycleIndex + 1) % npBandArrangements.length;
          _setLevels(npBandArrangements[_cycleIndex]);
        });
      } else if (started) {
        _setLevels(npBandArrangements[_cycleIndex]);
      }
      return;
    }
    _stopCycle();
    if (reduceMotion) {
      _stopTicker();
      _setLevels(npBandStaticLevels(playing: false));
      return;
    }
    // Paused with motion enabled: keep ticking only while the bars still have
    // something to decay; the tick callback stops the ticker at zero (three
    // dots).
    final any = _level[0] > 0 || _level[1] > 0 || _level[2] > 0;
    if (any) {
      if (!_ticker.isActive) {
        _last = null;
        _ticker.start();
      }
    } else {
      _stopTicker();
      _setLevels(npBandStaticLevels(playing: false));
    }
  }

  void _stopTicker() {
    if (_ticker.isActive) _ticker.stop();
    _last = null;
  }

  void _setLevels(List<double> v) {
    var changed = false;
    for (var i = 0; i < 3; i++) {
      if (_level[i] != v[i]) {
        _level[i] = v[i];
        changed = true;
      }
    }
    if (changed) _repaint.value++;
  }

  void _onTick(Duration elapsed) {
    final last = _last;
    final dt = last == null ? 16.667 : (elapsed - last).inMicroseconds / 1000.0;
    _last = elapsed;
    final dtc = dt.clamp(0.0, 50.0).toDouble();
    if (dtc <= 0) return;
    if (_animated) {
      _clockMs = (_clockMs + dtc) % _loopMs;
      final attack = 1 - math.exp(-dtc / 40.0);
      final release = 1 - math.exp(-dtc / 100.0);
      for (var i = 0; i < 3; i++) {
        final target = npBandSyntheticLevel(i, _clockMs);
        final cur = _level[i];
        final next = cur + (target - cur) * (target > cur ? attack : release);
        _level[i] = (target - next).abs() < 0.001 ? target : next;
      }
      _repaint.value++;
      return;
    }
    // Pause: decay to the rest dots in <= 180 ms, then stop.
    var any = false;
    for (var i = 0; i < 3; i++) {
      final v = _level[i] - dtc / 180.0;
      _level[i] = v > 0 ? v : 0.0;
      if (_level[i] > 0) any = true;
    }
    _repaint.value++;
    if (!any) {
      _stopTicker();
      _setLevels(npBandStaticLevels(playing: widget.playing));
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? wa(0.76);
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: NpBandPainter(
            levels: _level,
            color: color,
            restFraction: _restFraction,
            repaint: _repaint,
          ),
        ),
      ),
    );
  }
}

/// Paints [NpBandIndicator]'s three bars. [levels] is read live on every
/// repaint (0 = 15 % rest dashes … 1 = full height).
class NpBandPainter extends CustomPainter {
  NpBandPainter({
    required this.levels,
    required this.color,
    this.restFraction = 0.15,
    super.repaint,
  });

  final List<double> levels;
  final Color color;
  final double restFraction;

  @override
  void paint(Canvas canvas, Size size) {
    final barW = size.width / 5;
    final gap = size.width / 5;
    final paint = Paint()..color = color;
    for (var i = 0; i < 3; i++) {
      final amount = levels[i].clamp(0.0, 1.0).toDouble();
      final frac = restFraction + (1 - restFraction) * amount;
      final h = size.height * frac;
      final rect = Rect.fromLTWH(i * (barW + gap), size.height - h, barW, h);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(barW / 2)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(NpBandPainter old) =>
      old.color != color ||
      old.restFraction != restFraction ||
      !identical(old.levels, levels);
}
