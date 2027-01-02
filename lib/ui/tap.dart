// Common widgets: hover, focus, press: Tap, PressScale.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../theme.dart';
import '../tv.dart';
import 'menu.dart';
import 'tip.dart';

// ───────────── Hover / press ─────────────

typedef HoverBuilder = Widget Function(
  BuildContext context,
  bool hover,
  bool pressed,
);

/// Button tooltips only appear within this scope (bottom mini player bar, Now Playing's bottom player bar).
class TipScope extends InheritedWidget {
  const TipScope({super.key, required super.child});

  static bool enabled(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TipScope>() != null;

  @override
  bool updateShouldNotify(TipScope oldWidget) => false;
}

/// Opens the context menu of the focused control (the remote's menu key).
class _MenuIntent extends Intent {
  const _MenuIntent();
}

/// The base for every tappable element: hover, press, tap, context menu, tooltip.
///
/// On a TV the same element is reached with the remote's directional pad:
/// [FocusableActionDetector] makes it focusable, D-pad center (select/enter)
/// activates [onTap], the menu key opens [onMenu], and focus is shown through
/// the same `hover` flag the builder already gets for a mouse hover.
class Tap extends StatefulWidget {
  const Tap({
    super.key,
    required this.builder,
    this.onTap,
    this.onMenu,
    this.tip,
    this.tipOnCover = false,
    this.cursor = SystemMouseCursors.click,
    this.onHover,
    this.onDoubleTap,
    this.semanticLabel,
    this.toggled,
    this.selected,
    this.focusNode,
    this.autofocus = false,
    this.canRequestFocus = true,
    this.focusRing = true,
    this.focusRadius = 14,
    this.focusRingCircle = false,
  });

  final HoverBuilder builder;

  /// Name read by screen readers; falls back to [tip], then to the merged text inside.
  final String? semanticLabel;

  /// State of toggle controls (screen readers say "on / off").
  final bool? toggled;

  /// Whether it's the selected one in a one-of-many control like segments or tabs.
  final bool? selected;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final void Function(Offset global)? onMenu;
  final String? tip;
  final bool tipOnCover;
  final MouseCursor cursor;
  final ValueChanged<bool>? onHover;

  /// Focus node for the element; one is created internally when null.
  final FocusNode? focusNode;

  /// Takes the focus when nothing else has it (used for a page's first item).
  final bool autofocus;

  /// Set false to keep the element out of D-pad / keyboard traversal.
  final bool canRequestFocus;

  /// Draws an accent ring around the element while it has D-pad focus on a TV.
  /// Buttons that draw their own ring pass false.
  final bool focusRing;

  /// Corner radius of the focus ring.
  final double focusRadius;

  /// Draw the focus ring as a circle (round buttons) instead of a rounded square.
  final bool focusRingCircle;

  @override
  State<Tap> createState() => _TapState();
}

class _TapState extends State<Tap> {
  /// Pointer is over the element.
  bool _hover = false;

  /// The element has keyboard / D-pad focus.
  bool _focused = false;

  /// The focus system asks for a visible focus highlight (traditional mode).
  bool _showFocusHighlight = false;

  bool _pressed = false;

  bool get _interactive =>
      widget.onTap != null ||
      widget.onDoubleTap != null ||
      widget.onMenu != null;

  /// Focus counts as hover when the TV layout is on (the remote never hovers)
  /// or when the focus system asks for a highlight (keyboard on desktop).
  bool get _focusShown => _focused && (tvLayout || _showFocusHighlight);

  bool get _hovered => _hover || _focusShown;

  bool _lastHoverSent = false;

  @override
  void initState() {
    super.initState();
    menuOwner.addListener(_owner);
  }

  @override
  void dispose() {
    menuOwner.removeListener(_owner);
    if (menuOwner.value == this) menuOwner.value = null;
    super.dispose();
  }

  bool _owned = false;
  void _owner() {
    final o = menuOwner.value == this;
    if (o != _owned) setState(() => _owned = o);
  }

