// Common widgets: tags, badges, tabs, section titles.

import 'package:flutter/widgets.dart';

import '../l10n/l10n.dart';
import '../motion.dart';
import '../theme.dart';
import '../tv.dart';
import 'focus_select.dart';
import 'tap.dart';

/// Small tag (Sketch component Tag: 28 high, capsule, white 8%, hover white 20%), tappable.
/// Selected ones (sub-tabs) are black text on #F7F7F8.
class UiTag extends StatelessWidget {
  const UiTag(
    this.label, {
    super.key,
    required this.onTap,
    this.selected = false,
  });
  final String label;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) => Tap(
    onTap: onTap,
    builder: (_, h, p) => PressScale(
      pressed: p,
      down: 0.95,
      child: AnimatedContainer(
        duration: motion(fast),
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        // No alignment: setting it makes it fill the whole row inside Wrap
        decoration: squircle(
          14,
          color: selected
              ? P.ink
              : (P.dark ? wa(h ? 0.2 : 0.08) : ba(h ? 0.12 : 0.05)),
        ),
        child: Center(
          widthFactor: 1,
          child: tx(
            label,
            13,
            w: w700,
            f: F.semi,
            c: selected ? P.ground : null,
          ),
        ),
      ),
    ),
  );
}

/// Small badge (Sketch component Badge: 20 high, radius 6, padding 6; emphasis / normal).
class UiBadge extends StatelessWidget {
  const UiBadge(this.label, {super.key, this.accented = false});
  final String label;
  final bool accented;

  @override
  Widget build(BuildContext context) {
    final bg = accented ? accent : (P.dark ? wa(0.12) : ba(0.08));
    final fg = accented ? P.ground : (P.dark ? wa(0.8) : P.muted);
    return Container(
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: squircle(6, color: bg),
      child: tx(label, 11, w: accented ? w700 : w600, c: fg),
    );
  }
}

