// TV single-track detail panel: the remote's MENU / INFO key on the TV Now
// Playing page opens this floating panel over Now Playing.
//
// It is the TV, D-pad-first counterpart of the phone / desktop song context
// menu ([trackMenu] in menus.dart): the actions come from that same
// [MenuSpec] — Play, Play next, Add to queue, Like / Unlike, Add to playlist,
// Go to Album, Go to Artist, Play Similar Tracks, Dislike, plugin
// `trackMenu` items — so the labels (l10n), icons, source capabilities (Op.*)
// and the liked state come from the one source of truth. Only the
// presentation differs: no hover popups or bottom sheet, every level is a
// D-pad navigable list inside the same card, and submenus (multiple artists,
// the playlist picker) replace the list in place with a back row on top.
//
// Layout (10-foot style, consistent with Now Playing's dark look):
//
//   scrim        full screen, black α .55; a click closes the panel.
//   card         centred floating card, 440 px wide (capped to the screen
//                minus a 24 px margin), as tall as its content up to the
//                screen height minus that margin. A flat dark surface
//                (`#18181B`, α .95) with a 1 px white α .08 border, radius
//                24. On TV (reduceMotion) GlassSheet returns exactly this
//                flat pane (no blur — a BackdropFilter is far too expensive
//                on TV GPUs); on a motion-enabled device GlassSheet frosts
//                behind the same dark tint. The panel paints on Now Playing's
//                dark cover-tone backdrop, so it always uses dark-palette ink
//                (ink #F7F7F8, muted #A1A1AA, faint #85858F), like the page.
//   header       top row: cover art (64 px, radius 8; a 64 px tile with a
//                music glyph when the track has no cover), title (w700, 17,
//                max 2 lines) and the artist (w500, 13, muted) with the album
//                name (w500, 12, faint) under it. In a sub-level the parent
//                item's label becomes the heading (e.g. 查看艺人). A 16 px
//                `info` glyph sits at the right.
//   hint         a slim line under the list: an `arrow-left` glyph + the l10n
//                `actionBack` (返回 / Back) — the remote's Back / ESC closes
//                the panel, ESC at a sub-level goes back up. Reuses an
//                existing l10n key rather than adding a new UI string.
//   rows         one focusable row per item: 48 px high, 12 px radius, a
//                20 px icon glyph, the label (w600, 15), a check mark for
//                `checked` items and `chevron-right` for rows that open a
//                sub-level. Disabled items are dimmed and stay out of the
//                D-pad traversal. Dividers (1 px, white α .08) separate the
//                menu's groups. The focused row gets the app's TV block
//                highlight: accent α .14 fill + 2 px accent border. Danger
//                items use the `heart` red.
//   async items  `spec.more` (plugin items) are merged at `moreAt`, honouring
//                `hide` ids, when the future completes.
//
// Keys: UP / DOWN move between rows (Flutter's directional focus traversal
// inside the panel's ModalFocusScope), OK activates the focused row (a
// pointer click works too). ESC / DismissIntent closes the panel — or, at a
// sub-level, goes back up to the previous list and refocuses the row that
// opened it. Activating a leaf row closes the panel first (lease released,
// entry removed, focus restored to what had it), then runs the item's onTap;
// so `app.open(albumRoute)` / playSimilar etc. run with the overlay gone.
// The panel holds an AppModalLease while open (Now Playing's controls
// auto-hide pauses while a modal is above the page; plugin dialogs stay
// unfocusable), and the focus held when it opened gets it back on close
// through FocusReturn. Pressing INFO / MENU again is handled by the host
// (TvInput.onNpMenu → closeTvTrackPanel); the panel also closes itself on
// that key when it reaches the focus tree.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../data.dart';
import '../../l10n/l10n.dart';
import '../../menus.dart' show trackMenu;
import '../../theme.dart';
import '../../ui/glass.dart' show GlassSheet;
import '../../ui/icons.dart' show Cover, Ico;
import '../../ui/menu.dart'
    show FocusReturn, MenuItem, MenuSpec, ModalFocusScope, ModalFocusScopeState;
import '../../ui/modal_depth.dart' show AppModalLease;

/// Panel width in logical pixels (capped to the screen width minus margins).
const double kTvTrackPanelWidth = 440;

