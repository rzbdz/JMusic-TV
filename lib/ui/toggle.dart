// Common widgets: switch, segments.

import 'package:flutter/widgets.dart';

import '../motion.dart';
import '../theme.dart';
import '../tv.dart';
import 'focus_select.dart';
import 'tap.dart';

// ───────────── Switch / segments ─────────────

/// A 44×26 switch whose knob moves with a spring and stretches when pressed.
class Toggle extends StatelessWidget {
  const Toggle({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final cb = onChanged;
    return Tap(
      onTap: cb == null ? null : () => cb(!value),
      toggled: value,
      builder: (_, h, p) {
        Widget body(double k, double w) => Container(
          width: 44,
          height: 26,
          decoration: squircle(13, color: Color.lerp(P.raised, accent, k)),
          child: Stack(
            children: [
              Positioned(
                top: 3,
                left: 3 + (18 + 20 - w) * k,
                child: AnimatedContainer(
                  duration: motion(fast),
                  width: w,
                  height: 20,
                  decoration: squircle(
                    10,
                    color: Color.lerp(
                      P.dark ? P.muted : white,
                      P.dark ? P.ground : white,
                      k,
                    ),
                    // TV (reduceMotion): no soft knob shadow, no springy tween.
                    shadows: (P.dark || reduceMotion)
                        ? null
                        : [
                            BoxShadow(
                              color: ba(0.2),
                              blurRadius: 4,
                              offset: const Offset(0, 1),
                            ),
                          ],
                  ),
                ),
              ),
            ],
          ),
        );
        return Opacity(
          opacity: cb == null ? 0.45 : 1,
          child: reduceMotion
              ? body(value ? 1 : 0, 20)
              : TweenAnimationBuilder<double>(
                  tween: Tween(end: value ? 1 : 0),
                  duration: const Duration(milliseconds: 320),
                  curve: const SpringCurve(bounce: 0.2),
                  builder: (_, k, _) {
                    final kc = k.clamp(0.0, 1.0);
                    return body(kc, p && cb != null ? 24.0 : 20.0);
                  },
                ),
        );
      },
    );
  }
}

/// Segmented control with a white knob.
///
/// On a TV it is a gamepad-style Navigation control: the whole pill is one
/// focus stop, the knob follows LEFT / RIGHT immediately (no OK), and the
/// focused pill gets an accent ring with brighter labels. Pointer taps still
/// pick a segment directly. Desktop and phone keep the per-segment [Tap].
class Segmented extends StatelessWidget {
  const Segmented({
    super.key,
    required this.labels,
    required this.selected,
    required this.onChanged,
    required this.width,
    this.height = 36,
    this.focusNode,
  });
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;
  final double width, height;

  /// TV only: focus node of the bar's single focus stop (created internally
  /// when null). See [TvFocusSelectBar] for when to pass a stable one.
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    if (tvLayout) return _tv(context);
    final cw = (width - 8) / labels.length;
    return Container(
      width: width,
      height: height,
      decoration: squircle(height / 2, color: P.raised),
      child: Stack(
        children: [
          AnimatedPositioned(
            duration: motion(const Duration(milliseconds: 360)),
            curve: motionCurve(const SpringCurve(bounce: 0.12)),
            left: 4 + selected * cw,
            top: 4,
            width: cw,
            height: height - 8,
            child: Container(
              decoration: squircle(
                (height - 8) / 2,
                color: P.thumb,
                shadows: motionShadows([
                  BoxShadow(
                    color: ba(0.25),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ]),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(4),
            child: Row(
              children: [
                for (var i = 0; i < labels.length; i++)
                  SizedBox(
                    width: cw,
                    child: Tap(
                      onTap: () => onChanged(i),
                      selected: i == selected,
                      builder: (_, h, _) => Center(
                        child: AnimatedDefaultTextStyle(
                          duration: motion(fast),
                          style: ts(
                            13,
                            w: w700,
                            f: F.semi,
                            c: i == selected ? darkInk : (h ? P.ink : P.muted),
                          ),
                          child: CjkText(labels[i]),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// TV: focus = select. One focus stop for the pill; LEFT / RIGHT move the
  /// knob right away, OK is a no-op, and the whole control shows the focus
  /// through the shared [TvFocusSelectHighlight] block wrapping it with
  /// padding. The knob slide is a [TvTween], so it keeps its duration on TV
  /// (implicit animations collapse to 5 % when the system reports animations
  /// disabled).
  Widget _tv(BuildContext context) {
    final n = labels.length;
    final cw = (width - 8) / n;
    final sel = n == 0 ? 0 : selected.clamp(0, n - 1);
    // Capsule ring concentric with the pill: pill radius + padding.
    const inset = EdgeInsets.all(10);
    final ringRadius = height / 2 + inset.top;
    return TvFocusSelectBar(
      focusNode: focusNode,
      semanticLabel: n == 0 ? null : labels[sel],
      onStep: (delta) {
        final next = (sel + delta).clamp(0, n - 1);
        if (next == sel) return false;
        onChanged(next);
        return true;
      },
      builder: (context, focused) => Stack(
        clipBehavior: Clip.none,
        children: [
          TvFocusSelectHighlight(
            focused: focused,
            radius: ringRadius,
            inset: inset,
          ),
          SizedBox(
            width: width,
            height: height,
            child: Stack(
              children: [
                AnimatedContainer(
                  duration: motion(fast),
                  decoration: squircle(
                    height / 2,
                    color: focused ? P.hover : P.raised,
                  ),
                ),
                // Sliding knob: preserved tween, short ease-out (no spring).
                Padding(
                  padding: const EdgeInsets.all(4),
                  child: TvTween(
                    value: sel.toDouble(),
                    duration: const Duration(milliseconds: 220),
                    builder: (context, v) => Align(
                      alignment: Alignment.centerLeft,
                      child: Transform.translate(
                        offset: Offset(v * cw, 0),
                        child: SizedBox(
                          width: cw,
                          height: height - 8,
                          child: DecoratedBox(
                            decoration: squircle(
                              (height - 8) / 2,
                              color: P.thumb,
                              shadows: motionShadows([
                                BoxShadow(
                                  color: ba(0.25),
                                  blurRadius: 6,
                                  offset: const Offset(0, 2),
                                ),
                              ]),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(4),
                  child: Row(
                    children: [
                      for (var i = 0; i < n; i++)
                        SizedBox(
                          width: cw,
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                if (i != sel) onChanged(i);
                              },
                              child: Center(
                                child: AnimatedDefaultTextStyle(
                                  duration: motion(fast),
                                  style: ts(
                                    13,
                                    w: w700,
                                    f: F.semi,
                                    c: i == sel
                                        ? darkInk
                                        : (focused ? P.ink : P.muted),
                                  ),
                                  child: CjkText(labels[i]),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
