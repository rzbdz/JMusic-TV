// Soft gradient fade at the scrollable edges of a list or scroll view.
//
// Two modes, picked by [ScrollEdgeFade.controller]:
//
// * Overlay mode (`controller != null`, used on the TV): a cheap [IgnorePointer]
//   overlay of two background-coloured gradients, [ScrollEdgeFade.extent] logical
//   pixels deep, shown only while the controller reports content beyond that
//   edge. It listens to the controller (no per-frame ticker) and paints no
//   blur, ShaderMask or BackdropFilter, so it also works when reduceMotion is
//   on (the TV default).
// * Mask mode (`controller == null`, the original behaviour used by desktop /
//   phone pages): [ShaderMask] with [BlendMode.dstIn] so it blends cleanly
//   over any background (dark/light theme, album cover color, frosted
//   surfaces) without solid-color seams.

import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../motion.dart';
import '../theme.dart';

/// Wraps a scrollable widget and fades its start and/or end edges whenever
/// there is scrollable content overflowing past that edge.
///
/// Set [fadeStart] or [fadeEnd] to `false` on any edge that sits flush against
/// a divider or border so the divider remains the visual boundary.
class ScrollEdgeFade extends StatefulWidget {
  const ScrollEdgeFade({
    super.key,
    required this.child,
    this.axis = Axis.vertical,
    this.fadeStart = true,
    this.fadeEnd = true,
    this.fadeSize = 24,
    this.controller,
    this.extent = 20,
    this.color,
  }) : assert(extent >= 0);

  final Widget child;
  final Axis axis;

  /// Whether the leading edge (top for vertical, left for horizontal) fades
  /// when scrolled past the start.
  final bool fadeStart;

  /// Whether the trailing edge (bottom for vertical, right for horizontal) fades
  /// when more content lies beyond the viewport.
  final bool fadeEnd;

  /// Maximum width/height of the mask-mode fade gradient in logical pixels.
  final double fadeSize;

  /// Scroll controller for the cheap overlay mode. When non-null the fades are
  /// painted as background-coloured gradient overlays gated by this
  /// controller's position instead of the [ShaderMask] of the mask mode, so
  /// they work on the TV where reduceMotion is on.
  final ScrollController? controller;

  /// Depth of the overlay-mode edge fades in logical pixels.
  final double extent;

  /// Colour the overlay-mode fades blend into; defaults to the page background
  /// ([P.ground]). A translucent colour (e.g. black at 60 %) gives a
  /// transparent-to-black fade that also sits well over a cover wash.
  final Color? color;

  /// Keys of the two overlay-mode gradient bands (for tests and hit-free
  /// lookup). Mask mode draws no such widgets.
  static const startFadeKey = ValueKey('scroll-edge-fade-start');
  static const endFadeKey = ValueKey('scroll-edge-fade-end');

  static const _opaque = Color(0xFFFFFFFF);

  /// Computes normalized edge fade strengths in `[0.0, 1.0]` from scroll metrics.
  static ({double start, double end}) computeEdges({
    required double extentBefore,
    required double extentAfter,
    required double fadeSize,
    required bool fadeStart,
    required bool fadeEnd,
  }) {
    if (fadeSize <= 0) return (start: 0.0, end: 0.0);
    final start = fadeStart ? (extentBefore / fadeSize).clamp(0.0, 1.0) : 0.0;
    final end = fadeEnd ? (extentAfter / fadeSize).clamp(0.0, 1.0) : 0.0;
    return (start: start, end: end);
  }