/// Margin kept clear between the card and the screen edges.
const double kTvTrackPanelMargin = 24;

/// Height of one option row.
const double kTvTrackPanelRowHeight = 48;

/// Cover edge of the header artwork.
const double kTvTrackPanelCover = 64;

/// Card corner radius.
const double kTvTrackPanelRadius = 24;

/// Scrim colour behind the card (black α .55).
const Color kTvTrackPanelScrim = Color(0x8C000000);

/// Panel surface (dark, slightly translucent over the Now Playing backdrop).
const Color kTvTrackPanelSurface = Color(0xF218181B);

/// Row identity of the back row at the top of a sub-level (plugin item ids
/// and built-in ids are plain words, so the NUL prefix cannot collide).
const String _kBackId = '\u0000back';

/// Prefix of the row widget keys, also used as the FocusNode debugLabel so
/// focus can be restored to a row by its id after a level switch.
const String _rowPrefix = 'tv-track-panel-row:';

/// Panel ink (dark palette, also on a light app theme: Now Playing paints a
/// dark cover-tone page).
const Color _ink = Color(0xFFF7F7F8);
const Color _mutedInk = Color(0xFFA1A1AA);
const Color _faintInk = Color(0xFF85858F);

// ───────────── Open / close ─────────────

OverlayEntry? _entry;
AppModalLease? _lease;
FocusReturn? _focus;

/// Whether the track detail panel is open.
bool get tvTrackPanelOpen => _entry != null;

/// Opens the single-track detail panel for [track] over [overlay], replacing
/// any panel that is already open (the focus remembered for return is kept
/// from the first opening, so closing returns to the page underneath).
void showTvTrackPanel(OverlayState overlay, Track track) {
  if (_entry != null) _close(restoreFocus: false);
  final entry = OverlayEntry(builder: (_) => _TvTrackPanel(track: track));
  _entry = entry;
  _focus ??= FocusReturn();
  _lease = AppModalLease()..acquire();
  overlay.insert(entry);
}

/// Closes the track detail panel, if open, and gives focus back to what had
/// it when the panel opened. Returns false when no panel was open.
bool closeTvTrackPanel() => _close(restoreFocus: true);

bool _close({required bool restoreFocus}) {
  final entry = _entry;
  if (entry == null) return false;
  _entry = null;
  _lease?.release();
  _lease = null;
  // The entry stays attached to its Overlay even when a rebuild dropped it
  // (e.g. the Overlay itself was replaced); removing a detached entry would
  // trip an assert, so only remove it while it is still mounted.
  if (entry.mounted) entry.remove();
  final back = _focus;
  _focus = null;
  if (restoreFocus) back?.restore();
  return true;
}

// ───────────── Panel ─────────────

/// One level of the panel: the rows currently shown plus where the focus was.
class _Level {
  _Level({required this.title, required this.groups});

  /// Sub-level heading (the label of the item that opened it); the root
  /// level shows the track header instead.
  final String? title;
  final List<List<MenuItem>> groups;

  /// Row key of the item that opened the next level, so returning can
  /// refocus that row.
  String? openedKey;

  /// Index of the focused row when this level was left.
  int focus = 0;
}

class _TvTrackPanel extends StatefulWidget {
  const _TvTrackPanel({required this.track});
  final Track track;

  @override
  State<_TvTrackPanel> createState() => _TvTrackPanelState();
}

class _TvTrackPanelState extends State<_TvTrackPanel> {
  /// Focus scope that keeps the D-pad inside the panel; its first focusable
  /// descendant (the first row) takes the focus when the panel opens.
  final _modal = GlobalKey<ModalFocusScopeState>();

  /// Key handler node. Normally the focused row is its descendant; when the
  /// panel has no rows (empty menu) this node itself takes the focus so Back
  /// / ESC and pointer events still work.
  final _fallback = FocusNode(
    debugLabel: 'tv-track-panel',
    skipTraversal: true,
  );

  /// One FocusNode per row position (`depth/index`), so focus can be put back
  /// on the row that opened a sub-level or on the first (back) row after
  /// going back up. Created lazily during build, disposed with the panel.
  final _nodes = <String, FocusNode>{};

  late MenuSpec _spec;
  bool _specReady = false;
  List<List<MenuItem>> _more = const [];
  Set<String> _hide = const {};

