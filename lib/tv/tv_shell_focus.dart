// TV shell: D-pad routing between the two regions of the browse layer — the
// rail (left) and the page (centre). There is no bottom mini player on a TV;
// Now Playing opens from the cover at the top of the rail and, while open,
// covers the whole browse layer.
//
// Inside a region Flutter's own directional traversal runs first. When it
// finds nothing in the pressed direction:
//   rail    right -> page content (its remembered item, or the first one)
//           up / down -> wrap around to the bottom / top of the rail
//   content left -> nearest rail button
//           other directions -> stay where you are (the page's bottom edge
//           does nothing and never jumps into Now Playing or a hidden bar)
// Focus outside the browse layer (the Now Playing overlay, dialogs) keeps the
// default behavior, and the browse layer is excluded from focus while Now
// Playing is open, so the overlay is the only D-pad-reachable layer.

import 'package:flutter/widgets.dart';

/// The focus regions of the TV browse layer.
class TvShellRegions {
  const TvShellRegions({required this.rail, required this.content});

  final FocusScopeNode rail;
  final FocusScopeNode content;
}

/// Replaces the app's default [DirectionalFocusAction] inside the TV shell.
class TvShellFocusAction extends Action<DirectionalFocusIntent> {
  TvShellFocusAction(this.regions);

  final TvShellRegions regions;

  @override
  void invoke(DirectionalFocusIntent intent) {
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null) return;
    final dir = intent.direction;
    final region = _regionOf(focused);
    // Not in the browse layer (Now Playing, a dialog): default behavior.
    if (region == null) {
      if (!(intent.ignoreTextFields && _inTextField(focused))) {
        focused.focusInDirection(dir);
      }
      return;
    }
    // 1. Move inside the current region as usual.
    if (focused.focusInDirection(dir)) return;
    // 2. Nothing in that direction: hand the focus to the neighbouring region
    //    or wrap inside the rail.
    _neighbour(focused, region, dir)?.requestFocus();
  }

  FocusScopeNode? _regionOf(FocusNode focused) {
    final a = focused.ancestors;
    if (a.contains(regions.rail)) return regions.rail;
    if (a.contains(regions.content)) return regions.content;
    return null;
  }

  bool _inTextField(FocusNode focused) {
    final ctx = focused.context;
    return ctx != null && ctx.widget is EditableText;
  }

  FocusNode? _neighbour(
    FocusNode focused,
    FocusScopeNode region,
    TraversalDirection dir,
  ) {
    if (identical(region, regions.rail)) {
      return switch (dir) {
        TraversalDirection.right => _scopeTarget(regions.content),
        TraversalDirection.up => _edgeOf(regions.rail, bottom: true),
        TraversalDirection.down => _edgeOf(regions.rail, bottom: false),
        TraversalDirection.left => null,
      };
    }
    // Page content: only the left edge leaves for the rail. Up, down and right
    // stay in the page; the bottom edge does nothing.
    if (dir == TraversalDirection.left) {
      return _nearestIn(regions.rail, focused);
    }
    return null;
  }

  /// The remembered item of [scope], or its first focusable item.
  FocusNode? _scopeTarget(FocusScopeNode scope) {
    final remembered = scope.focusedChild;
    if (_usable(remembered)) return remembered;
    for (final n in scope.traversalDescendants) {
      if (_usable(n)) return n;
    }
    return null;
  }

  /// The focusable item in [scope] closest vertically to [focused].
  FocusNode? _nearestIn(FocusScopeNode scope, FocusNode focused) {
    final from = _rectOf(focused)?.center.dy;
    FocusNode? best;
    var bestDy = double.infinity;
    for (final n in scope.traversalDescendants) {
      if (!_usable(n)) continue;
      final r = _rectOf(n)!;
      final dy = from == null ? 0.0 : (r.center.dy - from).abs();
      if (dy < bestDy) {
        bestDy = dy;
        best = n;
      }
    }
    return best;
  }

  /// The topmost or bottommost focusable item of [scope], for rail wrapping.
  FocusNode? _edgeOf(FocusScopeNode scope, {required bool bottom}) {
    FocusNode? best;
    var bestY = bottom ? double.negativeInfinity : double.infinity;
    for (final n in scope.traversalDescendants) {
      if (!_usable(n)) continue;
      final y = _rectOf(n)!.center.dy;
      if (bottom ? y > bestY : y < bestY) {
        bestY = y;
        best = n;
      }
    }
    return best;
  }

  bool _usable(FocusNode? n) =>
      n != null &&
      n.context != null &&
      n.canRequestFocus &&
      !n.skipTraversal &&
      _rectOf(n) != null;

  Rect? _rectOf(FocusNode? n) {
    final ctx = n?.context;
    if (ctx == null || !ctx.mounted) return null;
    final ro = ctx.findRenderObject();
    if (ro is! RenderBox || !ro.hasSize || ro.size.isEmpty) return null;
    return n!.rect;
  }
}
