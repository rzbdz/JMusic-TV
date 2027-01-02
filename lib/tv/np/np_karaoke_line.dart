// Apple Music–style karaoke lyric line for the TV Now Playing page.
//
// Renders ONE lyric row (which may wrap into several visual lines) as a
// raster-style horizontal wipe: the whole paragraph is laid out once with a
// [TextPainter], drawn dim ([baseColor]), then the same paragraph is drawn
// bright ([fillColor]) through a clip that, per visual line, extends from the
// line's left edge to the current fill x. The clip splits glyphs at an
// arbitrary x, so a glyph straddling the boundary is half bright and half dim
// — never per-word or per-letter widgets.
//
// Fill order is reading order: visual line 1 left → right, then line 2 left →
// right, … Each visual line owns a share of `progress` equal to its width over
// the sum of all line widths, so `progress` maps to cumulative ink width.
//
// Two usage modes:
//
//  1. Plain double — the parent rebuilds on each tick (e.g. an AnimatedBuilder
//     driven by the playback position at ~10 Hz):
//
//       AnimatedBuilder(
//         animation: _position,
//         builder: (_, __) => NpKaraokeLine(
//           text: row.main,
//           style: mainStyle,          // e.g. _lyricStyle(...) in np_lyrics.dart
//           progress: (posMs - row.startMs) / row.durationMs, // clamped here
//           baseColor: wa(0.42),
//           fillColor: white,
//           maxLines: 4,
//           overflow: TextOverflow.ellipsis,
//         ),
//       )
//
//  2. ValueListenable<double> — the widget is built once; ticking the
//     listenable marks only this layer dirty through `CustomPaint(repaint:)`
//     and repaints the painter with its current value at the next frame:
//
//       NpKaraokeLine.live(
//         text: row.main,
//         style: mainStyle,
//         progress: _progress,       // ValueListenable<double>, 0..1
//         baseColor: wa(0.42),
//         fillColor: white,
//       )
//
// Layout: the widget takes the incoming constraints the way a [Text] does
// (wraps at maxWidth; shrink-wraps to the text when the width is unbounded)
// and reports the wrapped paragraph size plus [shadowSlack] on each side so
// a soft text shadow (e.g. `blurRadius: 4, offset: (0, 1)`) is neither clipped
// nor reflowed.
//
// Limitations:
//  * Left-to-right text is assumed: the fill always sweeps left → right in
//    visual order. RTL/bidi reordering is laid out by the engine but not
//    mirrored, and mixed-direction lines are not supported.
//  * Explicit `\n` starts a new visual line; blank lines own zero width and
//    are skipped by the fill.
//  * Trailing spaces are part of the line box (same as Text), so the fill
//    crosses them before the next line starts; they draw nothing.
//  * With `overflow: TextOverflow.ellipsis` the ellipsis is drawn as part of
//    the layout; the fill's last line ends at the last glyph BEFORE the `…`
//    (TextPainter's line width excludes the ellipsis gutter), so the `…`
//    stays dim.
//  * `TextOverflow.fade` is not implemented (behaves like `clip`).
//  * The fill is a hard clip edge: no soft/glowing sweep front.

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import '../../theme.dart' show cjkSpan;

/// Default single-side padding, in logical pixels, between the widget's box
/// and the painted paragraph. Gives a soft text shadow room to draw without
/// being clipped by the paint bounds (and without changing line wrapping).
const double npKaraokeShadowSlack = 8;

/// One visual line of the laid-out paragraph, in paragraph-local coordinates
/// (origin at the paragraph's top-left, after the shadow slack).
class NpKaraokeLineBox {
  const NpKaraokeLineBox({
    required this.left,
    required this.width,
    required this.top,
    required this.bottom,
  });

  /// Left edge of the line: includes the alignment indent and the painter's
  /// paint offset.
  final double left;

  /// Line width from its leftmost glyph to its rightmost glyph (trailing
  /// spaces on a line that wrapped or hit an ellipsis are excluded; a blank
  /// `\n` line has width 0).
  final double width;

  /// Top and bottom of the line band used as the fill clip's vertical extent
  /// (`baseline - ascent` .. `baseline + descent`).
  final double top;
  final double bottom;

  /// Right edge of the line.
  double get right => left + width;