  /// Drill-down stack; the last entry is the level on screen.
  final _levels = <_Level>[];

  /// A subLoad is running; further sub opens are ignored until it settles.
  bool _loadingSub = false;

  @override
  void initState() {
    super.initState();
    // The spec is built in didChangeDependencies: trackMenu depends on the
    // app scope and the localizations, which cannot be read in initState.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.microtask(() {
        if (!mounted) return;
        // No focusable row (empty menu): keep the focus on the panel itself.
        if (!(_modal.currentState?.takeFocus() ?? false)) {
          _fallback.requestFocus();
        }
      });
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_specReady) return;
    _loadSpec();
  }

  @override
  void dispose() {
    _fallback.dispose();
    for (final n in _nodes.values) {
      n.dispose();
    }
    _nodes.clear();
    super.dispose();
  }

  void _loadSpec() {
    final MenuSpec spec;
    try {
      spec = trackMenu(context, widget.track);
    } catch (_) {
      // Nothing to offer (e.g. the source went away): the panel still opens
      // (empty) and can be closed with Back.
      _specReady = true;
      _spec = const MenuSpec(groups: []);
      _levels.add(_Level(title: null, groups: const []));
      return;
    }
    _spec = spec;
    _specReady = true;
    _levels.add(_Level(title: null, groups: spec.groups));
    spec.more?.then((m) {
      if (!mounted) return;
      setState(() {
        _more = m.groups.where((g) => g.isNotEmpty).toList();
        _hide = m.hide;
      });
    }, onError: (Object _) {});
  }

  bool get _atRoot => _levels.length <= 1;

  _Level get _level => _levels.last;

  /// The groups of the level on screen, with plugin items merged at [moreAt]
  /// and hidden ids dropped (the root level only).
  List<List<MenuItem>> _visibleGroups(_Level level) {
    final base = [
      for (final g in level.groups)
        g.where((i) => i.id == null || !_hide.contains(i.id)).toList(),
    ].where((g) => g.isNotEmpty).toList();
    if (!identical(level, _levels.first)) return base;
    final at = (_spec.moreAt ?? base.length).clamp(0, base.length);
    return [...base.take(at), ..._more, ...base.skip(at)];
  }

  /// The focusable rows of [level] in display order; in a sub-level the back
  /// row (labelled with the parent item's label) comes first.
  List<MenuItem> _rows(_Level level) => [
    if (!identical(level, _levels.first))
      MenuItem('arrow-left', level.title ?? '', id: _kBackId, onTap: _pop),
    for (final g in _visibleGroups(level))
      for (final item in g)
        if (item.enabled) item,
  ];

  FocusNode _nodeFor(int depth, int index) {
    return _nodes.putIfAbsent(
      '$depth/$index',
      () => FocusNode(debugLabel: '$_rowPrefix$depth/$index'),
    );
  }

  /// Focuses row [index] of the level at [depth] once it has been laid out.
  void _focusRowAt(int depth, int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final count = _rows(_level).length;
      if (count == 0) return;
      final node = _nodes['$depth/${index.clamp(0, count - 1)}'];
      if (node == null || node.context == null || !node.canRequestFocus) {
        // The level changed again before this ran: focus the first row.
        _modal.currentState?.takeFocus();
        return;
      }
      node.requestFocus();
    });
  }

  void _push(MenuItem parent, List<List<MenuItem>> groups) {
    final index = _rows(_level)
        .indexWhere((r) => (r.id ?? r.label) == (parent.id ?? parent.label));
    setState(() {
      _level.focus = index < 0 ? 0 : index;
      _levels.add(_Level(title: parent.label, groups: groups));
    });
    _focusRowAt(_levels.length - 1, 0);
  }

  void _pop() {
    if (_atRoot) return;
    setState(() => _levels.removeLast());
    // The level we returned to remembers the row that opened the sub-level.
    _focusRowAt(_levels.length - 1, _levels.last.focus);
  }

  void _activate(MenuItem item, int depth) {
    if (!item.enabled) return;
    if (item.id == _kBackId) {
      _pop();
      return;
    }
    if (item.hasSub) {
      _openSub(item);
      return;
    }
    // Release the overlay (lease, entry, focus) BEFORE the action runs, so
    // app.open(...) / playSimilar etc. act on a clean tree and a dialog of
    // their own can take the focus.
    final tap = item.onTap;
    _close(restoreFocus: true);
    tap?.call();
  }

  Future<void> _openSub(MenuItem item) async {
    if (_loadingSub) return;
    List<List<MenuItem>>? groups = item.subGroups;
    if (groups == null) {
      List<MenuItem>? flat = item.sub;
      final load = item.subLoad;
      if (load != null) {
        _loadingSub = true;
        try {
          flat = await load();
        } catch (_) {
          return;
        } finally {
          _loadingSub = false;
        }
        // Closed (or the tree went away) while loading: drop the result.
        if (!mounted || _entry == null) return;
      }
      if (flat == null) return;
      groups = item.subSplit && flat.length > 1
          ? [flat.take(1).toList(), flat.skip(1).toList()]
          : [flat];
    }
    final visible = groups.where((g) => g.isNotEmpty).toList();
    if (visible.isEmpty || !mounted) return;
    _push(item, visible);
  }

  /// ESC and the fallback DismissIntent: close at the root, go back one
  /// level inside a sub-level.
  void _dismiss() {
    if (_atRoot) {
      closeTvTrackPanel();
    } else {
      _pop();
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      _dismiss();
      return KeyEventResult.handled;
    }
    // The host's TvInput consumes INFO / MENU before the focus tree and
    // toggles the panel from its callback; handling the key here too keeps
    // the panel self-contained for a plain-keyboard host.
    if (key == LogicalKeyboardKey.info ||
        key == LogicalKeyboardKey.contextMenu) {
      closeTvTrackPanel();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final size = MediaQuery.sizeOf(context);
    final maxH = (size.height - kTvTrackPanelMargin * 2).clamp(
      160.0,
      double.infinity,
    );
    final width = (size.width - kTvTrackPanelMargin * 2).clamp(
      0.0,
      kTvTrackPanelWidth,
    );
    return Stack(
      children: [
        // Scrim: a click outside the card closes the panel. It takes no
        // focus; the ModalFocusScope owns the remote keys.
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => closeTvTrackPanel(),
            child: const ColoredBox(color: kTvTrackPanelScrim),
          ),
        ),
        Center(
          child: Shortcuts(
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
            },
            child: Actions(
              actions: {
                DismissIntent: CallbackAction<DismissIntent>(
                  onInvoke: (_) {
                    _dismiss();
                    return null;
                  },
                ),
              },
              child: Focus(
                focusNode: _fallback,
                onKeyEvent: _onKey,
                child: ModalFocusScope(
                  key: _modal,
                  child: SizedBox(
                    width: width,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: maxH),
                      child: _card(context, l),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _card(BuildContext context, AppLocalizations l) {
    const radius = BorderRadius.all(Radius.circular(kTvTrackPanelRadius));
    return GlassSheet(
      floating: true,
      radius: kTvTrackPanelRadius,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: kTvTrackPanelSurface,
          borderRadius: radius,
          border: Border.all(color: wa(0.08)),
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
                child: _header(context),
              ),
              Container(height: 1, color: wa(0.08)),
              Flexible(child: _rowsScroll(context)),
              Container(height: 1, color: wa(0.08)),
              _hint(context, l),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final t = widget.track;
    final heading = _level.title ?? t.title;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (t.cover.isNotEmpty)
          Cover(t.cover, w: kTvTrackPanelCover, h: kTvTrackPanelCover, r: 8)
        else
          Container(
            width: kTvTrackPanelCover,
            height: kTvTrackPanelCover,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: wa(0.08),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Ico('music', size: 24, color: _mutedInk),
          ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              tx(heading, 17, w: w700, c: _ink, lines: 2),
              if (t.artist.isNotEmpty) ...[
                const SizedBox(height: 3),
                tx(t.artist, 13, w: w500, c: _mutedInk, lines: 2),
              ],
              if (t.album.isNotEmpty) ...[
                const SizedBox(height: 2),
                tx(t.album, 12, w: w500, c: _faintInk, lines: 1),
              ],
            ],
          ),
        ),
        const SizedBox(width: 10),
        const Ico('info', size: 16, color: _faintInk),
      ],
    );
  }

  Widget _hint(BuildContext context, AppLocalizations l) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 16, 10),
      child: Row(
        children: [
          const Ico('arrow-left', size: 16, color: _faintInk),
          const SizedBox(width: 8),
          Expanded(
            child: tx(l.actionBack, 12, w: w500, c: _faintInk),
          ),
        ],
      ),
    );
  }

  Widget _rowsScroll(BuildContext context) {
    if (!_specReady) {
      return const SizedBox(height: 96);
    }
    final depth = _levels.length - 1;
    final level = _level;
    final groups = _visibleGroups(level);
    final rows = <Widget>[];
    var index = 0;
    Widget rowFor(MenuItem item) {
      final i = index++;
      return _PanelRow(
        key: ValueKey('$_rowPrefix$depth/$i'),
        focusNode: _nodeFor(depth, i),
        label: item.label,
        icon: item.icon,
        enabled: item.enabled,
        danger: item.danger,
        checked: item.checked,
        hasSub: item.hasSub,
        onActivate: item.enabled ? () => _activate(item, depth) : null,
      );
    }

    if (depth > 0) {
      rows.add(rowFor(_rows(level).first));
    }
    var first = rows.isEmpty;
    for (final g in groups) {
      if (!first) {
        rows.add(
          Container(
            height: 1,
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            color: wa(0.08),
          ),
        );
      }
      first = false;
      for (final item in g) {
        rows.add(rowFor(item));
      }
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: rows,
      ),
    );
  }
}