  /// Builds the `dstIn` alpha mask gradient for the given [bounds] and edge strengths.
  static LinearGradient buildGradient({
    required Axis axis,
    required Rect bounds,
    required double fadeSize,
    required double start,
    required double end,
  }) {
    final length = axis == Axis.vertical ? bounds.height : bounds.width;
    if (length <= 0 || fadeSize <= 0 || (start <= 0 && end <= 0)) {
      return const LinearGradient(colors: [_opaque, _opaque]);
    }
    final maxFade = math.min(fadeSize, length / 2);
    final startStop = (maxFade / length).clamp(0.0, 0.5);
    final endStop = (1.0 - maxFade / length).clamp(0.5, 1.0);
    final startAlpha = ((1.0 - start.clamp(0.0, 1.0)) * 255).round();
    final endAlpha = ((1.0 - end.clamp(0.0, 1.0)) * 255).round();
    return LinearGradient(
      begin: axis == Axis.vertical ? Alignment.topCenter : Alignment.centerLeft,
      end: axis == Axis.vertical
          ? Alignment.bottomCenter
          : Alignment.centerRight,
      colors: [
        Color.fromARGB(startAlpha, 255, 255, 255),
        _opaque,
        _opaque,
        Color.fromARGB(endAlpha, 255, 255, 255),
      ],
      stops: [0.0, startStop, endStop, 1.0],
    );
  }

  @override
  State<ScrollEdgeFade> createState() => ScrollEdgeFadeState();
}

/// State for [ScrollEdgeFade], exposed for widget tests to inspect active edge strengths.
class ScrollEdgeFadeState extends State<ScrollEdgeFade> {
  final _edges = ValueNotifier<({double start, double end})>((
    start: 0.0,
    end: 0.0,
  ));
  final _childKey = GlobalKey();
  double _lastBefore = 0.0;
  double _lastAfter = 0.0;
  ({double start, double end}) _pending = (start: 0.0, end: 0.0);
  bool _scheduled = false;

  // Overlay mode (`widget.controller != null`): whether content overflows past
  // the leading / trailing edge right now.
  bool _back = false;
  bool _fwd = false;
  bool _overlayQueued = false;

  /// Current effective fade strengths after applying [ScrollEdgeFade.fadeStart]
  /// and [ScrollEdgeFade.fadeEnd].
  ({double start, double end}) get effectiveEdges => (
    start: widget.fadeStart ? _edges.value.start : 0.0,
    end: widget.fadeEnd ? _edges.value.end : 0.0,
  );

  /// Overlay mode: whether the leading edge is currently faded.
  bool get fadesStart =>
      widget.controller != null && widget.fadeStart && _back;

  /// Overlay mode: whether the trailing edge is currently faded.
  bool get fadesEnd => widget.controller != null && widget.fadeEnd && _fwd;

