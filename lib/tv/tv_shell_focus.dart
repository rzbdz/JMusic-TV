// TV shell: D-pad routing for the browse layer — the rail (left) and the
// page (centre). There is no bottom mini player on a TV; Now Playing opens
// from the cover at the top of the rail and, while open, covers the whole
// browse layer.
//
// The rules are row/column based so the remote never jumps to an unrelated
// control:
//   rail             UP / DOWN move along the rail between the Now Playing
//                    cover, the tab bar and the avatar; at the ends the rail
//                    does NOT wrap: the focused control bounces (TvEdgeBounce)
//                    and keeps the focus (UP at the top bounces down, DOWN at
//                    the bottom bounces up)
//                    RIGHT enters the page (on library pages the top header
//                    tab row first; elsewhere the remembered item, or first)
//   page             LEFT / RIGHT move only between items of the same row
//                    (same vertical band); at the left end of a row the focus
//                    goes to the rail, at the right end it stays put — a row
//                    never jumps to a card in another row just because it is
//                    the nearest node in that direction (e.g. off-screen shelf
//                    cards or a shorter row above/below)
//                    UP / DOWN move row by row: the nearest band (row) in
//                    that direction is chosen; a band with exactly ONE
//                    focusable control is always reachable regardless of its
//                    column (single-control row rule — e.g. the artist page's
//                    far-right 全部 button above the first hot track), and
//                    otherwise the control of that band closest in column is
//                    picked. At the top/bottom edge the focus stays in the
//                    page (it never jumps into Now Playing or a hidden bar)
//   page sections    pages built with [TvPageFocus] get explicit routing
//                    between their header rows (tabs, sort/filter chips) and
//                    the content: UP from the content's top row lands on the
//                    primary tab row directly above it, UP again on the row
//                    above that, DOWN comes back the same way.
// Focus outside the browse layer (the Now Playing overlay, dialogs) keeps the
// default behavior, and the browse layer is excluded from focus while Now
// Playing is open, so the overlay is the only D-pad-reachable layer.

import 'package:flutter/widgets.dart';

import '../tv.dart' show tvLayout;
import '../ui/edge_bounce.dart' show TvEdgeBounce;
import '../ui/focus_select.dart' show TvFocusSelectBar;

/// The focus regions of the TV browse layer.
class TvShellRegions {
  const TvShellRegions({
    required this.rail,
    required this.content,
    this.railEnterTopRow = false,
  });

  final FocusScopeNode rail;
  final FocusScopeNode content;

  /// RIGHT from the rail enters the top header row (row 0) of the page built
  /// with [TvPageFocus] instead of the remembered content control: on the
  /// library pages that is the tab row (歌曲 | 专辑 | 歌单 | 艺人).
  final bool railEnterTopRow;
}

/// The header rows and content area of a TV page using [TvPageFocus].
class TvPageSections {
  const TvPageSections(this.rows, this.content);

  /// Header rows from top to bottom. The last one is the primary row directly
  /// above the content (e.g. the library's sort/filter row; its tab row is
  /// the row above that).
  final List<FocusScopeNode> rows;

  /// The page content (lists, grids, shelves).
  final FocusScopeNode content;

  /// Wraps header row [i] in its own focus scope (TV only).
  Widget row(int i, Widget child) =>
      tvLayout ? FocusScope(node: rows[i], child: child) : child;

  /// Wraps the page content in its own focus scope (TV only).
  Widget contentArea(Widget child) =>
      tvLayout ? FocusScope(node: content, child: child) : child;
}

/// Makes [TvPageSections] visible to [TvShellFocusAction] for every focus node
/// below it.
class TvPageSectionsScope extends InheritedWidget {
  const TvPageSectionsScope({
    super.key,
    required this.sections,
    required super.child,
  });

  final TvPageSections sections;

  /// The [TvPageSections] of the most recently mounted active [TvPageFocus]
  /// page, if any (the shell uses it to enter the library's tab row).
  static TvPageSections? get latest => _TvPageFocusState.latest;

  @override
  bool updateShouldNotify(TvPageSectionsScope old) =>
      old.sections.content != sections.content ||
      !identical(old.sections.rows, sections.rows);
}