// ───────────── Row ─────────────

/// One option row: 48 px high, 12 px radius, icon glyph + label (+ check /
/// chevron). Focus is drawn as the app's TV block highlight (accent tint +
/// 2 px accent border, like the rail / tabs / Now Playing's buttons) and
/// follows D-pad focus; OK (ActivateIntent) and a pointer click both call
/// [onActivate]. Disabled rows stay visible, dimmed and unfocusable.
class _PanelRow extends StatefulWidget {
  const _PanelRow({
    super.key,
    required this.focusNode,
    required this.label,
    required this.icon,
    required this.enabled,
    this.danger = false,
    this.checked = false,
    this.hasSub = false,
    this.onActivate,
  });

  final FocusNode focusNode;
  final String label;
  final String icon;
  final bool enabled;
  final bool danger;
  final bool checked;
  final bool hasSub;
  final VoidCallback? onActivate;

  @override
  State<_PanelRow> createState() => _PanelRowState();
}

class _PanelRowState extends State<_PanelRow> {
  bool _focused = false;
  bool _hovered = false;

  bool get _enabled => widget.enabled && widget.onActivate != null;

  void _setFocus(bool v) {
    if (!mounted || _focused == v) return;
    setState(() => _focused = v);
    if (v) {
      // Keep the focused row visible when the list scrolls.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_focused) return;
        Scrollable.ensureVisible(context, alignment: 0.5);
      });
    }
  }

  void _activate() {
    if (!mounted || !_enabled) return;
    widget.onActivate?.call();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _enabled;
    final colour = !enabled
        ? _faintInk.withValues(alpha: 0.55)
        : widget.danger
        ? heart
        : _ink;
    final iconColour = !enabled
        ? _faintInk.withValues(alpha: 0.55)
        : widget.danger
        ? heart
        : _mutedInk;
    final active = enabled && (_focused || _hovered);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: FocusableActionDetector(
        focusNode: widget.focusNode,
        enabled: enabled,
        onFocusChange: _setFocus,
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _activate();
              return null;
            },
          ),
        },
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          onEnter: (_) {
            if (!_hovered) setState(() => _hovered = true);
          },
          onExit: (_) {
            if (_hovered) setState(() => _hovered = false);
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: enabled ? _activate : null,
            child: Container(
              height: kTvTrackPanelRowHeight,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: active ? accent.withValues(alpha: 0.14) : null,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: active
                      ? accent.withValues(alpha: 0.95)
                      : const Color(0x00000000),
                  width: 2,
                ),
              ),
              child: Row(
                children: [
                  if (widget.icon.isNotEmpty) ...[
                    Ico(widget.icon, size: 20, color: iconColour),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: tx(widget.label, 15, w: w600, c: colour),
                  ),
                  if (widget.hasSub)
                    const Ico('chevron-right', size: 16, color: _faintInk),
                  if (widget.checked)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Ico(
                        'check',
                        size: 16,
                        color: enabled ? accent : _faintInk,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