  void _sendHover() {
    final h = _hovered;
    if (h == _lastHoverSent) return;
    _lastHoverSent = h;
    widget.onHover?.call(h);
  }

  void _setHover(bool v) {
    if (_hover == v) return;
    setState(() => _hover = v);
    _sendHover();
  }

  void _setFocus(bool v) {
    if (_focused == v) return;
    setState(() => _focused = v);
    _sendHover();
    if (v) {
      // Bring the focused element into view (lists, rows, shelves).
      Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
      );
    }
  }

  void _setShowFocusHighlight(bool v) {
    if (_showFocusHighlight == v) return;
    setState(() => _showFocusHighlight = v);
    _sendHover();
  }

  /// D-pad center / Enter on the focused element.
  void _activate() {
    if (!mounted) return;
    final tap = widget.onTap;
    if (tap != null) {
      tap();
    } else {
      widget.onDoubleTap?.call();
    }
  }

  /// Remote menu key: open the same context menu as a right-click.
  void _openMenu() {
    final onMenu = widget.onMenu;
    if (onMenu == null) return;
    final box = context.findRenderObject();
    final center = box is RenderBox && box.hasSize
        ? box.localToGlobal(box.size.center(Offset.zero))
        : Offset.zero;
    // Keep this row's hover style while its menu is open.
    menuOwner.value = this;
    onMenu(center);
  }

  @override
  Widget build(BuildContext context) {
    Widget child = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap,
      onDoubleTap: widget.onDoubleTap,
      onSecondaryTapUp: widget.onMenu == null
          ? null
          : (d) {
              widget.onMenu!(d.globalPosition);
              // Keep this row's hover style while the menu is open
              menuOwner.value = this;
            },
      child: widget.builder(context, _hovered || _owned, _pressed),
    );
    if (widget.focusRing && tvLayout && _focused) {
      // A clear ring so the remote user always sees where the focus is.
      child = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: widget.focusRingCircle
            ? BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: accent, width: 2.5),
              )
            : BoxDecoration(
                border: Border.all(color: accent, width: 3),
                borderRadius: BorderRadius.circular(widget.focusRadius),
              ),
        child: child,
      );
    }
    // Only the bottom player (inside TipScope) shows button tooltips
    if (widget.tip != null && TipScope.enabled(context)) {
      child = TipAnchor(
        text: widget.tip!,
        show: _hover && !_pressed,
        onCover: widget.tipOnCover,
        child: child,
      );
    }
    child = MouseRegion(
      cursor: widget.cursor,
      onEnter: (_) => _setHover(true),
      onExit: (_) => _setHover(false),
      child: child,
    );
    if (_interactive && !widget.canRequestFocus) {
      child = ExcludeFocus(child: child);
    }
    if (_interactive) {
      child = FocusableActionDetector(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        enabled: true,
        mouseCursor: widget.cursor,
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.contextMenu): _MenuIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _activate();
              return null;
            },
          ),
          _MenuIntent: CallbackAction<_MenuIntent>(
            onInvoke: (_) {
              _openMenu();
              return null;
            },
          ),
        },
        onFocusChange: _setFocus,
        onShowFocusHighlight: _setShowFocusHighlight,
        child: child,
      );
    }
    // Screen readers: tappable things are buttons, and their inner text merges into the button name (icon buttons use the tooltip)
    if (widget.onTap == null && widget.onMenu == null) return child;
    return MergeSemantics(
      child: Semantics(
        button: widget.toggled == null,
        toggled: widget.toggled,
        selected: widget.selected,
        inMutuallyExclusiveGroup: widget.selected != null ? true : null,
        enabled: widget.onTap != null,
        label: widget.semanticLabel ?? widget.tip,
        child: child,
      ),
    );
  }
}

/// Scales down slightly when pressed.
class PressScale extends StatelessWidget {
  const PressScale({
    super.key,
    required this.pressed,
    required this.child,
    this.down = 0.92,
    this.hover = false,
    this.up = 1,
  });
  final bool pressed, hover;
  final double down, up;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: pressed ? down : (hover ? up : 1),
      duration: const Duration(milliseconds: 220),
      curve: pressed ? Curves.easeOut : bouncy,
      child: child,
    );
  }
}

