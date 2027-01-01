// Adapted from AM for TV (MIT) — see THIRD_PARTY_NOTICES.md.

// Cover artwork for TV Now Playing: rounded rectangle, soft shadow, smooth
// crossfade between tracks, and a play/pause scale.

import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../motion.dart';
import '../../theme.dart' show ba, wa;
import '../../ui/icons.dart' show Cover;

/// Crossfade duration when the track changes (am_atv Artwork.kt:253).
const int _kFadeMs = 360;

/// Play/pause scale duration (am_atv MotionTokens.ArtworkCardScaleDurationMillis).
const int _kScaleMs = 300;

/// Clamp for the corner radius in logical px.
const double _kMinRadius = 10;
const double _kMaxRadius = 24;

/// Corner radius for a square cover of [size]: `size * radiusFactor`,
/// clamped to 10..24 px. 268 px × 0.055 ≈ 15 px.
double npCoverRadius(double size, double radiusFactor) =>
    (size * radiusFactor).clamp(_kMinRadius, _kMaxRadius).toDouble();

/// 1 - (1 - t)^2.4 — Android `DecelerateInterpolator(1.2)` (am_atv
/// `ArtworkCardDecelerateFactor`).
class _DecelerateCurve extends Curve {
  const _DecelerateCurve();

  @override
  double transformInternal(double t) => 1.0 - math.pow(1.0 - t, 2.4);
}

/// 1.0 at rest, 0.95 (controls shown + playing) and 0.91 (paused) — the
/// artwork is drawn scaled about its centre, and the layout box is [size].
class NpCoverArt extends StatefulWidget {
  const NpCoverArt({
    super.key,
    required this.coverId,
    required this.size,
    required this.scale,
    this.radiusFactor = 0.055,
    this.shadow = true,
    this.onTap,
  });

  /// Track.cover.
  final String coverId;

  /// Layout box (square), logical px.
  final double size;

  /// Target artwork scale (1.0 / 0.95 / 0.91 …). Changes animate from the
  /// centre over ~300 ms with a decelerate curve.
  final double scale;

  /// Corner radius = `size * radiusFactor`, clamped to 10..24 px.
  final double radiusFactor;

  /// Soft drop shadow behind the artwork.
  final bool shadow;

  /// Optional tap on the artwork (e.g. to show/hide controls on touch).
  final VoidCallback? onTap;

  @override
  State<NpCoverArt> createState() => _NpCoverArtState();
}

class _NpCoverArtState extends State<NpCoverArt> with TickerProviderStateMixin {
  static const Curve _scaleCurve = _DecelerateCurve();

  // AnimationBehavior.preserve so the scale still runs its full 300 ms on TV
  // where the system reports animations disabled; reduceMotion collapses it
  // to zero instead.
  late final AnimationController _scaleCtrl = AnimationController(
    vsync: this,
    duration: motionMs(_kScaleMs),
    animationBehavior: AnimationBehavior.preserve,
    value: 1,
  );

  // Outgoing cover stays opaque underneath; the incoming one fades 0 → 1.
  late final AnimationController _fadeCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: _kFadeMs),
    animationBehavior: AnimationBehavior.preserve,
    value: 1,
  );

  late final CurvedAnimation _fade = CurvedAnimation(
    parent: _fadeCtrl,
    curve: Curves.easeOutCubic,
  );

  double _scaleFrom = 1;
  double _scaleTo = 1;

  String _current = '';
  String? _previous;

  @override
  void initState() {
    super.initState();
    _scaleFrom = _scaleTo = widget.scale;
    _current = widget.coverId;
    _fadeCtrl.addStatusListener(_onFadeStatus);
  }

  @override
  void dispose() {
    _fadeCtrl.removeStatusListener(_onFadeStatus);
    _fade.dispose();
    _scaleCtrl.dispose();
    _fadeCtrl.dispose();
    super.dispose();
  }

  void _onFadeStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _previous != null) {
      setState(() => _previous = null);
    }
  }

  double get _shownScale =>
      _scaleFrom +
      (_scaleTo - _scaleFrom) * _scaleCurve.transform(_scaleCtrl.value);

  @override
  void didUpdateWidget(NpCoverArt old) {
    super.didUpdateWidget(old);
    if (widget.scale != old.scale) {
      _scaleFrom = _shownScale;
      _scaleTo = widget.scale;
      if (reduceMotion) {
        _scaleCtrl.stop();
        _scaleCtrl.value = 1;
      } else {
        _scaleCtrl.duration = motionMs(_kScaleMs);
        _scaleCtrl.forward(from: 0);
      }
    }
    if (widget.coverId != old.coverId) {
      if (reduceMotion) {
        // reduceMotion: instant swap, no crossfade.
        _fadeCtrl.stop();
        _fadeCtrl.value = 1;
        _previous = null;
        _current = widget.coverId;
      } else {
        _previous = _current;
        _current = widget.coverId;
        _fadeCtrl.duration = const Duration(milliseconds: _kFadeMs);
        _fadeCtrl.forward(from: 0);
      }
    } else if (reduceMotion && _previous != null) {
      // Preference switched on while a crossfade was in flight.
      _fadeCtrl.stop();
      _fadeCtrl.value = 1;
      _previous = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final radius = npCoverRadius(size, widget.radiusFactor);
    final previous = _previous;
    final layers = <Widget>[
      if (previous != null)
        KeyedSubtree(
          key: const ValueKey('np-cover-layer-0'),
          child: _CoverLayer(
            coverId: previous,
            size: size,
            radius: radius,
            shadow: widget.shadow,
          ),
        ),
      KeyedSubtree(
        key: ValueKey(
          previous != null ? 'np-cover-layer-1' : 'np-cover-layer-0',
        ),
        child: previous != null
            ? FadeTransition(
                opacity: _fade,
                child: _CoverLayer(
                  coverId: _current,
                  size: size,
                  radius: radius,
                  shadow: widget.shadow,
                ),
              )
            : _CoverLayer(
                coverId: _current,
                size: size,
                radius: radius,
                shadow: widget.shadow,
              ),
      ),
    ];

    Widget body = SizedBox(
      key: const ValueKey('np-cover'),
      width: size,
      height: size,
      child: AnimatedBuilder(
        animation: _scaleCtrl,
        builder: (context, child) => Transform.scale(
          scale: _shownScale,
          alignment: Alignment.center,
          child: child,
        ),
        child: Stack(fit: StackFit.expand, children: layers),
      ),
    );
    final onTap = widget.onTap;
    if (onTap != null) {
      body = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: body,
      );
    }
    return body;
  }
}

/// One artwork layer: rounded-rect cover, white inner hairline, and the drop
/// shadow applied outside the clip so it is never clipped to the artwork.
class _CoverLayer extends StatelessWidget {
  const _CoverLayer({
    required this.coverId,
    required this.size,
    required this.radius,
    required this.shadow,
  });

  final String coverId;
  final double size;
  final double radius;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final shape = BorderRadius.circular(radius);
    Widget art = Stack(
      fit: StackFit.expand,
      children: [
        Cover(coverId, w: size, h: size, r: radius),
        // Subtle white inner hairline on the artwork edge (am_atv card border).
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: shape,
              border: Border.all(color: wa(0.08), width: 1),
            ),
          ),
        ),
      ],
    );
    if (shadow) {
      art = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: shape,
          boxShadow: [
            BoxShadow(
              color: ba(0.35),
              blurRadius: size * 0.08,
              offset: Offset(0, size * 0.035),
            ),
          ],
        ),
        child: art,
      );
    }
    return art;
  }
}