  @override
  bool operator ==(Object other) =>
      other is NpKaraokeLineBox &&
      other.left == left &&
      other.width == width &&
      other.top == top &&
      other.bottom == bottom;

  @override
  int get hashCode => Object.hash(left, width, top, bottom);

  @override
  String toString() =>
      'NpKaraokeLineBox(left: $left, width: $width, top: $top, bottom: $bottom)';
}

/// Paragraph geometry: per-visual-line boxes plus the total ink width that
/// [progress] 0..1 maps onto.
class NpKaraokeLayout {
  const NpKaraokeLayout({required this.lines, required this.totalWidth});

  /// Non-empty visual lines, in reading order.
  final List<NpKaraokeLineBox> lines;

  /// Sum of [lines]' widths; 0 when there is nothing to fill.
  final double totalWidth;

  /// Empty layout (no text / nothing to fill).
  static const NpKaraokeLayout empty = NpKaraokeLayout(
    lines: <NpKaraokeLineBox>[],
    totalWidth: 0,
  );

  /// The filled horizontal range on visual line [lineIndex] at [progress] in
  /// paragraph-local x.
  ///
  /// Returns `null` when the line receives no fill at all, and `(from, to)`
  /// otherwise: `to == line.right` when the line is fully lit, or a point
  /// strictly inside the line when it is partially lit. [progress] is clamped
  /// to 0..1. Lines with zero width own no share of the progress.
  ({double from, double to})? fillRange(int lineIndex, double progress) {
    if (totalWidth <= 0 || lineIndex < 0 || lineIndex >= lines.length) {
      return null;
    }
    final p = progress.isNaN ? 0.0 : progress.clamp(0.0, 1.0);
    if (p <= 0) return null;
    final line = lines[lineIndex];
    if (line.width <= 0) return null;
    if (p >= 1) return (from: line.left, to: line.right);
    var start = 0.0;
    for (var i = 0; i < lines.length; i++) {
      final w = lines[i].width;
      if (i == lineIndex) {
        final x = p * totalWidth;
        if (x <= start) return null;
        return (from: line.left, to: line.left + (x - start).clamp(0.0, w));
      }
      start += w;
    }
    return null;
  }
}

/// Extracts the [NpKaraokeLayout] of a laid-out painter. Uses
/// [TextPainter.computeLineMetrics], which is in the painter's coordinate
/// space (it already includes the paint offset of center/right alignment).
NpKaraokeLayout npKaraokeLayoutOf(TextPainter tp) {
  final lines = <NpKaraokeLineBox>[];
  var total = 0.0;
  for (final m in tp.computeLineMetrics()) {
    if (m.width <= 0) continue;
    lines.add(
      NpKaraokeLineBox(
        left: m.left,
        width: m.width,
        top: m.baseline - m.ascent,
        bottom: m.baseline + m.descent,
      ),
    );
    total += m.width;
  }
  if (lines.isEmpty) return NpKaraokeLayout.empty;
  return NpKaraokeLayout(
    lines: List<NpKaraokeLineBox>.unmodifiable(lines),
    totalWidth: total,
  );
}

/// Lays out [text] in [style] at [maxWidth] the same way the equivalent
/// [Text] widget would (CJK weights applied through [cjkSpan], wrapping,
/// `maxLines`, `…` for [TextOverflow.ellipsis]). The caller owns and must
/// dispose the returned painter.
TextPainter buildNpKaraokeTextPainter({
  required String text,
  required TextStyle style,
  required double maxWidth,
  required TextAlign textAlign,
  int? maxLines,
  TextOverflow? overflow,
  StrutStyle? strutStyle,
  TextScaler textScaler = TextScaler.noScaling,
}) {
  final tp = TextPainter(
    text: cjkSpan(text, style),
    textDirection: TextDirection.ltr,
    textAlign: textAlign,
    textScaler: textScaler,
    maxLines: maxLines,
    ellipsis: overflow == TextOverflow.ellipsis ? '\u2026' : null,
    strutStyle: strutStyle,
    textWidthBasis: TextWidthBasis.parent,
  );
  tp.layout(maxWidth: math.max(0.0, maxWidth));
  return tp;
}