  @override
  void initState() {
    super.initState();
    widget.controller?.addListener(_syncOverlay);
    if (widget.controller != null) {
      // The controller is attached only after the first layout.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncOverlay();
      });
    }
  }

  @override
  void didUpdateWidget(ScrollEdgeFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.removeListener(_syncOverlay);
      widget.controller?.addListener(_syncOverlay);
      if (widget.controller != null) {
        _syncOverlay();
      } else if (_back || _fwd) {
        _back = false;
        _fwd = false;
      }
    }
    if (oldWidget.fadeStart != widget.fadeStart ||
        oldWidget.fadeEnd != widget.fadeEnd ||
        oldWidget.fadeSize != widget.fadeSize ||
        oldWidget.axis != widget.axis) {
      if (widget.controller != null) _syncOverlay();
      _recompute();
    }
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_syncOverlay);
    _edges.dispose();
    super.dispose();
  }

  /// Recomputes the overlay-mode flags from the controller's position. Called
  /// on controller notifications and metrics changes; rebuilds only when an
  /// edge flips (never per scroll frame).
  void _applyOverlay() {
    final c = widget.controller;
    if (c == null) return;
    var back = false, fwd = false;
    if (c.hasClients) {
      final p = c.position;
      if (p.hasContentDimensions) {
        back = widget.fadeStart && p.extentBefore > 0.5;
        fwd = widget.fadeEnd && p.extentAfter > 0.5;
      }
    }
    if (back == _back && fwd == _fwd) return;
    setState(() {
      _back = back;
      _fwd = fwd;
    });
  }

  void _syncOverlay() {
    if (widget.controller == null || !mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_overlayQueued) return;
      _overlayQueued = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _overlayQueued = false;
        if (mounted) _applyOverlay();
      });
      return;
    }
    _applyOverlay();
  }

  static bool _same(
    ({double start, double end}) a,
    ({double start, double end}) b,
  ) {
    bool eq(double x, double y) =>
        x == y || (x > 0 && x < 1 && y > 0 && y < 1 && (x - y).abs() < 0.005);
    return eq(a.start, b.start) && eq(a.end, b.end);
  }

  void _applyMetrics(ScrollMetrics metrics) {
    if (!metrics.hasContentDimensions) return;
    _lastBefore = metrics.extentBefore;
    _lastAfter = metrics.extentAfter;
    _recompute();
  }

  void _recompute() {
    final next = ScrollEdgeFade.computeEdges(
      extentBefore: _lastBefore,
      extentAfter: _lastAfter,
      fadeSize: widget.fadeSize,
      fadeStart: widget.fadeStart,
      fadeEnd: widget.fadeEnd,
    );
    if (_same(_scheduled ? _pending : _edges.value, next)) return;
    _pending = next;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks) {
      if (!_scheduled) {
        _scheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _scheduled = false;
          if (mounted && !_same(_edges.value, _pending)) {
            _edges.value = _pending;
          }
        });
      }
    } else {
      _edges.value = next;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.controller != null) return _buildOverlay(context);
    // Mask mode (desktop / phone). TV (reduceMotion): the ShaderMask
    // re-rasterizes the whole list on every scroll tick; draw the list without
    // the edge fade instead.
    if (reduceMotion) return widget.child;
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.depth == 0 && n.metrics.axis == widget.axis) {
          _applyMetrics(n.metrics);
        }
        return false;
      },
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) {
          if (n.depth == 0 && n.metrics.axis == widget.axis) {
            _applyMetrics(n.metrics);
          }
          return false;
        },
        child: ValueListenableBuilder<({double start, double end})>(
          valueListenable: _edges,
          child: widget.child,
          builder: (_, edges, child) {
            final start = widget.fadeStart ? edges.start : 0.0;
            final end = widget.fadeEnd ? edges.end : 0.0;
            final keyedChild = KeyedSubtree(key: _childKey, child: child!);
            if (start <= 0 && end <= 0) return keyedChild;
            return ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (bounds) => ScrollEdgeFade.buildGradient(
                axis: widget.axis,
                bounds: bounds,
                fadeSize: widget.fadeSize,
                start: start,
                end: end,
              ).createShader(bounds),
              child: keyedChild,
            );
          },
        ),
      ),
    );
  }

  Widget _buildOverlay(BuildContext context) {
    final extent = widget.extent;
    final showStart = fadesStart && extent > 0;
    final showEnd = fadesEnd && extent > 0;
    final child = NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) {
        if (n.depth == 0 && n.metrics.axis == widget.axis) _syncOverlay();
        return false;
      },
      child: widget.child,
    );
    // The Stack is always there (only the bands toggle) so the scroll view is
    // never reparented mid-drag when an edge starts or stops fading.
    if (!showStart && !showEnd) {
      return Stack(fit: StackFit.passthrough, children: [child]);
    }
    final base = widget.color ?? P.ground;
    final vertical = widget.axis == Axis.vertical;
    Widget band(bool leading) => DecoratedBox(
      key: leading ? ScrollEdgeFade.startFadeKey : ScrollEdgeFade.endFadeKey,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: vertical ? Alignment.topCenter : Alignment.centerLeft,
          end: vertical ? Alignment.bottomCenter : Alignment.centerRight,
          // Leading: opaque background at the outer edge -> transparent.
          // Trailing: transparent -> opaque background at the outer edge.
          colors: leading
              ? [base, base.withValues(alpha: 0)]
              : [base.withValues(alpha: 0), base],
        ),
      ),
    );
    final start = vertical
        ? Positioned(left: 0, right: 0, top: 0, height: extent, child: band(true))
        : Positioned(left: 0, top: 0, bottom: 0, width: extent, child: band(true));
    final end = vertical
        ? Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: extent,
            child: band(false),
          )
        : Positioned(
            right: 0,
            top: 0,
            bottom: 0,
            width: extent,
            child: band(false),
          );
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        Positioned.fill(
          child: IgnorePointer(
            child: Stack(children: [if (showStart) start, if (showEnd) end]),
          ),
        ),
      ],
    );
  }
}
