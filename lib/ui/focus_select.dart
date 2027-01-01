// TV gamepad-style "Navigation" controls: focus = select.
//
// See docs/tv-dpad-navigation.md. Navigation controls (tabs, segmented
// controls, sort / filter bars) are not confirmed with OK: when the D-pad
// lands on the bar the whole bar highlights, and LEFT / RIGHT switch the
// active item immediately while the page content follows. [TvFocusSelectBar]
// is the single focus stop all of those bars share; it never draws the
// generic [Tap] focus ring — each bar paints its own whole-bar highlight.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../motion.dart';
import '../theme.dart';
import 'tap.dart' show TvTween;

/// The console-style look of a focused Navigation bar — shared by [LineTabs],
/// [TextTabs] and [Segmented] (see docs/tv-dpad-navigation.md).
///
/// It is a tinted rounded rectangle with a small corner radius ([cornerRadius],
/// 8 px — deliberately not a capsule / pill / superellipse) that WRAPS the
/// whole bar with padding on every side: the bar lays it out behind its
/// labels / underline and it extends [inset] beyond the bar's layout box, so
/// it never cuts through the text. On top: a crisp 2 px accent border and a
/// flat 3 px outer halo (a plain tint, no blur — cheap on TV GPUs and much
/// stronger than the generic [Tap] action ring, so a focused Navigation bar
/// reads as the current "mode" at a glance). `LineTabs`, `TextTabs` and
/// `Segmented` all use the same shape, so the language is cohesive.
///
/// The fade in / out is a [TvTween], which keeps its ~180 ms duration on TV
/// where the system reports animations disabled. Place it as a child of a
/// [Stack] with `clipBehavior: Clip.none`; it never shifts the page layout.
class TvFocusSelectHighlight extends StatelessWidget {
  const TvFocusSelectHighlight({
    super.key,
    required this.focused,
    this.radius = cornerRadius,
    this.inset = const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
  });

  final bool focused;

  /// Corner radius of the tinted block (the outer halo is [halo] larger).
  final double radius;

  /// The shared small corner radius of the focus block for every Navigation
  /// bar (LineTabs, TextTabs, Segmented): a small-radius rounded rectangle,
  /// not a capsule.
  static const double cornerRadius = 8;

  /// How far the highlight extends beyond the bar's layout box on each side:
  /// the visible padding between the labels and the border is `inset - halo`.
  final EdgeInsets inset;

  /// Width of the flat outer halo ring.
  static const double halo = 3;

  /// Width of the accent border.
  static const double borderWidth = 2;