/// [style] with its paint colors replaced so one layer is dim and the other
/// bright. [foreground]/[background] paints and decoration colors are
/// dropped: a foreground paint would otherwise override `color` and tint the
/// wipe.
TextStyle _layerStyle(TextStyle style, Color color) => style.copyWith(
  color: color,
  foreground: null,
  backgroundColor: null,
  background: null,
  decorationColor: null,
);

bool _sameLayerInputs(NpKaraokePainter a, NpKaraokePainter b) =>
    a.text == b.text &&
    a.style == b.style &&
    a.baseColor == b.baseColor &&
    a.fillColor == b.fillColor &&
    a.textAlign == b.textAlign &&
    a.maxLines == b.maxLines &&
    a.overflow == b.overflow &&
    a.strutStyle == b.strutStyle &&
    a.textScaler == b.textScaler &&
    a.shadowSlack == b.shadowSlack;

/// Paints one karaoke paragraph: the dim base layer in full, then the bright
/// fill layer clipped, per visual line, to the swept part of that line.
///
/// Drive it either with [progress] (a new painter per value), or with
/// [progressListenable], which the painter listens to through `repaint:` so
/// ticking it repaints this layer without rebuilding any widget. The
/// [TextPainter]s are created lazily on the first [paint] and (re)used while
/// the text, style, colors, alignment and layout width stay the same, so a
/// repaint is just two paragraph draws per lit line and no re-layout.
class NpKaraokePainter extends CustomPainter {
  NpKaraokePainter({
    required this.text,
    required this.style,
    required this.baseColor,
    required this.fillColor,
    this.progress = 0.0,
    this.progressListenable,
    this.textAlign = TextAlign.left,
    this.maxLines,
    this.overflow = TextOverflow.clip,
    this.strutStyle,
    this.textScaler = TextScaler.noScaling,
    this.shadowSlack = npKaraokeShadowSlack,
    super.repaint,
  });

  /// The full paragraph text. May contain `\n`; wraps at the layout width.
  final String text;

  /// Complete text style (size, weight, family, height, letter spacing,
  /// shadows). Its color is ignored — [baseColor]/[fillColor] are drawn.
  final TextStyle style;

  /// 0..1 fill progress for the plain (rebuilt-widget) mode; clamped.
  /// Ignored when [progressListenable] is set.
  final double progress;

  /// Live 0..1 fill progress. When set, the painter is notified through
  /// `repaint:`; the owner must keep it alive for as long as the painter and
  /// dispose it after the widget is unmounted.
  final ValueListenable<double>? progressListenable;

  /// Dim color of the unsung text.
  final Color baseColor;

  /// Bright color of the swept part.
  final Color fillColor;

  /// Paragraph alignment. Center/right add per-line indents (each line still
  /// fills from its own left edge).
  final TextAlign textAlign;

  /// Maximum visual lines; null = unlimited.
  final int? maxLines;

  /// Only [TextOverflow.ellipsis] changes layout (a trailing `…`); the other
  /// values do not clip (the paragraph already fits its box).
  final TextOverflow overflow;

  /// Optional strut, as on [Text].
  final StrutStyle? strutStyle;

  /// Text scale from the enclosing `MediaQuery` (matching `Text`).
  final TextScaler textScaler;

  /// Margin on each side between the paint bounds and the paragraph. Must be
  /// the same value the caller subtracted when choosing the layout width.
  final double shadowSlack;

  // Layout cache, keyed by every input that affects layout or glyph color.
  TextPainter? _baseTp;
  TextPainter? _fillTp;
  NpKaraokeLayout? _layout;
  String? _cachedText;
  TextStyle? _cachedStyle;
  Color? _cachedBase;
  Color? _cachedFill;
  double? _cachedWidth;
  TextAlign? _cachedAlign;
  int? _cachedMaxLines;
  TextOverflow? _cachedOverflow;
  StrutStyle? _cachedStrut;
  TextScaler? _cachedScaler;

  /// The 0..1 progress used for the next paint (NaN treated as 0). With a
  /// [progressListenable] its current value wins over [progress].
  double get resolvedProgress {
    final v = progressListenable?.value ?? progress;
    return v.isNaN ? 0.0 : v.clamp(0.0, 1.0);
  }