/// Gives a TV page explicit D-pad routing between its header rows and its
/// content.
///
/// Each header row and the content get their own focus scope, so Flutter's
/// geometric traversal only moves between the items of one row (or inside the
/// content) and the shell action moves between the rows themselves:
///   content UP at its top edge     -> last header row (the row directly
///                                     above the content, e.g. sort/filter)
///   header row UP / DOWN           -> adjacent header row, or the content
///   header row DOWN at the last row-> content (remembered item, or the first)
///   LEFT at the start of any row   -> rail
///   RIGHT at the end of a row      -> stays
///
/// [rows] must stay the same for the lifetime of the page.
class TvPageFocus extends StatefulWidget {
  const TvPageFocus({super.key, required this.rows, required this.builder});

  /// Number of header rows, top to bottom.
  final int rows;
  final Widget Function(BuildContext context, TvPageSections sections) builder;

  @override
  State<TvPageFocus> createState() => _TvPageFocusState();
}

class _TvPageFocusState extends State<TvPageFocus> {
  late final List<FocusScopeNode> _rows = [
    for (var i = 0; i < widget.rows; i++)
      FocusScopeNode(debugLabel: 'tv-page-row-$i'),
  ];
  late final FocusScopeNode _content = FocusScopeNode(
    debugLabel: 'tv-page-content',
  );
  late final TvPageSections _sections = TvPageSections(_rows, _content);

  /// Mounted pages in mount order; the last one is the active page (a page
  /// being replaced is disposed after the new one has mounted).
  static final List<TvPageSections> _mounted = [];

  /// The sections of the latest mounted [TvPageFocus] page.
  static TvPageSections? get latest =>
      _mounted.isEmpty ? null : _mounted.last;

  @override
  void initState() {
    super.initState();
    _mounted.add(_sections);
  }

  @override
  void dispose() {
    _mounted.remove(_sections);
    for (final n in _rows) {
      n.dispose();
    }
    _content.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.builder(context, _sections);
    return tvLayout
        ? TvPageSectionsScope(sections: _sections, child: child)
        : child;
  }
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
    // Arrow keys inside a text field edit the text, they do not move focus.
    if (intent.ignoreTextFields && _inTextField(focused)) return;
    if (identical(region, regions.rail)) {
      _railMove(focused, dir);
    } else {
      _contentMove(focused, dir);
    }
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

  void _railMove(FocusNode focused, TraversalDirection dir) {
    if (dir == TraversalDirection.right) {
      // Library pages: RIGHT enters the page at the top header row (the tab
      // row 歌曲 | 专辑 | 歌单 | 艺人); DOWN walks sort/filter -> content from
      // there, and the page's own UP routing climbs back to it.
      if (regions.railEnterTopRow) {
        final page = TvPageSectionsScope.latest;
        if (page != null && page.rows.isNotEmpty) {
          final tab = _scopeTarget(page.rows.first);
          if (tab != null) {
            tab.requestFocus();
            return;
          }
        }
      }
      // Other pages: RIGHT enters at the remembered control (the one that held
      // the focus before LEFT went to the rail), not at whatever item happens
      // to sit to the right of the rail bar.
      final remembered = _scopeTarget(regions.content);
      if (remembered != null) {
        remembered.requestFocus();
        return;
      }
    }
    if (focused.focusInDirection(dir)) return;
    switch (dir) {
      case TraversalDirection.right:
        _scopeTarget(regions.content)?.requestFocus();
      case TraversalDirection.up:
      case TraversalDirection.down:
        // The rail does not wrap: at the top (UP) or the bottom (DOWN) the
        // focused control bounces off the wall and keeps the focus. The child
        // moves away from the wall: UP -> down (+6), DOWN -> up (−6).
        final ctx = focused.context;
        if (ctx != null) {
          final d = TvEdgeBounce.offsetFor(dir);
          TvEdgeBounce.bounceOf(ctx, dx: d.dx, dy: d.dy);
        }
      case TraversalDirection.left:
        break;
    }
  }

  void _contentMove(FocusNode focused, TraversalDirection dir) {
    if (focused is FocusScopeNode) {
      _scopeMove(focused, dir);
      return;
    }
    if (dir == TraversalDirection.up || dir == TraversalDirection.down) {
      final scope = focused.nearestScope ?? regions.content;
      final target = _verticalTarget(focused, dir, scope);
      if (target != null) {
        target.requestFocus();
        return;
      }
      if (focused.focusInDirection(dir)) return;
      final page = _pageOf(focused);
      if (page != null) _pageVertical(focused, page, dir);
      // At an edge of the page: stay where you are.
      return;
    }
    // LEFT / RIGHT: only between items of the same row.
    final scope = focused.nearestScope ?? regions.content;
    final target = _sameRow(focused, dir, scope);
    if (target != null) {
      target.requestFocus();
      return;
    }
    if (dir == TraversalDirection.left) {
      _nearestIn(regions.rail, focused)?.requestFocus();
    }
    // RIGHT at the end of a row: stay.
  }