  /// Accent opacity of the tinted block, border and halo while focused.
  static const double fillAlpha = 0.16;
  static const double borderAlpha = 0.95;
  static const double haloAlpha = 0.14;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      // Negative insets on purpose: the highlight is BIGGER than the bar and
      // wraps it with padding (a positive inset shrank it inside the labels).
      left: -inset.left,
      right: -inset.right,
      top: -inset.top,
      bottom: -inset.bottom,
      child: IgnorePointer(
        child: TvTween(
          value: focused ? 1 : 0,
          builder: (context, t) => Stack(
            fit: StackFit.expand,
            children: [
              // Flat outer halo: a lighter 3 px ring around the border,
              // concentric with the block (radius + halo).
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius + halo),
                  color: accent.withValues(alpha: haloAlpha * t),
                ),
              ),
              // The tinted block with the accent border, inset by the halo so
              // the ring shows around it. The block's fill composites over the
              // halo, giving the interior a touch more accent than the rim.
              Padding(
                padding: const EdgeInsets.all(halo),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(radius),
                    color: accent.withValues(alpha: fillAlpha * t),
                    border: Border.all(
                      color: accent.withValues(alpha: borderAlpha * t),
                      width: borderWidth,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A Navigation control for the TV layout: the whole bar is ONE focus stop.
///
/// [builder] is called with `focused == true` while the bar holds D-pad
/// focus, so the bar paints its own whole-bar highlight (no per-item focus
/// ring). LEFT / RIGHT call [onStep] with -1 / +1 straight away (UP / DOWN
/// when [axis] is [Axis.vertical], as in the TV rail's tab list); return
/// `true` from [onStep] when the selection changed to consume the key. Return
/// `false` when the selection already sits at the end of the bar: the key is
/// then left to the TV shell's routing, so LEFT at the first item of a row
/// goes to the rail and RIGHT moves on to the next control of the same row
/// (on the rail, UP at the top goes to the Now Playing cover and DOWN at the
/// bottom to the avatar), per the shell's rules.
///
/// OK (remote select / enter / gamepad A) is deliberately a no-op unless the
/// host passes [onActivate]: a Navigation bar is changed by focus, never
/// confirmed, and pressing OK must not draw a confirm ring or trigger anything
/// behind the bar. A bar with a secondary action the remote could not
/// otherwise reach — the library / playlist sort row flipping A-Z <-> Z-A —
/// passes [onActivate] for OK. UP / DOWN are not intercepted, so the normal
/// row-by-row traversal finds the bar as one stop and leaves it for the row
/// above / below.
///
/// Focus retention: the bar keeps its own [FocusNode] for the lifetime of its
/// element, so ordinary rebuilds — the host rebuilding with a new selection
/// after [onStep], content below reloading — keep focus on the bar. If the
/// host may rebuild the bar away (different widget type / key, an
/// AnimatedSwitcher, a loading state replacing the header), give it a stable
/// [focusNode] owned by the host and call `requestFocus()` again, or keep the
/// bar at the same position in the tree with a stable key.
class TvFocusSelectBar extends StatefulWidget {
  const TvFocusSelectBar({
    super.key,
    required this.builder,
    required this.onStep,
    this.onActivate,
    this.focusNode,
    this.autofocus = false,
    this.enabled = true,
    this.semanticLabel,
    this.axis = Axis.horizontal,
  });

  /// Paints the bar; `focused` is true while the bar holds D-pad focus.
  final Widget Function(BuildContext context, bool focused) builder;

  /// Called with -1 for LEFT and +1 for RIGHT; returns whether the selection
  /// moved (true consumes the key, false lets the shell move the focus).
  final bool Function(int delta) onStep;

  /// Called when OK is pressed on the bar. Most Navigation bars leave this
  /// null: OK is a consumed no-op and the bar is changed by focus alone. A bar
  /// with a secondary action (the sort row toggling the sort direction) uses
  /// it so the remote can reach that action without a pointer.
  final VoidCallback? onActivate;

  /// Optional host-owned focus node (TV only). Pass a stable node when the
  /// bar may be rebuilt into another slot so the host can restore focus; when
  /// null the bar creates its own node and keeps it across rebuilds.
  final FocusNode? focusNode;

  /// Takes the focus when nothing else has it.
  final bool autofocus;

  /// When false the bar is skipped by D-pad traversal and ignores LEFT/RIGHT.
  final bool enabled;

  /// Optional name read by screen readers (e.g. the active item).
  final String? semanticLabel;

  /// Which arrow pair steps through the bar: LEFT / RIGHT for a horizontal
  /// bar (default), UP / DOWN for a vertical one (the TV rail's tab list).
  final Axis axis;

  @override
  State<TvFocusSelectBar> createState() => _TvFocusSelectBarState();
}

class _TvFocusSelectBarState extends State<TvFocusSelectBar> {
  FocusNode? _ownNode;
  bool _focused = false;

  FocusNode get _node =>
      widget.focusNode ?? (_ownNode ??= FocusNode(debugLabel: 'TvFocusSelectBar'));

  @override
  void dispose() {
    _ownNode?.dispose();
    super.dispose();
  }

  void _setFocused(bool focused) {
    if (_focused == focused) return;
    setState(() => _focused = focused);
    if (focused) {
      // Bring the focused bar into view when it lives in a scroll view
      // (settings rows, long pages), like [Tap] does.
      Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: motion(const Duration(milliseconds: 140)),
        curve: Curves.easeOut,
      );
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!widget.enabled) return KeyEventResult.ignored;
    // Only act on key-down and auto-repeat (holding LEFT / RIGHT keeps
    // stepping); key-ups are left alone.
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final int delta;
    if (widget.axis == Axis.vertical) {
      if (key == LogicalKeyboardKey.arrowUp) {
        delta = -1;
      } else if (key == LogicalKeyboardKey.arrowDown) {
        delta = 1;
      } else {
        return KeyEventResult.ignored;
      }
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      delta = -1;
    } else if (key == LogicalKeyboardKey.arrowRight) {
      delta = 1;
    } else {
      return KeyEventResult.ignored;
    }
    // Consume only when the selection actually moved; at the end of the bar
    // the shell's row routing takes over (LEFT -> rail, RIGHT -> next row
    // control or stop).
    return widget.onStep(delta)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.semanticLabel;
    Widget child = label == null
        ? widget.builder(context, _focused)
        : Semantics(
            container: true,
            label: label,
            child: widget.builder(context, _focused),
          );
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          // OK on a Navigation bar: no confirmation and no ring. It only runs
          // [onActivate] when the host gave the bar a secondary action.
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onActivate?.call();
              return null;
            },
          ),
        },
        child: Focus(
          focusNode: _node,
          autofocus: widget.autofocus,
          canRequestFocus: widget.enabled,
          skipTraversal: false,
          onFocusChange: _setFocused,
          onKeyEvent: _onKey,
          child: child,
        ),
      ),
    );
  }
}