  void _ensureLayout(double paragraphWidth) {
    if (_baseTp != null &&
        _cachedText == text &&
        _cachedStyle == style &&
        _cachedBase == baseColor &&
        _cachedFill == fillColor &&
        _cachedWidth == paragraphWidth &&
        _cachedAlign == textAlign &&
        _cachedMaxLines == maxLines &&
        _cachedOverflow == overflow &&
        _cachedStrut == strutStyle &&
        _cachedScaler == textScaler) {
      return;
    }
    _disposeLayout();
    final base = buildNpKaraokeTextPainter(
      text: text,
      style: _layerStyle(style, baseColor),
      maxWidth: paragraphWidth,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
      strutStyle: strutStyle,
      textScaler: textScaler,
    );
    final fill = buildNpKaraokeTextPainter(
      text: text,
      style: _layerStyle(style, fillColor),
      maxWidth: paragraphWidth,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
      strutStyle: strutStyle,
      textScaler: textScaler,
    );
    _baseTp = base;
    _fillTp = fill;
    _layout = npKaraokeLayoutOf(base);
    _cachedText = text;
    _cachedStyle = style;
    _cachedBase = baseColor;
    _cachedFill = fillColor;
    _cachedWidth = paragraphWidth;
    _cachedAlign = textAlign;
    _cachedMaxLines = maxLines;
    _cachedOverflow = overflow;
    _cachedStrut = strutStyle;
    _cachedScaler = textScaler;
  }

  void _disposeLayout() {
    _baseTp?.dispose();
    _fillTp?.dispose();
    _baseTp = null;
    _fillTp = null;
    _layout = null;
  }

  /// Paragraph-local layout computed by the last paint; empty before the
  /// first paint or when the text is empty.
  NpKaraokeLayout get layout => _layout ?? NpKaraokeLayout.empty;

  @override
  void paint(Canvas canvas, Size size) {
    final inset = math.max(0.0, shadowSlack);
    final pw = size.width - 2 * inset;
    if (text.isEmpty || pw <= 0 || size.height <= 0) return;
    _ensureLayout(pw);
    final base = _baseTp!;
    final fill = _fillTp!;
    final layout = _layout!;
    final p = resolvedProgress;
    final origin = Offset(inset, inset);

    // Dim base paragraph, in full.
    base.paint(canvas, origin);
    if (p <= 0 || layout.totalWidth <= 0) return;

    if (p >= 1) {
      // Fully lit: one clip around the whole paragraph ink.
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(origin.dx, origin.dy, pw, base.height));
      fill.paint(canvas, origin);
      canvas.restore();
      return;
    }

    // Sweep: one clip per lit visual line, from the line's left edge to its
    // fill x, across the line's vertical band. Fully lit lines get their
    // whole width, the line holding the progress front gets a partial rect
    // (a hard, anti-aliased edge that splits glyphs).
    for (var i = 0; i < layout.lines.length; i++) {
      final r = layout.fillRange(i, p);
      if (r == null) break;
      final line = layout.lines[i];
      canvas.save();
      canvas.clipRect(
        Rect.fromLTRB(
          origin.dx + r.from,
          origin.dy + line.top,
          origin.dx + r.to,
          origin.dy + line.bottom,
        ),
      );
      fill.paint(canvas, origin);
      canvas.restore();
      if (r.to < line.right) break; // progress front is inside this line
    }
  }

  @override
  bool shouldRepaint(covariant NpKaraokePainter oldDelegate) =>
      !_sameLayerInputs(oldDelegate, this) ||
      oldDelegate.progress != progress ||
      oldDelegate.resolvedProgress != resolvedProgress;
}