/// The remote's OK keys: the D-pad centre (`select`), Enter, numpad Enter,
/// space and the gamepad A button — the same set [TvFocusSelectBar] and the
/// global TV input use. Custom `Focus.onKeyEvent` handlers on pages (e.g. the
/// library album shelf) match this set so OK works like it does on a [Tap].
bool isTvOkKey(LogicalKeyboardKey key) =>
    key == LogicalKeyboardKey.select ||
    key == LogicalKeyboardKey.enter ||
    key == LogicalKeyboardKey.numpadEnter ||
    key == LogicalKeyboardKey.space ||
    key == LogicalKeyboardKey.gameButtonA;

/// Duration of the TV focus feedback tweens (nav-bar highlight fade, card
/// focus scale, segmented knob slide). They keep this duration on the TV even
/// when the platform reports animations disabled — see [TvTween].
const kTvFocusAnim = Duration(milliseconds: 180);

/// Eases a [double] toward [value] over [duration], keeping the duration even
/// when the platform reports animations disabled.
///
/// On the TV the system reports `transition_animation_scale` 0, i.e.
/// `disableAnimations`. Every implicit animation ([AnimatedContainer],
/// [AnimatedScale], [TweenAnimationBuilder]…) runs at 5 % of its duration
/// then, which makes focus changes look like hard cuts. Focus feedback is
/// state, not decoration: these short opacity / scale / offset tweens use
/// [AnimationBehavior.preserve] so they stay visible on the TV. Keep them to
/// cheap painted properties (no blur, no layout).
class TvTween extends StatefulWidget {
  const TvTween({
    super.key,
    required this.value,
    required this.builder,
    this.duration = kTvFocusAnim,
    this.curve = Curves.easeOutCubic,
  });

  /// Target value; the first build starts at it without animating.
  final double value;
  final Duration duration;
  final Curve curve;
  final Widget Function(BuildContext context, double value) builder;

  @override
  State<TvTween> createState() => _TvTweenState();
}

class _TvTweenState extends State<TvTween> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    value: widget.value,
    animationBehavior: AnimationBehavior.preserve,
  );

  @override
  void didUpdateWidget(TvTween old) {
    super.didUpdateWidget(old);
    if (widget.value != old.value || widget.duration != old.duration) {
      _c.animateTo(widget.value, duration: widget.duration, curve: widget.curve);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, _) => widget.builder(context, _c.value),
  );
}

/// The TV card focus feel, game-console style: every cover card sits slightly
/// smaller while it is not focused ([idle], 0.94) and the focused card grows
/// to its full layout size ([active], 1.0) in a short ease-out — the same
/// "paused cover is smaller" idea as Now Playing.
///
/// Only the artwork is transformed, around its top centre: the card never
/// paints outside its layout slot (so rows never jump and nothing needs extra
/// padding to avoid clipping) and the focused cover is visibly larger than
/// its neighbours. Desktop and phones keep the old hover zoom (1 → [hover]).
class TvCardScale extends StatelessWidget {
  const TvCardScale({
    super.key,
    required this.focused,
    required this.child,
    this.hover = 1.03,
    this.idle = 0.94,
    this.active = 1.0,
    this.alignment = Alignment.topCenter,
  });

  final bool focused;
  final Widget child;

  /// Desktop / phone hover zoom factor.
  final double hover;

  /// TV: scale while unfocused / focused.
  final double idle, active;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    if (!tvLayout) {
      return AnimatedScale(
        scale: focused ? hover : 1,
        duration: fast,
        curve: Curves.easeOut,
        child: child,
      );
    }
    return TvTween(
      value: focused ? 1 : 0,
      // Repaint boundary inside the scale: the focused-card grow only
      // recomposites the transform; the card's cover raster is not repainted.
      builder: (context, t) => Transform.scale(
        scale: idle + (active - idle) * t,
        alignment: alignment,
        child: RepaintBoundary(child: child),
      ),
    );
  }
}