/// Capsule tabs on a cover-color background (top of Now Playing and Coverflow; Sketch Tab / capsule spec).
class CoverPill extends StatelessWidget {
  const CoverPill({
    super.key,
    required this.label,
    this.count,
    required this.active,
    this.onTap,
    this.enabled = true,
  });
  final String label;
  final String? count;
  final bool active, enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tap(
      onTap: enabled ? onTap : null,
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      builder: (_, h, p) => PressScale(
        pressed: p && enabled,
        down: 0.95,
        child: AnimatedContainer(
          duration: motion(const Duration(milliseconds: 160)),
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          alignment: Alignment.center,
          decoration: squircle(
            20,
            color: active
                ? const Color(0xFFF7F7F8)
                : (p && enabled
                      ? wa(0.04)
                      : (h && enabled ? wa(0.12) : wa(0.08))),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              tx(
                label,
                14,
                w: w700,
                f: F.semi,
                c: active
                    ? darkInk
                    : (enabled ? const Color(0xFFF7F7F8) : wa(0.4)),
              ),
              if (count != null) ...[
                const SizedBox(width: 6),
                tx(
                  count!,
                  12,
                  w: w700,
                  c: active ? ba(0.5) : wa(enabled ? 0.5 : 0.25),
                  tnum: true,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Underlined text toggle like "Title A–Z / Release date".
///
/// On a TV it is a gamepad-style Navigation control: the whole row is one
/// focus stop, LEFT / RIGHT move the underline immediately (no OK), and the
/// focused bar gets the shared [TvFocusSelectHighlight] block wrapping it
/// with padding, an accent selected label and accent underline while the
/// other labels brighten to full ink. Pointer taps still pick a tab
/// directly. Desktop and phone keep the per-tab [Tap].
class TextTabs extends StatelessWidget {
  const TextTabs({
    super.key,
    required this.labels,
    required this.selected,
    required this.onChanged,
    this.onActivate,
    this.gap = 20,
    this.variants,
    this.color,
    this.selectedColor,
    this.indicatorColor,
    this.focusNode,
  });
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;
  final double gap;

  /// Label colours; the unselected ones default to [P.faint] ([P.muted] on
  /// hover) and the selected one to [P.ink].
  final Color? color, selectedColor;

  /// Colour of the underline under the selected tab, [P.ink] by default.
  final Color? indicatorColor;

  /// Other texts a tab can show, such as the opposite sort direction. Each slot
  /// is then as wide as its widest variant, so switching tabs or flipping a
  /// label moves the underline without shifting the rest of the row.
  final List<List<String>>? variants;

  /// TV only: called when OK is pressed on the bar. Leave null for a plain
  /// tab bar (OK is a no-op); a sort bar passes the direction toggle so the
  /// remote can flip A-Z / Z-A. See [TvFocusSelectBar.onActivate].
  final VoidCallback? onActivate;

  /// TV only: focus node of the bar's single focus stop (created internally
  /// when null). See [TvFocusSelectBar] for when to pass a stable one.
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final n = labels.length;
    final sel = n == 0 ? 0 : selected.clamp(0, n - 1);
    if (tvLayout) {
      return TvFocusSelectBar(
        focusNode: focusNode,
        semanticLabel: n == 0 ? null : labels[sel],
        onActivate: onActivate,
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
              radius: TvFocusSelectHighlight.radiusFor(25, 8),
              inset: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < n; i++) ...[
                  if (i > 0) SizedBox(width: gap),
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onChanged(i),
                      child: _tab(i, sel, hover: false, focused: focused),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < n; i++) ...[
          if (i > 0) SizedBox(width: gap),
          Tap(
            onTap: () => onChanged(i),
            builder: (_, h, _) => _tab(i, sel, hover: h, focused: false),
          ),
        ],
      ],
    );
  }

  /// One label slot: text as wide as its widest [variants] copy, with the
  /// underline under the selected one.
  Widget _tab(int i, int sel, {required bool hover, required bool focused}) {
    final style = ts(13, w: w700, f: F.semi);
    final active = i == sel;
    final labelColor = active
        ? (focused ? accent : (selectedColor ?? P.ink))
        : (color ?? (focused ? P.ink : (hover ? P.muted : P.faint)));
    final underlineColor = focused ? accent : (indicatorColor ?? P.ink);
    return IntrinsicWidth(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(
            alignment: AlignmentDirectional.centerStart,
            children: [
              AnimatedDefaultTextStyle(
                duration: motion(fast),
                style: ts(13, w: w700, f: F.semi, c: labelColor),
                child: CjkText(labels[i]),
              ),
              // Invisible copies of the other labels this tab can show
              // keep its width fixed
              for (final variant in variants?[i] ?? const <String>[])
                if (variant != labels[i])
                  ExcludeSemantics(
                    child: Opacity(
                      opacity: 0,
                      child: DefaultTextStyle(
                        style: style,
                        child: CjkText(variant),
                      ),
                    ),
                  ),
            ],
          ),
          const SizedBox(height: 6),
          AnimatedOpacity(
            duration: motion(const Duration(milliseconds: 150)),
            opacity: active ? 1 : 0,
            child: Container(
              height: 2,
              decoration: squircle(1, color: underlineColor),
            ),
          ),
        ],
      ),
    );
  }
}

/// Section title + "All" on the right.
class SectionTitle extends StatelessWidget {
  const SectionTitle(
    this.title, {
    super.key,
    this.onAll,
    this.allLabel,
    this.count,
  });
  final String title;
  final String? count;
  final VoidCallback? onAll;
  final String? allLabel;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 28,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          tx(title, 20, w: w700, f: F.semi),
          if (count != null) ...[
            const SizedBox(width: 8),
            tx(count!, 14, w: w700, c: P.faint),
          ],
          const Spacer(),
          if (onAll != null)
            Tap(
              onTap: onAll,
              builder: (_, h, _) => AnimatedDefaultTextStyle(
                duration: motion(fast),
                style: ts(14, w: w700, f: F.semi, c: h ? P.ink : P.muted),
                child: CjkText(allLabel ?? context.l10n.actionAll),
              ),
            ),
        ],
      ),
    );
  }
}