/// A single karaoke lyric line (one paragraph, possibly wrapped into several
/// visual lines) whose bright fill sweeps left → right in reading order as
/// progress goes 0 → 1.
///
/// Sizes itself like a [Text] with the same `text`/`style`/`maxLines`/
/// `overflow` (wrapping at the incoming width, shrink-wrapping when the width
/// is unbounded), plus [shadowSlack] on each side of the painted paragraph.
///
/// ```dart
/// // Rebuilt by the parent on each tick:
/// NpKaraokeLine(
///   text: line,
///   style: style,
///   progress: p,               // 0..1, clamped; 0 = all dim, 1 = all bright
///   baseColor: wa(0.42),
///   fillColor: white,
/// );
///
/// // Repaint-only (no widget rebuild) — tick `progress` instead:
/// NpKaraokeLine.live(
///   text: line,
///   style: style,
///   progress: progressNotifier, // ValueListenable<double>
///   baseColor: wa(0.42),
///   fillColor: white,
/// );
/// ```
class NpKaraokeLine extends StatelessWidget {
  const NpKaraokeLine({
    super.key,
    required this.text,
    required this.style,
    required this.progress,
    required this.baseColor,
    required this.fillColor,
    this.textAlign = TextAlign.left,
    this.maxLines,
    this.overflow = TextOverflow.clip,
    this.strutStyle,
    this.shadowSlack = npKaraokeShadowSlack,
  }) : progressListenable = null;

  /// Live variant: [progressListenable] drives the painter through
  /// `CustomPaint(repaint:)`, so ticking it repaints only this layer — the
  /// widget is built once. The owner keeps the listenable alive for the
  /// widget's lifetime.
  ///
  /// [progress] is fixed at 0 and unused.
  const NpKaraokeLine.live({
    super.key,
    required this.text,
    required this.style,
    required ValueListenable<double> progress,
    required this.baseColor,
    required this.fillColor,
    this.textAlign = TextAlign.left,
    this.maxLines,
    this.overflow = TextOverflow.clip,
    this.strutStyle,
    this.shadowSlack = npKaraokeShadowSlack,
  }) : progress = 0.0,
       progressListenable = progress;

  /// The paragraph text (may contain `\n`).
  final String text;

  /// Complete text style (e.g. `_lyricStyle(...)` from np_lyrics.dart). Its
  /// color is ignored; [baseColor] and [fillColor] are drawn instead.
  final TextStyle style;

  /// 0..1 fill progress; clamped. Unused (0) in [NpKaraokeLine.live].
  final double progress;

  /// Live 0..1 fill progress for [NpKaraokeLine.live]; null in the plain
  /// constructor.
  final ValueListenable<double>? progressListenable;

  /// Dim color of the unsung text.
  final Color baseColor;

  /// Bright color of the swept part.
  final Color fillColor;

  /// Paragraph alignment; see [NpKaraokePainter.textAlign].
  final TextAlign textAlign;

  /// Maximum visual lines, as on [Text].
  final int? maxLines;

  /// Overflow handling, as on [Text]; only `ellipsis` affects layout.
  final TextOverflow overflow;

  /// Optional strut, as on [Text].
  final StrutStyle? strutStyle;

  /// Single-side shadow padding; see [npKaraokeShadowSlack].
  final double shadowSlack;

  @override
  Widget build(BuildContext context) {
    final scaler =
        MediaQuery.maybeTextScalerOf(context) ?? TextScaler.noScaling;
    final slack = math.max(0.0, shadowSlack) * 2;
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.hasBoundedWidth
            ? math.max(0.0, constraints.maxWidth - slack)
            : double.infinity;
        // Measure once to size the box like Text does: the paragraph wraps at
        // the available width, then the box shrink-wraps to it (+ slack).
        final measure = buildNpKaraokeTextPainter(
          text: text,
          style: _layerStyle(style, baseColor),
          maxWidth: maxW,
          textAlign: textAlign,
          maxLines: maxLines,
          overflow: overflow,
          strutStyle: strutStyle,
          textScaler: scaler,
        );
        final raw = Size(measure.width + slack, measure.height + slack);
        measure.dispose();
        final w = constraints.hasBoundedWidth
            ? constraints.constrainWidth(raw.width)
            : raw.width;
        final h = constraints.hasBoundedHeight
            ? constraints.constrainHeight(raw.height)
            : raw.height;
        return CustomPaint(
          key: const ValueKey('np-karaoke-paint'),
          size: Size(w, h),
          painter: NpKaraokePainter(
            text: text,
            style: style,
            baseColor: baseColor,
            fillColor: fillColor,
            progress: progress,
            progressListenable: progressListenable,
            textAlign: textAlign,
            maxLines: maxLines,
            overflow: overflow,
            strutStyle: strutStyle,
            textScaler: scaler,
            shadowSlack: shadowSlack,
            repaint: progressListenable,
          ),
        );
      },
    );
  }
}
