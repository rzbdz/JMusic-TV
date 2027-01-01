// TV shell: D-pad routing between the three regions of the browse layer —
// the rail (left), the page (centre) and the mini player (bottom).
//
// Inside a region Flutter's own directional traversal runs first. When it
// finds nothing in the pressed direction, the shell hands the focus to the
// neighbouring region, so the remote can always reach the rail and the mini
// player from the page, and come back. Focus outside the browse layer (the
// Now Playing overlay, dialogs) keeps the default behavior.

import 'package:flutter/widgets.dart';

/// The three focus regions of the TV browse layer.
class TvShellRegions {
  const TvShellRegions({
    required this.rail,
    required this.content,
    required this.bottom,
  });

  final FocusScopeNode rail;
  final FocusScopeNode content;
  final FocusScopeNode bottom;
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
    // 2. Nothing in that direction: hand the focus to the neighbouring region.
    _neighbour(focused, region, dir)?.requestFocus();
  }

  FocusScopeNode? _regionOf(FocusNode focused) {
    final a = focused.ancestors;
    if (a.contains(regions.rail)) return regions.rail;
    if (a.contains(regions.content)) return regions.content;
    if (a.contains(regions.bottom)) return regions.bottom;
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
        TraversalDirection.down => _scopeTarget(regions.bottom),
        _ => null,
      };
    }
    if (identical(region, regions.content)) {
      return switch (dir) {
        TraversalDirection.left => _nearestIn(regions.rail, focused),
        TraversalDirection.down => _scopeTarget(regions.bottom),
        _ => null,
      };
    }
    // Mini player.
    return switch (dir) {
      TraversalDirection.up =>
        _scopeTarget(regions.content) ?? _nearestIn(regions.rail, focused),
      TraversalDirection.left => _nearestIn(regions.rail, focused),
      _ => null,
    };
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
      final r = _rectOf(n);
      if (r == null) continue;
      final dy = from == null ? 0.0 : (r.center.dy - from).abs();
      if (dy < bestDy) {
        bestDy = dy;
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