  /// Moves when the focus rests on a scope node itself (the focused control
  /// was rebuilt away and the scope reclaimed the focus, or nothing is focused
  /// yet): route as if the scope were the current row / content level.
  void _scopeMove(FocusScopeNode scope, TraversalDirection dir) {
    final page = _pageOf(scope);
    if (page != null) {
      final row = page.rows.indexOf(scope);
      if (row >= 0) {
        if (dir == TraversalDirection.up) {
          for (var i = row - 1; i >= 0; i--) {
            final t = _scopeTarget(page.rows[i]);
            if (t != null) {
              t.requestFocus();
              return;
            }
          }
          return;
        }
        if (dir == TraversalDirection.down) {
          for (var i = row + 1; i < page.rows.length; i++) {
            final t = _scopeTarget(page.rows[i]);
            if (t != null) {
              t.requestFocus();
              return;
            }
          }
          _firstIn(page.content)?.requestFocus();
          return;
        }
        if (dir == TraversalDirection.left) {
          _nearestIn(regions.rail, scope)?.requestFocus();
          return;
        }
        _firstIn(scope)?.requestFocus();
        return;
      }
      if (identical(scope, page.content)) {
        switch (dir) {
          case TraversalDirection.up:
            _upToRows(page);
          case TraversalDirection.down:
            _firstIn(page.content)?.requestFocus();
          case TraversalDirection.left:
            _nearestIn(regions.rail, scope)?.requestFocus();
          case TraversalDirection.right:
            break;
        }
        return;
      }
    }
    if (dir == TraversalDirection.left) {
      _nearestIn(regions.rail, scope)?.requestFocus();
    } else {
      _firstIn(scope)?.requestFocus();
    }
  }

  /// Focuses the primary (last) header row of [page] that has a focusable
  /// item, falling back to a row above it when the primary one is empty.
  void _upToRows(TvPageSections page) {
    for (var i = page.rows.length - 1; i >= 0; i--) {
      final t = _scopeTarget(page.rows[i]);
      if (t != null) {
        t.requestFocus();
        return;
      }
    }
  }

  FocusNode? _firstIn(FocusScopeNode scope) {
    for (final n in scope.traversalDescendants) {
      if (_usable(n)) return n;
    }
    return null;
  }

  TvPageSections? _pageOf(FocusNode focused) {
    final ctx = focused.context;
    if (ctx == null) return null;
    return ctx.findAncestorWidgetOfExactType<TvPageSectionsScope>()?.sections;
  }

  /// UP / DOWN between [page]'s header rows and its content.
  void _pageVertical(
    FocusNode focused,
    TvPageSections page,
    TraversalDirection dir,
  ) {
    final a = focused.ancestors;
    final row = page.rows.indexWhere((r) => a.contains(r));
    if (row >= 0) {
      if (dir == TraversalDirection.up) {
        for (var i = row - 1; i >= 0; i--) {
          final t = _scopeTarget(page.rows[i]);
          if (t != null) {
            t.requestFocus();
            return;
          }
        }
        return;
      }
      for (var i = row + 1; i < page.rows.length; i++) {
        final t = _scopeTarget(page.rows[i]);
        if (t != null) {
          t.requestFocus();
          return;
        }
      }
      _scopeTarget(page.content)?.requestFocus();
      return;
    }
    if (dir == TraversalDirection.up && a.contains(page.content)) {
      // Top edge of the content: the primary header row directly above it
      // (the last row), falling back to a row above it when it is empty.
      for (var i = page.rows.length - 1; i >= 0; i--) {
        final t = _scopeTarget(page.rows[i]);
        if (t != null) {
          t.requestFocus();
          return;
        }
      }
    }
  }

