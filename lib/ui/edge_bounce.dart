// TV "hit the wall" bounce: when the D-pad pushes past an edge of the rail
// (UP on the Now Playing cover or the top tab, DOWN on the avatar, ...) the
// widget under the focus nudges a few pixels in the travel direction and
// springs back, so the remote feels like it bounced off a wall instead of
// silently doing nothing.
//
// The focus does not move: the bounce only translates a wrapper around the
// focused widget, so the focus highlight travels with it.
//
// The bounce lasts 240 ms: 80 ms easeOut to the displaced pose, then
// elasticOut back to rest. The controller uses [AnimationBehavior.preserve]
// because the TV reports the OS animations disabled; without it Flutter would
// shorten the 240 ms to 5 % and the bounce would be invisible.

import 'package:flutter/widgets.dart';

/// Wraps [child] so a descendant can trigger the TV edge bounce on it.
///
/// A descendant triggers it through [bounceOf] with its own [BuildContext]
/// (e.g. the focused control's `FocusNode.context`): the nearest enclosing
/// [TvEdgeBounce] is found by walking up the element tree.
class TvEdgeBounce extends StatefulWidget {
  const TvEdgeBounce({super.key, required this.child});

  final Widget child;

  /// Total length of the bounce.
  static const Duration duration = Duration(milliseconds: 240);

  /// Time the child takes to reach the displaced pose; the elastic return to
  /// rest takes the rest of [duration].
  static const Duration push = Duration(milliseconds: 80);

  /// Default displacement, in logical pixels.
  static const double distance = 6;

  /// Key of the [Transform] that carries the displacement (tests read its
  /// matrix to check the bounce).
  static const Key transformKey = ValueKey('tv-edge-bounce');

  /// The nearest mounted [TvEdgeBounceState] above [context], or null.
  static TvEdgeBounceState? of(BuildContext context) =>
      context.findAncestorStateOfType<TvEdgeBounceState>();

  /// Bounces the nearest [TvEdgeBounce] above [context] by ([dx], [dy]) logical
  /// pixels and returns whether one was found. The focus is left untouched.
  ///
  /// For an edge hit: pressing UP (travel up) displaces the child DOWN, i.e.
  /// `dy = +6`; pressing DOWN displaces it UP, `dy = -6`.
  static bool bounceOf(
    BuildContext context, {
    double dx = 0,
    double dy = distance,
  }) {
    final state = of(context);
    if (state == null) return false;
    state.trigger(dx, dy);
    return true;
  }

  /// The displacement for an edge hit in [dir]: UP -> +[distance] (the child
  /// moves down, away from the wall), DOWN -> −[distance]. A horizontal hit
  /// moves the other way (LEFT -> +x, RIGHT -> −x); anything else is 0.
  static Offset offsetFor(TraversalDirection dir) => switch (dir) {
    TraversalDirection.up => const Offset(0, distance),
    TraversalDirection.down => const Offset(0, -distance),
    TraversalDirection.left => const Offset(distance, 0),
    TraversalDirection.right => const Offset(-distance, 0),
  };

  @override
  State<TvEdgeBounce> createState() => TvEdgeBounceState();
}

/// State of a [TvEdgeBounce]; exposes [trigger] / [bounce] for hosts that
/// keep a reference, and the [isBouncing] / [bounceCount] test hooks.
class TvEdgeBounceState extends State<TvEdgeBounce>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: TvEdgeBounce.duration,
    animationBehavior: AnimationBehavior.preserve,
  );

  double _dx = 0;
  double _dy = 0;

  /// How many bounces have been triggered on this widget (test hook).
  int bounceCount = 0;

  /// Whether the displacement animation is running (test hook).
  bool get isBouncing => _controller.isAnimating;

  /// Current displacement of the child in logical pixels (zero at rest).
  Offset get displacement => Offset(_dx * _shape, _dy * _shape);

  static final double _split =
      TvEdgeBounce.push.inMilliseconds / TvEdgeBounce.duration.inMilliseconds;

  /// Displacement fraction at the controller's current value: easeOut to 1
  /// over the first [_split] of the timeline, then elasticOut back to 0.
  double get _shape {
    final v = _controller.value;
    if (v <= 0 || v >= 1) return 0;
    if (v < _split) return Curves.easeOut.transform(v / _split);
    return 1 - Curves.elasticOut.transform((v - _split) / (1 - _split));
  }

  /// Starts a bounce displaced by ([dx], [dy]) logical pixels; a bounce
  /// already running restarts from the displaced pose in the new direction.
  void trigger(double dx, double dy) {
    if (!mounted) return;
    bounceCount++;
    _dx = dx;
    _dy = dy;
    _controller.forward(from: 0);
  }

  /// Convenience for [trigger] with a default vertical displacement.
  void bounce({double dx = 0, double dy = TvEdgeBounce.distance}) =>
      trigger(dx, dy);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) => Transform.translate(
        key: TvEdgeBounce.transformKey,
        offset: displacement,
        child: child,
      ),
    );
  }
}