  /// UP / DOWN target among the focusable controls of [scope].
  ///
  /// Only controls strictly in the direction count: fully above (UP) or fully
  /// below (DOWN) the focused control. A control sitting beside the focused
  /// one that merely reaches past its top edge — the artist page's
  /// latest-release card next to the hot-track column — is not "above" it.
  ///
  /// The nearest band (row) in that direction is found first. If that band
  /// holds exactly ONE focusable control, it is the target regardless of its
  /// column: a single-control row must always be reachable vertically (e.g.
  /// the 全部 button at the far right of the hot-tracks heading above the
  /// first hot row; without this rule the geometric traversal picks whatever
  /// sits under the focused control's column). Otherwise the control of that
  /// band closest in column to the focused control wins (ties: closest
  /// vertically).
  ///
  /// Returns null when nothing lies strictly in the direction; the caller then
  /// falls back to the default directional traversal (controls that only
  /// partially overlap) and the [TvPageFocus] header-row routing.
  FocusNode? _verticalTarget(
    FocusNode focused,
    TraversalDirection dir,
    FocusScopeNode scope,
  ) {
    final from = _rectOf(focused);
    if (from == null) return null;
    final up = dir == TraversalDirection.up;
    final cands = <(FocusNode, Rect)>[];
    for (final n in scope.traversalDescendants) {
      if (identical(n, focused) || !_usable(n)) continue;
      final r = _rectOf(n)!;
      if (up ? r.bottom <= from.top + 1 : r.top >= from.bottom - 1) {
        cands.add((n, r));
      }
    }
    if (cands.isEmpty) return null;
    // The nearest band: the candidates vertically closest to the focused
    // control along the travel direction come first.
    cands.sort(
      (a, b) => up
          ? b.$2.bottom.compareTo(a.$2.bottom)
          : a.$2.top.compareTo(b.$2.top),
    );
    final (firstNode, firstRect) = cands.first;
    final band = <(FocusNode, Rect)>[
      (firstNode, firstRect),
      for (final c in cands.skip(1))
        if (c.$2.top < firstRect.bottom - 0.5 &&
            c.$2.bottom > firstRect.top + 0.5)
          c,
    ];
    // Single-control band: always reachable, whatever its column.
    if (band.length == 1) return firstNode;
    FocusNode? best;
    var bestDx = double.infinity;
    var bestGap = double.infinity;
    for (final (n, r) in band) {
      final dx = (r.center.dx - from.center.dx).abs();
      final gap = up ? from.top - r.bottom : r.top - from.bottom;
      if (dx < bestDx - 0.5 || (dx <= bestDx + 0.5 && gap < bestGap)) {
        best = n;
        bestDx = dx;
        bestGap = gap;
      }
    }
    return best;
  }

  /// The closest focusable item in the same row (vertical band) as [focused],
  /// in [dir] (left or right), within [scope].
  FocusNode? _sameRow(
    FocusNode focused,
    TraversalDirection dir,
    FocusScopeNode scope,
  ) {
    final from = _rectOf(focused);
    if (from == null) return null;
    final right = dir == TraversalDirection.right;
    FocusNode? best;
    var bestGap = double.infinity;
    var bestDy = double.infinity;
    for (final n in scope.traversalDescendants) {
      if (identical(n, focused) || !_usable(n)) continue;
      final r = _rectOf(n)!;
      // Same row: the vertical bands overlap.
      if (r.bottom <= from.top + 0.5 || r.top >= from.bottom - 0.5) continue;
      // Ahead in the pressed direction (items overlapping [focused] and items
      // nested inside it are not neighbours).
      final gap = right ? r.left - from.right : from.left - r.right;
      if (gap < -1) continue;
      if (gap > bestGap + 0.5) continue;
      final dy = (r.center.dy - from.center.dy).abs();
      if (gap < bestGap - 0.5 || dy < bestDy) {
        best = n;
        bestGap = gap;
        bestDy = dy;
      }
    }
    return best;
  }

  /// The remembered item of [scope], or its first focusable item.
  FocusNode? _scopeTarget(FocusScopeNode scope) {
    FocusNode? remembered = scope.focusedChild;
    while (remembered is FocusScopeNode) {
      remembered = remembered.focusedChild;
    }
    if (_usable(remembered)) return remembered;
    for (final n in scope.traversalDescendants) {
      if (_usable(n)) return n;
    }
    return null;
  }

  /// The focusable item in [scope] closest vertically to [focused].
  ///
  /// For the rail, its vertical focus-select tab bar is the home position:
  /// LEFT from any content row always lands on that bar (restoring the active
  /// tab) instead of on whatever rail control happens to sit at the same
  /// height (the Now Playing cover or the avatar).
  FocusNode? _nearestIn(FocusScopeNode scope, FocusNode focused) {
    for (final n in scope.traversalDescendants) {
      if (!_usable(n)) continue;
      final ctx = n.context;
      if (ctx != null &&
          ctx.findAncestorWidgetOfExactType<TvFocusSelectBar>() != null) {
        return n;
      }
    }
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

  bool _usable(FocusNode? n) =>
      n != null &&
      n is! FocusScopeNode &&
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
