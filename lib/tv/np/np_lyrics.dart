// Adapted from AM for TV (MIT) — see THIRD_PARTY_NOTICES.md.
//
// Apple Music / am_atv–style lyric viewport for the TV Now Playing page.
//
// Layout & motion (adapted from am_atv's LyricViewport / PlayerScreen lyrics
// and scaled from its 540-high reference to our 1280×720 logical screen):
// - at rest the active (singing) line's block starts half a line-height
//   below [NpLyricsView.topInset] (the integrator passes the cover top):
//   anchor top = topInset + activeMainSize * mainLineHeight * restDropFactor
//   (≈ 148.9 px at 720 with topInset 117.65). The lyric column runs the full
//   screen height in one contiguous FIFO reel: the previous lines are drawn
//   above the current line and scroll continuously off the top edge (they stay
//   rendered, fading through the subtle top fade of the ShaderMask), the
//   following lines continue past the bottom edge — lyrics bleed through both
//   edges like am_atv's reference, with no line ever disappearing abruptly;
// - in pick mode (UP/DOWN) the picked row is centred vertically in the view
//   (its middle at 50 % of the view height), context lines above/below shown;
// - rows are measured (wrapped, no ellipsis up to 4 lines) and placed in a
//   full-height hard-clipped Stack; a window of ±8 rows around the anchor is
//   built (with 260 px overscan; at rowGap ≈ 49 and one/two-line rows
//   ≈ 100–160 px that covers the whole 720 px viewport plus all rows that
//   enter it during a FLIP scroll);
// - when the anchor changes the rows FLIP from their old screen positions to
//   the new ones over 750 ms with cubic(0.4, 0.1, 0, 1); rows below the new
//   anchor start with the am_atv quadratic stagger (0, 65, 114, 146, 163 ms),
//   rows above start immediately; jumps of more than two lines snap, and a
//   pick / pick-clear transition slides between the top-aligned and centred
//   offsets with a plain 240 ms tween and no stagger;
// - the active line scales 0.98 → 1.0 when it becomes active;
// - non-current rows are dimmed and blurred stepwise with their distance from
//   the anchor (nearest neighbours keep our original blur sigma, further rows
//   get ×1.7, ×2.4, ×3, capped at 3 px) — static, no blur animation;
// - top 3 % fade + bottom fade (24 % with controls shown, 10 % hidden, 420 ms)
//   via a ShaderMask with BlendMode.dstIn (same as am_atv's DST_IN mask);
// - a picked row (our UP/DOWN pick mode) is the anchor, crisp and bright, with
//   am_atv's rounded focus backdrop (white α .17, radius 16, ±8 px vertical)
//   and our thin accent marker bar.
//
// All controllers use AnimationBehavior.preserve: the TV reports animations
// disabled, which would otherwise shorten every run to ~5 %. Nothing ticks at
// rest.

import 'dart:async' show Timer;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/widgets.dart';
import 'package:yesplaymusic/state.dart' show AppScope, AppState;
import 'package:yesplaymusic/theme.dart';

import 'np_karaoke_line.dart';

// Style for one paint layer of the karaoke fill: the paint colors are
// replaced so one layer is dim and the other bright; foreground/background
// paints and the decoration color are dropped.
TextStyle _kLayerStyle(TextStyle style, Color color) => style.copyWith(
  color: color,
  foreground: null,
  backgroundColor: null,
  background: null,
  decorationColor: null,
);

/// One display row of lyrics (integrator precomputes main / translation text).
/// One timed word of a lyric line (start/end in milliseconds + text), used
/// for the karaoke fill when the source provides per-word timing (YRC /
/// enhanced LRC / TTML). A plain value type (no Flutter/model imports here).
class NpLyricWord {
  const NpLyricWord(this.startMs, this.endMs, this.text);

  final int startMs;
  final int endMs;
  final String text;

  @override
  bool operator ==(Object other) =>
      other is NpLyricWord &&
      other.startMs == startMs &&
      other.endMs == endMs &&
      other.text == text;

  @override
  int get hashCode => Object.hash(startMs, endMs, text);

  @override
  String toString() => 'NpLyricWord($startMs..$endMs, $text)';
}

class NpLyricRow {
  const NpLyricRow({
    required this.main,
    this.sub,
    required this.startMs,
    this.endMs,
    this.clearAt,
    this.words = const [],
    this.original,
  });

  /// Original text (or translation when the mode says so).
  final String main;

  /// Secondary line (translation), or null.
  final String? sub;

  /// Start time of the line in milliseconds.
  final int startMs;

  /// End time (exclusive, ms) of the sung cue when known (a following blank
  /// cue or the track end); null = next line's [startMs]. Used only for the
  /// active line's karaoke fill.
  final int? endMs;

  /// Timestamp of the blank LRC cue that ends this line, when the source has
  /// one. While the playback is past it the line is no longer "singing"
  /// (interlude, app.lyricIndex = −1) but the karaoke fill still runs to
  /// [endMs] under the last sung row.
  final int? clearAt;

  /// Per-word timing of the main text (the original lyric), when the source
  /// provides it; empty = line-timed only (the fill then sweeps linearly over
  /// the cue). Only used when the original text is the main text shown.
  final List<NpLyricWord> words;

  /// The original lyric text when [main] shows something else (the
  /// translation): [words]' texts match this text. Null = [main] is the
  /// original text. Word timing is ignored when [main] is not the text the
  /// words belong to.
  final String? original;
}

/// Row opacity for a non-active row at [distance] from the anchor (1 = nearest).
@visibleForTesting
double npLyricRowAlpha(int distance) {
  if (distance <= 1) return 0.40;
  if (distance == 2) return 0.34;
  if (distance == 3) return 0.30;
  if (distance == 4) return 0.27;
  if (distance == 5) return 0.25;
  return 0.24;
}

/// Stepwise blur sigma for a row [distance] lines from the anchor.
///
/// Distance 0 (active / singing / picked) is crisp. Distance 1 keeps the base
/// level (`neighbourMainSize * factor`, our existing `tvLyricBlurFactor`),
/// then ×1.7, ×2.4 and ×3 for 2, 3 and 4+ lines away, capped at 3 px.
@visibleForTesting
double npLyricBlurSigma(
  int distance,
  double neighbourMainSize, {
  double factor = 0.03,
}) {
  if (distance <= 0) return 0;
  final mult = switch (distance) {
    1 => 1.0,
    2 => 1.7,
    3 => 2.4,
    _ => 3.0,
  };
  final base = neighbourMainSize * factor;
  return (base * mult).clamp(0.0, 3.0).toDouble();
}

/// Gradient stops of the viewport fade mask: top 3 % transparent → opaque,
/// bottom [bottomFade] opaque → transparent.
@visibleForTesting
List<double> npLyricsFadeStops(double bottomFade) => [
  0.0,
  NpLyricsView.topFadeFactor,
  1.0 - bottomFade,
  1.0,
];

/// The DST_IN fade mask over the lyric rows.
@visibleForTesting
class NpLyricsFadeMask extends StatelessWidget {
  const NpLyricsFadeMask({
    super.key,
    required this.bottomFade,
    required this.child,
  });

  final double bottomFade;
  final Widget child;

  List<double> get stops => npLyricsFadeStops(bottomFade);

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: const [
          Color(0x00FFFFFF),
          Color(0xFFFFFFFF),
          Color(0xFFFFFFFF),
          Color(0x00FFFFFF),
        ],
        stops: stops,
      ).createShader(rect),
      child: child,
    );
  }
}

/// Apple Music / am_atv–style lyric viewport for the TV Now Playing page.
class NpLyricsView extends StatefulWidget {
  const NpLyricsView({
    super.key,
    required this.rows,
    required this.singing,
    this.anchor,
    required this.picked,
    this.controlsShown = false,
    this.blurSigmaFactor = 0.03,
    this.topInset = 0,
    this.positionSeconds,
    this.karaoke = true,
  });

  /// Display rows (main + optional translation).
  final List<NpLyricRow> rows;

  /// Index of the currently sung line (`app.lyricIndex`), -1 before the first
  /// and during an interlude (after a blank cue cleared the last line).
  final int singing;

  /// Index of the last line reached (`app.lyricAnchorIndex`), even during an
  /// interlude; -1 before the first line. When null, the anchor is [singing]
  /// (or the first line before the start / during a pick-less interlude from
  /// the top).
  final int? anchor;

  /// Index chosen with UP/DOWN (our pick mode), or null.
  final int? picked;

  /// Bottom fade: 24 % when the controls are shown, 14 % when hidden.
  final bool controlsShown;

  /// Blur factor of non-current lines (nearest neighbours); ours is 0.03.
  final double blurSigmaFactor;

  /// Rest-mode top inset: the integrator passes the cover top y relative to
  /// the view top. The view spans the full height (`Positioned(top: 0,
  /// bottom: 0)`); at rest the active (singing) line's block starts half a
  /// line-height below this offset ([restDropFactor]), and past lines scroll
  /// above it through the top edge.
  final double topInset;

  /// Playback position (seconds) driving the active line's karaoke fill.
  /// Null = follow the [AppState] in scope (when there is one) or let the
  /// view run its own timer through each cue (standalone / tests).
  final double? positionSeconds;

  /// Karaoke fill on the active line: the sung part is bright, the rest dim.
  final bool karaoke;

  // ---- layout numbers (at h = 720) ----
  /// Pick mode: the picked row's vertical centre sits at 50 % of the view
  /// height (its top at `h * 0.5 - rowHeight / 2`).
  static const double pickCenterFactor = 0.5;

  /// Rest mode: the anchor line's block starts this many active main
  /// line-heights below [topInset] (anchor top = topInset +
  /// activeMainSize * mainLineHeight * restDropFactor ≈ 211.4 px at 720).
  /// r11: 0.5 → 1.5 — the current line sits one more line-height down so
  /// the previous line is cut by the top edge (half a line + one line of
  /// history with single-line rows) and the lines below bleed past the
  /// bottom edge: the borderless waterfall reads on both edges.
  static const double restDropFactor = 1.5;

  /// Top fade gradient length as a fraction of the view height (3 % ≈ 21.6 px
  /// at 720): the top text almost fully passes through the top edge.
  static const double topFadeFactor = 0.03;

  /// Bottom fade with the controls shown / hidden.
  static const double bottomFadeShown = 0.24;
  static const double bottomFadeHidden = 0.10;

  /// Dim color of the karaoke line's unsung part: the active row's alpha at
  /// the karaoke base level: the current line's unsung part stays a clearly
  /// lighter grey (activeAlpha × kNpKaraokeBase ≈ 0.61) than the neighbouring
  /// rows (0.40 and below) — the current line sits under the spotlight, only
  /// the sung part is brighter still (activeAlpha).
  static const double kNpKaraokeBase = 0.64;

  /// Active main text size: `(h * 0.070).clamp(38, 60)` → 50.4 px at 720.
  static double activeMainSizeFor(double h) =>
      (h * 0.070).clamp(38.0, 60.0).toDouble();

  static const double neighbourScale = 0.85; // 42.8 px at 720
  static const double activeSubScale = 0.70; // 35.3 px at 720
  static const double neighbourSubScale = 0.70; // 30.0 px at 720
  static const double mainLineHeight = 1.24;
  static const double subLineHeight = 1.32;
  static const double mainSubGap = 5.0; // main → translation
  static const double rowGapFactor = 0.068; // × h, clamped 32–64 → 48.96 at 720
  static const double rowGapMin = 32.0;
  static const double rowGapMax = 64.0;
  static const double activeAlpha = 0.96;
  static const double activeSubAlpha = 0.70;
  static const double neighbourSubAlpha = 0.40;

  /// Text of the prelude row shown before the first lyric line (three
  /// spaced dots; the row fills left → right with the prelude progress).
  static const String preludeText = '· · ·';

  static const int scrollMs = 380;
  static const int pickMs = 240;
  static const Duration emphasisDuration = Duration(milliseconds: 360);
  static const Duration fadeDuration = Duration(milliseconds: 420);

  /// Stagger delay (ms) for a row [m] lines below the new anchor.
  static int staggerDelayMs(int m) {
    if (m <= 1) return 0;
    const table = [0, 32, 56, 74, 88];
    return table[(m.clamp(1, 5)) - 1];
  }

  @override
  State<NpLyricsView> createState() => _NpLyricsViewState();
}

const _softTextShadow = [
  Shadow(color: Color(0x40000000), blurRadius: 4, offset: Offset(0, 1)),
];

const _kScrollCurve = Cubic(0.4, 0.1, 0, 1);

// Horizontal metrics: unpicked rows pad 14 px both sides; the picked row adds
// the 5 px accent marker + 12 px gap at the left (text starts at 19 px).
const double _padL = 14;
const double _padR = 14;
const double _markerL = 2;
const double _markerW = 5;
const double _markerGap = 12;
const double _backdropV = 8;
const double _backdropRadius = 16;
const double _backdropAlpha = 0.17;

// Build window around the anchor and off-screen overscan.
const int _kWindow = 8;
// Vertical overscan around the viewport for building rows. r11: the current
// line sits 1.5 line-heights down (restDropFactor), so the room above the
// viewport for history rows that enter during a FLIP grew by ~1 row height
// + half a line (≈ 130 px): 260 → 400.
const double _kOverscan = 400;

typedef _Metrics = ({
  double active,
  double neighbour,
  double activeSub,
  double neighbourSub,
  double rowGap,
});

TextStyle _lyricStyle(
  double size, {
  required FontWeight w,
  required Color c,
  required double h,
  required double ls,
}) {
  return ts(
    size,
    w: w,
    c: c,
    f: F.wide,
    h: h,
    ls: ls,
  ).copyWith(shadows: _softTextShadow);
}

double _measureHeight(String text, TextStyle style, double maxW) {
  final tp = TextPainter(
    text: cjkSpan(text, style),
    textDirection: TextDirection.ltr,
    maxLines: 4,
    ellipsis: '…',
  );
  tp.layout(maxWidth: maxW);
  final h = tp.height;
  tp.dispose();
  return h;
}

bool _wordsEqual(List<NpLyricWord> a, List<NpLyricWord> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _rowsEqual(List<NpLyricRow> a, List<NpLyricRow> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].startMs != b[i].startMs ||
        a[i].endMs != b[i].endMs ||
        a[i].clearAt != b[i].clearAt ||
        a[i].main != b[i].main ||
        a[i].sub != b[i].sub ||
        a[i].original != b[i].original ||
        !_wordsEqual(a[i].words, b[i].words)) {
      return false;
    }
  }
  return true;
}

/// The emphasis pulse on the active lyric row: applies the shared
/// Transform from [_emphScale] and marks only this row's layer for repaint
/// on each tick (no widget rebuilds anywhere).
class _NpEmphasis extends SingleChildRenderObjectWidget {
  const _NpEmphasis({required this.scale, super.child});

  final ValueNotifier<Transform> scale;

  @override
  _RenderNpEmphasis createRenderObject(BuildContext context) =>
      _RenderNpEmphasis(scale);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderNpEmphasis renderObject,
  ) {
    renderObject.scale = scale;
  }
}

class _RenderNpEmphasis extends RenderProxyBox {
  _RenderNpEmphasis(this._scale) {
    _scale.addListener(_onTick);
  }

  ValueNotifier<Transform> _scale;

  set scale(ValueNotifier<Transform> v) {
    if (identical(v, _scale)) return;
    _scale.removeListener(_onTick);
    _scale = v..addListener(_onTick);
    markNeedsPaint();
  }

  @override
  void dispose() {
    _scale.removeListener(_onTick);
    super.dispose();
  }

  void _onTick() => markNeedsPaint();

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    context.pushTransform(
      needsCompositing,
      offset,
      _scale.value.transform,
      (context, offset) => context.paintChild(child!, offset),
    );
  }

  @override
  bool get isRepaintBoundary => false;

  @override
  bool hitTestSelf(Offset position) => false;
}

/// Effective text scaler for the text the karaoke render box lays out at
/// [paragraphWidth]: the app's MediaQuery scaler, clamped to 1.0 when it
/// would push the measured paragraph past the row width (the paragraph is
/// measured at the row width without scaling, so scaling past it would wrap
/// differently and break the sweep).
TextScaler _kTextScalerOf(BuildContext context, double paragraphWidth) {
  final s = MediaQuery.maybeTextScalerOf(context) ?? TextScaler.noScaling;
  if (s == TextScaler.noScaling) return s;
  final probe = TextPainter(
    text: TextSpan(text: 'M', style: const TextStyle(fontSize: 20)),
    textDirection: TextDirection.ltr,
    textScaler: s,
  )..layout();
  final f = probe.width / 20.0;
  probe.dispose();
  if (f > 1.02) return TextScaler.noScaling;
  return s;
}

/// The active row's main paragraph painted as a karaoke fill: the paragraph
/// is laid out at [paragraphWidth] (what NpLyricsView measured the row at)
/// and the box is the paragraph's size + shadow slack on each side.
/// Public so tests (and callers) can inspect the active row's karaoke paint:
/// geometry style in [style], dim [baseColor], bright [fillColor].
class NpLyricsKaraokeText extends LeafRenderObjectWidget {
  const NpLyricsKaraokeText({
    super.key,
    required this.text,
    required this.style,
    required this.baseColor,
    required this.fillColor,
    required this.progress,
    required this.textScaler,
    required this.paragraphWidth,
    this.words = const [],
    this.cueStartMs = 0,
    this.cueEndMs = 0,
  });

  final String text;
  final TextStyle style;
  final Color baseColor;
  final Color fillColor;
  final ValueNotifier<double> progress;
  final TextScaler textScaler;
  final double paragraphWidth;

  /// Per-word timing of [text] (original lyric), when known. With it the
  /// fill follows the words (see [_wordTargets]): each word fills over its
  /// own start..end, the gaps between words hold. Empty = linear sweep over
  /// the cue. Ignored when the word texts do not match [text] (e.g. the
  /// translation is shown instead).
  final List<NpLyricWord> words;

  /// The cue [progress] spans (ms): [progress] 0 → [cueStartMs], 1 →
  /// [cueEndMs]. Used with [words] to place each word on the cue's timeline.
  final int cueStartMs;
  final int cueEndMs;

  /// Test / debug hook: the fill front's x fraction (0..1) for the absolute
  /// playback time [ms] when the words match the text (linear otherwise).
  @visibleForTesting
  double debugSweepAt(int ms) {
    final tp = buildNpKaraokeTextPainter(
      text: text,
      style: style,
      maxWidth: paragraphWidth,
      textAlign: TextAlign.left,
      maxLines: 4,
      overflow: TextOverflow.ellipsis,
      textScaler: textScaler,
    );
    final t = _wordTargets(tp, words);
    tp.dispose();
    if (t.isEmpty || cueEndMs <= cueStartMs) {
      final span = (cueEndMs - cueStartMs).toDouble();
      return ((ms - cueStartMs) / span).clamp(0.0, 1.0).toDouble();
    }
    return _wordSweepFor(t, words, cueStartMs, cueEndMs, ms.toDouble());
  }

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderNpLyricsKaraokeText(
        text: text,
        style: style,
        baseColor: baseColor,
        fillColor: fillColor,
        progress: progress,
        textScaler: textScaler,
        paragraphWidth: paragraphWidth,
        words: words,
        cueStartMs: cueStartMs,
        cueEndMs: cueEndMs,
      );

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderNpLyricsKaraokeText)
      ..progress = progress
      ..configure(
        text: text,
        style: style,
        baseColor: baseColor,
        fillColor: fillColor,
        textScaler: textScaler,
        paragraphWidth: paragraphWidth,
        words: words,
        cueStartMs: cueStartMs,
        cueEndMs: cueEndMs,
      );
  }
}

/// One sweep target per timed word: where the sweep front stands when that
/// word ends, as a fraction (0..1) of the paragraph's cumulative ink width
/// (the same 0..1 space as the plain linear sweep, so the paint clips work
/// unchanged). The coordinate is cumulative across visual lines (visual line
/// 1 left → right, then line 2 …), matching [NpKaraokeLayout].
///
/// The words' texts are matched against the paragraph text: [NpLyricRow.words]
/// is the original lyric, whose main text may be trimmed. If the word texts do
/// not match the paragraph (e.g. the translation is shown instead, or the
/// wording differs), an empty list is returned and the fill falls back to the
/// linear sweep over the cue.
List<double> _wordTargets(TextPainter tp, List<NpLyricWord> words) {
  if (words.isEmpty) return const [];
  final k = npKaraokeLayoutOf(tp);
  if (k.totalWidth <= 0 || k.lines.isEmpty) return const [];
  final plain = tp.text?.toPlainText() ?? '';
  if (plain.isEmpty) return const [];
  final joined = words.map((w) => w.text).join();
  final int start;
  if (joined == plain) {
    start = 0;
  } else {
    final p = plain.trim();
    if (joined.trim() != p) return const [];
    start = plain.indexOf(p);
    if (start < 0) return const [];
  }
  final out = <double>[];
  var off = 0;
  for (final w in words) {
    off += w.text.length;
    if (off <= start) continue;
    final boxes = tp.getBoxesForSelection(
      TextSelection(baseOffset: start, extentOffset: start + off),
    );
    if (boxes.isEmpty) continue;
    final last = boxes.last;
    final cy = (last.top + last.bottom) / 2;
    var acc = 0.0;
    var x = k.totalWidth;
    for (final l in k.lines) {
      if (cy >= l.top - 0.5 && cy <= l.bottom + 0.5) {
        final inLine = (last.right - l.left).clamp(0.0, l.width);
        x = acc + inLine;
        break;
      }
      acc += l.width;
    }
    out.add((x / k.totalWidth).clamp(0.0, 1.0).toDouble());
  }
  return out;
}

/// Word-timed sweep front (0..1 of the paragraph's ink width) at absolute
/// time [ms]: each word fills over its own start..end to its target [t][i];
/// the gaps between words hold; before the first word the front stays at 0,
/// after the last it rests at the last target.
double _wordSweepFor(
  List<double> t,
  List<NpLyricWord> words,
  int cueStartMs,
  int cueEndMs,
  double ms,
) {
  if (t.isEmpty) return 0;
  var prevX = 0.0;
  for (var i = 0; i < words.length && i < t.length; i++) {
    final w = words[i];
    if (ms >= w.endMs) {
      prevX = t[i];
      continue;
    }
    if (ms <= w.startMs) return prevX.clamp(0.0, 1.0).toDouble();
    final dt = w.endMs - w.startMs;
    final f = dt <= 0 ? 1.0 : (ms - w.startMs) / dt;
    return (prevX + (t[i] - prevX) * f).clamp(0.0, 1.0).toDouble();
  }
  return prevX.clamp(0.0, 1.0).toDouble();
}

class _RenderNpLyricsKaraokeText extends RenderBox {
  _RenderNpLyricsKaraokeText({
    required String text,
    required TextStyle style,
    required Color baseColor,
    required Color fillColor,
    required ValueNotifier<double> progress,
    required TextScaler textScaler,
    required double paragraphWidth,
    required List<NpLyricWord> words,
    required int cueStartMs,
    required int cueEndMs,
  }) {
    _progress = progress..addListener(_markNeedsPaint);
    _configureCore(
      text: text,
      style: style,
      baseColor: baseColor,
      fillColor: fillColor,
      textScaler: textScaler,
      paragraphWidth: paragraphWidth,
      words: words,
      cueStartMs: cueStartMs,
      cueEndMs: cueEndMs,
    );
  }

  // The box is exactly the paragraph size; the soft shadow is allowed to
  // paint outside it (nothing clips the row).
  static const double _slack = 0;

  late ValueNotifier<double> _progress;
  late String _text;
  late TextStyle _style;
  late Color _baseColor;
  late Color _fillColor;
  late TextScaler _textScaler;
  late double _paragraphWidth;
  late List<NpLyricWord> _words;
  late int _cueStartMs;
  late int _cueEndMs;
  // Sweep targets in word order (see [_wordTargets]), measured once per
  // paragraph layout; empty = linear sweep.
  List<double> _targets = const [];
  TextPainter? _measure;
  TextPainter? _fill;
  NpKaraokeLayout? _kLayout;
  Size _size = Size.zero;

  set progress(ValueNotifier<double> v) {
    if (identical(v, _progress)) return;
    _progress.removeListener(_markNeedsPaint);
    _progress = v..addListener(_markNeedsPaint);
  }

  void _markNeedsPaint() => markNeedsPaint();

  void _configureCore({
    required String text,
    required TextStyle style,
    required Color baseColor,
    required Color fillColor,
    required TextScaler textScaler,
    required double paragraphWidth,
    required List<NpLyricWord> words,
    required int cueStartMs,
    required int cueEndMs,
  }) {
    _text = text;
    _style = style;
    _baseColor = baseColor;
    _fillColor = fillColor;
    _textScaler = textScaler;
    _paragraphWidth = paragraphWidth;
    _words = words;
    _cueStartMs = cueStartMs;
    _cueEndMs = cueEndMs;
    _measure?.dispose();
    _fill?.dispose();
    _fill = null;
    _kLayout = null;
    _measure = buildNpKaraokeTextPainter(
      text: text,
      style: _kLayerStyle(style, baseColor),
      maxWidth: paragraphWidth,
      textAlign: TextAlign.left,
      maxLines: 4,
      overflow: TextOverflow.ellipsis,
      textScaler: textScaler,
    );
    _fill = buildNpKaraokeTextPainter(
      text: text,
      style: _kLayerStyle(style, fillColor),
      maxWidth: paragraphWidth,
      textAlign: TextAlign.left,
      maxLines: 4,
      overflow: TextOverflow.ellipsis,
      textScaler: textScaler,
    );
    _size = Size(_measure!.width + 2 * _slack, _measure!.height + 2 * _slack);
    _targets = _wordTargets(_measure!, words);
  }

  void configure({
    required String text,
    required TextStyle style,
    required Color baseColor,
    required Color fillColor,
    required TextScaler textScaler,
    required double paragraphWidth,
    required List<NpLyricWord> words,
    required int cueStartMs,
    required int cueEndMs,
  }) {
    if (text == _text &&
        style == _style &&
        baseColor == _baseColor &&
        fillColor == _fillColor &&
        textScaler == _textScaler &&
        paragraphWidth == _paragraphWidth &&
        cueStartMs == _cueStartMs &&
        cueEndMs == _cueEndMs &&
        _wordsEqual(words, _words)) {
      return;
    }
    _configureCore(
      text: text,
      style: style,
      baseColor: baseColor,
      fillColor: fillColor,
      textScaler: textScaler,
      paragraphWidth: paragraphWidth,
      words: words,
      cueStartMs: cueStartMs,
      cueEndMs: cueEndMs,
    );
    markNeedsLayout();
  }

  @override
  void dispose() {
    _progress.removeListener(_markNeedsPaint);
    _measure?.dispose();
    _measure = null;
    _fill?.dispose();
    _fill = null;
    super.dispose();
  }

  @override
  void performLayout() {
    size = constraints.constrain(_size);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final m = _measure;
    if (m == null) return;
    // One layout of the paragraph; the paragraph sits at (_slack, _slack) in
    // the box (or centred when the box is constrained smaller), leaving room
    // for the soft text shadow.
    final c = size;
    final dx = (c.width - m.width) / 2;
    final dy = (c.height - m.height) / 2;
    final origin = offset + Offset(dx, dy);
    final fill = _kLayerStyle(_style, _fillColor);
    final k = _kLayout ??= npKaraokeLayoutOf(m);
    m.paint(context.canvas, origin);
    final raw = _progress.value;
    final timeP = raw.isNaN ? 0.0 : raw.clamp(0.0, 1.0);
    final p = _targets.isEmpty ? timeP : _wordSweep(timeP);
    if (p <= 0 || k.totalWidth <= 0) return;
    final canvas = context.canvas;
    if (p >= 1) {
      canvas.save();
      canvas.clipRect(origin & m.size);
      _paintFill(canvas, origin, m, fill, k, 1.0, full: true);
      canvas.restore();
      return;
    }
    // Sweep: one clip per lit visual line, from the line's left edge to its
    // fill x. Fully lit lines get their whole width; the line holding the
    // front gets a partial rect (a hard, anti-aliased edge splitting glyphs).
    _paintFill(canvas, origin, m, fill, k, p);
  }

  /// Word-timed sweep: maps the cue's time progress [timeP] (0..1 over
  /// [cueStartMs]..[cueEndMs]) to the fill front's x fraction (0..1) using
  /// the per-word targets: each word fills over its own start..end, the gaps
  /// between words hold, before the first word and after the last the front
  /// holds at the ends.
  double _wordSweep(double timeP) {
    final t = _targets;
    if (t.isEmpty) return timeP;
    final span = _cueEndMs - _cueStartMs;
    if (span <= 0) return timeP;
    return _wordSweepFor(
      t,
      _words,
      _cueStartMs,
      _cueEndMs,
      _cueStartMs + timeP * span,
    );
  }

  // Paints the fill layer of the paragraph through the sweep clips.
  void _paintFill(
    Canvas canvas,
    Offset origin,
    TextPainter m,
    TextStyle fill,
    NpKaraokeLayout k,
    double p, {
    bool full = false,
  }) {
    final tp = _fill ??= buildNpKaraokeTextPainter(
      text: _text,
      style: fill,
      maxWidth: _paragraphWidth,
      textAlign: TextAlign.left,
      maxLines: 4,
      overflow: TextOverflow.ellipsis,
      textScaler: _textScaler,
    );
    if (full) {
      tp.paint(canvas, origin);
      return;
    }
    for (var i = 0; i < k.lines.length; i++) {
      final r = k.fillRange(i, p);
      if (r == null) break;
      final line = k.lines[i];
      canvas.save();
      canvas.clipRect(
        Rect.fromLTRB(
          origin.dx + r.from,
          origin.dy + line.top,
          origin.dx + r.to,
          origin.dy + line.bottom,
        ),
      );
      tp.paint(canvas, origin);
      canvas.restore();
      if (r.to < line.right) break;
    }
  }

  @override
  bool hitTestSelf(Offset position) => false;
}

class _RowGeo {
  const _RowGeo({
    required this.top,
    required this.height,
    required this.big,
    required this.picked,
    required this.mainSize,
    required this.subSize,
    required this.alpha,
    required this.subAlpha,
    required this.blurSigma,
    required this.textW,
    required this.karaoke,
    required this.karaokeStartMs,
    this.prelude = false,
  });

  final double top;
  final double height;
  final bool big;
  final bool picked;
  final double mainSize;
  final double subSize;
  final double alpha;
  final double subAlpha;
  final double blurSigma;

  /// Text box width the row's main paragraph is laid out at.
  final double textW;

  /// True when the row's main paragraph is drawn as the karaoke fill (the
  /// singing line at rest, not being picked, no blur).
  final bool karaoke;

  /// Start (ms) of the karaoke cue this row fills for. Usually the row's own
  /// startMs; when no line is "singing" (a blank LRC cue ended the last line
  /// and playback is in the interlude before the next line) the previous
  /// line keeps the fill and [karaokeStartMs] is that line's start.
  final int? karaokeStartMs;

  /// True for the prelude row: the "· · ·" karaoke row shown in place of the
  /// first lyric line before the first line starts (it fills with the
  /// prelude progress).
  final bool prelude;
}

class _Geom {
  const _Geom({
    required this.rows,
    required this.metrics,
    required this.anchor,
    required this.size,
    this.prelude = false,
  });

  final List<_RowGeo> rows;
  final _Metrics metrics;
  final int anchor;
  final Size size;

  /// True when row 0 is the prelude "· · ·" row: every lyric row index is
  /// shifted by one (row i of [rows] is lyric line i − 1).
  final bool prelude;
}

class _NpLyricsViewState extends State<NpLyricsView>
    with TickerProviderStateMixin {
  late final AnimationController _scrollCtrl;
  late final AnimationController _emphCtrl;
  late final AnimationController _fadeCtrl;
  late final ValueNotifier<double> _fade;

  // Pre-built Transform for the current emphasis scale; only the active row
  // listens to it (see _buildRow), so an emphasis tick touches one widget.
  late final ValueNotifier<Transform> _emphScale = ValueNotifier<Transform>(
    _emphTransformFor(1.0),
  );

  // Karaoke fill progress (0..1) of the active line. Only the active row's
  // render box listens to it (see _buildRow), so a tick repaints one layer.
  final ValueNotifier<double> _kProgress = ValueNotifier<double>(0);
  AppState? _posApp;
  Timer? _kTimer;

  // Prelude "· · ·" row: shown at the anchor while the playback is before the
  // first lyric line (anchor −1), filling linearly over [0, firstLine.start].
  bool _prelude = false;

  static Transform _emphTransformFor(double t) => Transform.scale(
    scale: 0.98 + 0.02 * Curves.easeOutCubic.transform(t),
    alignment: Alignment.topLeft,
  );

  double _bottomFrom = NpLyricsView.bottomFadeHidden;
  double _bottomTo = NpLyricsView.bottomFadeHidden;

  // Scroll transition state: old settled screen top per row index.
  Map<int, double>? _fromScreenTop;
  double _scrollMs = NpLyricsView.scrollMs.toDouble();
  bool _stagger = false;

  // Cached geometry.
  _Geom? _geom;
  Size? _geomSize;
  int? _geomAnchor;
  int? _geomSinging;
  int? _geomPicked;
  double? _geomFactor;
  List<NpLyricRow>? _geomRows;
  bool _geomPrelude = false;
  Size? _lastSize;

  @override
  void initState() {
    super.initState();
    _scrollCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: NpLyricsView.scrollMs),
      animationBehavior: AnimationBehavior.preserve,
    );
    _emphCtrl = AnimationController(
      vsync: this,
      value: 1.0,
      duration: NpLyricsView.emphasisDuration,
      animationBehavior: AnimationBehavior.preserve,
    )..addListener(_onEmphTick);
    _fadeCtrl = AnimationController(
      vsync: this,
      duration: NpLyricsView.fadeDuration,
      animationBehavior: AnimationBehavior.preserve,
    )..addListener(_onFadeTick);
    _bottomFrom = _bottomFor(widget.controlsShown);
    _bottomTo = _bottomFrom;
    _fade = ValueNotifier<double>(_bottomFrom);
    _attachPosition();
  }

  // The karaoke fill follows [AppState.pos] while a position source is
  // attached (tv_now_playing) or [NpLyricsView.positionSeconds] is given; with
  // neither (standalone / tests) it runs its own timer that advances through
  // each active line's cue in real time. Nothing ticks once the last line is
  // fully lit.
  AppState? _inheritedApp;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    AppState? app;
    try {
      app = AppScope.of(context);
    } catch (_) {
      app = null;
    }
    if (!identical(app, _inheritedApp)) {
      _inheritedApp = app;
      _attachPosition();
    }
  }

  void _attachPosition() {
    final fromWidget = widget.positionSeconds;
    if (fromWidget != null) {
      _detachApp();
      _onKaraokePosition();
      return;
    }
    final app = _inheritedApp;
    if (app != null) {
      if (!identical(app, _posApp)) {
        _detachApp();
        _posApp = app;
        app.pos.addListener(_onKaraokePosition);
        // Pause / play / seek also notify the app state: the fill must stop
        // the moment playback pauses (the position notifier alone stops
        // firing, which would otherwise let the frame clock run on).
        app.addListener(_onAppChanged);
      }
      _onKaraokePosition();
    }
  }

  void _detachApp() {
    _posApp?.pos.removeListener(_onKaraokePosition);
    _posApp?.removeListener(_onAppChanged);
    _posApp = null;
  }

  void _onAppChanged() {
    if (!mounted) return;
    _onKaraokePosition();
  }

  final Stopwatch _wall = Stopwatch()..start();

  static bool _inBuildPhase() =>
      SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks ||
      SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.midFrameMicrotasks;

  // Smooth clock for the fill. The engine reports the position only ~10 times
  // a second (`AppState.pos`); driving the fill straight from those samples
  // moves it in visible ~100 ms steps. While playing, the last sample anchors
  // a clock and the fill position is extrapolated on every animation frame
  // (`anchorMs + clock − anchorClock`), re-linearised on each new sample, so
  // the front moves smoothly at the real playback rate. Paused, it rests at
  // the sample. A sample far from the prediction (seek / track start) is
  // taken as the new anchor immediately.
  //
  // Frames come from post-frame callbacks + `scheduleFrame()` (not a Ticker):
  // the clock advances by the engine's vsync frame timestamps
  // (SchedulerBinding.currentFrameTimeStamp), never by wall-clock reads. It
  // only schedules the next frame while a tracked position is playing and the
  // current cue is still filling, so nothing runs at rest and the page adds
  // no transient callbacks (other widgets' ticker-free guarantees hold).
  double _kClockMs = 0;
  double _anchorClockMs = 0;
  Duration? _lastFrameStamp;
  double _anchorMs = 0;
  bool _hasAnchor = false;
  bool _kFrameRequested = false;

  bool get _trackedByApp => widget.positionSeconds == null && _posApp != null;
  bool get _live => widget.positionSeconds != null || _posApp != null;

  void _requestKFrame() {
    if (_kFrameRequested) return;
    _kFrameRequested = true;
    SchedulerBinding.instance.addPostFrameCallback(_onKPostFrame);
    SchedulerBinding.instance.scheduleFrame();
  }

  void _onKPostFrame(Duration _) {
    _kFrameRequested = false;
    if (!mounted) return;
    final stamp = SchedulerBinding.instance.currentFrameTimeStamp;
    final prev = _lastFrameStamp;
    _lastFrameStamp = stamp;
    if (!_hasAnchor) return;
    if (prev != null) {
      _kClockMs += (stamp - prev).inMicroseconds / 1000.0;
    }
    final filling = _setKaraoke(_anchorMs + (_kClockMs - _anchorClockMs));
    if (filling) _requestKFrame();
  }

  void _stopKClock() {
    _hasAnchor = false;
    _lastFrameStamp = null;
  }

  void _onKaraokePosition() {
    if (!_live) {
      _setKaraoke(_wall.elapsedMilliseconds.toDouble());
      return;
    }
    final double sample;
    final bool playing;
    if (widget.positionSeconds != null) {
      sample = widget.positionSeconds! * 1000.0;
      playing = false;
    } else {
      sample = _posApp!.position * 1000.0;
      playing = _posApp!.playing;
    }
    if (_trackedByApp && playing) {
      if (_hasAnchor) {
        final predicted = _anchorMs + (_kClockMs - _anchorClockMs);
        final diff = sample - predicted;
        // Far from the prediction → seek / new track: trust the sample.
        // Otherwise keep the smooth clock (continuing from the prediction,
        // not from the coarser 100 ms sample), nudged 20 % of the way toward
        // the sample so slow clock drift is corrected without a visible step;
        // re-linearise from here.
        _anchorMs = diff.abs() > 700 ? sample : predicted + diff * 0.2;
      } else {
        _anchorMs = sample;
      }
      _anchorClockMs = _kClockMs;
      _hasAnchor = true;
      _setKaraoke(_anchorMs);
      _requestKFrame();
    } else {
      _stopKClock();
      _anchorMs = sample;
      _anchorClockMs = _kClockMs;
      _setKaraoke(sample);
    }
  }

  /// Resolved karaoke target for the current playback position [ms]:
  /// - prelude: before the first lyric line (anchor −1, singing −1, not
  ///   picking) the "· · ·" prelude row fills linearly over [0, first start];
  /// - line: the singing line, or — during the interlude after the blank cue
  ///   that ended it (singing = −1, anchor on that line) — the anchor line
  ///   itself, filling to the end of its cue;
  /// - none: nothing to fill (a picked row, no cue end, last line with no
  ///   end).
  ({bool prelude, int row, double start, double end})? _karaokeTarget() {
    final rows = widget.rows;
    if (rows.isEmpty || widget.picked != null) return null;
    if (widget.singing >= 0 && widget.singing < rows.length) {
      final k = widget.singing;
      final end = _cueEndOf(rows, k);
      if (end == null) return null;
      return (
        prelude: false,
        row: k,
        start: rows[k].startMs.toDouble(),
        end: end,
      );
    }
    if (widget.singing < 0) {
      // Before the first line: prelude dots. Only when no line has been
      // reached yet and the first line starts in the future.
      final a = widget.anchor;
      if (a != null && a < 0 && rows.first.startMs > 0) {
        return (
          prelude: true,
          row: _anchorFor(null, widget.anchor, widget.singing, rows.length),
          start: 0,
          end: rows.first.startMs.toDouble(),
        );
      }
      final anchor = _anchorFor(null, widget.anchor, -1, rows.length);
      final end = _cueEndOf(rows, anchor);
      if (end != null) {
        return (
          prelude: false,
          row: anchor,
          start: rows[anchor].startMs.toDouble(),
          end: end,
        );
      }
    }
    return null;
  }

  double _progressFor(double ms) {
    final t = _karaokeTarget();
    if (t == null) return 0;
    final span = t.end - t.start;
    if (span <= 0) return ms >= t.end ? 1 : 0;
    if (ms <= t.start) return 0;
    if (ms >= t.end) return 1;
    return (ms - t.start) / span;
  }

  /// Updates the fill for [ms]; returns true while the active cue still has
  /// fill left (the caller keeps ticking).
  bool _setKaraoke(double ms) {
    final t = _karaokeTarget();
    final pre = t?.prelude ?? false;
    if (pre != _prelude) {
      // Show / hide the prelude row: rebuild the row stack (geometry). Not
      // during build / layout (a parent rebuild that changed singing first
      // calls this from didUpdateWidget): the geometry is recomputed on the
      // next frame instead.
      if (mounted && !_inBuildPhase()) {
        setState(() => _prelude = pre);
      } else {
        _prelude = pre;
        _geom = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() {});
        });
      }
    }
    if (t != null) {
      _kProgress.value = _progressFor(ms);
    }
    final filling = t != null && _kProgress.value < 1 && ms < t.end;
    // Standalone only (no position source): the view runs its own timer
    // through each active cue in real time. With a position source the fill
    // follows the extruded clock (frames) or the samples.
    final standalone = !_live;
    // Keep the clock alive while the fill is unfinished OR (interlude /
    // prelude) while the cue's end is still ahead — the fill must reach
    // 100 % at the end.
    final needsTimer = standalone && t != null && ms < t.end;
    if (needsTimer && _kTimer == null) {
      _kTimer = Timer.periodic(
        const Duration(milliseconds: 50),
        (_) => _onKaraokePosition(),
      );
    } else if (!needsTimer && _kTimer != null) {
      _kTimer!.cancel();
      _kTimer = null;
    }
    return filling;
  }

  @override
  void dispose() {
    _emphCtrl.removeListener(_onEmphTick);
    _detachApp();
    _kTimer?.cancel();
    _kTimer = null;
    _scrollCtrl.dispose();
    _emphCtrl.dispose();
    _fadeCtrl.dispose();
    _fade.dispose();
    _emphScale.dispose();
    _kProgress.dispose();
    super.dispose();
  }

  void _onEmphTick() {
    _emphScale.value = _emphTransformFor(_emphCtrl.value);
  }

  double _bottomFor(bool shown) =>
      shown ? NpLyricsView.bottomFadeShown : NpLyricsView.bottomFadeHidden;

  void _onFadeTick() {
    final t = Curves.easeOutCubic.transform(_fadeCtrl.value);
    _fade.value = _bottomFrom + (_bottomTo - _bottomFrom) * t;
  }

  // Anchor row: the picked row; else the last reached line ([NpLyricsView.
  // anchor] = app.lyricAnchorIndex, which stays on the last line during an
  // interlude); else [singing]; else the first line.
  static int _anchorFor(int? picked, int? anchor, int singing, int length) {
    if (length <= 0) return 0;
    final a =
        picked ??
        ((anchor != null && anchor >= 0)
            ? anchor
            : (singing >= 0 ? singing : 0));
    return a.clamp(0, length - 1);
  }

  @override
  void didUpdateWidget(covariant NpLyricsView old) {
    super.didUpdateWidget(old);
    if (old.positionSeconds != widget.positionSeconds) {
      _attachPosition();
    } else if (old.singing != widget.singing ||
        !_rowsEqual(old.rows, widget.rows)) {
      _onKaraokePosition();
    }
    if (old.controlsShown != widget.controlsShown) {
      _bottomFrom = _fade.value;
      _bottomTo = _bottomFor(widget.controlsShown);
      _fadeCtrl.forward(from: 0);
    }
    final size = _lastSize;
    final rowsChanged = !_rowsEqual(old.rows, widget.rows);
    if (rowsChanged || size == null || widget.rows.isEmpty) {
      _snapAll(resetEmphasis: true);
      return;
    }
    final oldAnchor = _anchorFor(
      old.picked,
      old.anchor,
      old.singing,
      old.rows.length,
    );
    final newAnchor = _anchorFor(
      widget.picked,
      widget.anchor,
      widget.singing,
      widget.rows.length,
    );
    final oldPrelude = _geomPrelude;
    final newPrelude = _prelude;
    // FLIP only between geometries with the same row indexing (prelude
    // rows shift every lyric row by one); otherwise snap.
    if (oldPrelude == newPrelude &&
        (newAnchor != oldAnchor || old.picked != widget.picked)) {
      final oldGeo = _geom;
      if (oldGeo == null ||
          oldGeo.anchor >= oldGeo.rows.length ||
          oldGeo.anchor >= old.rows.length) {
        _snapAll(resetEmphasis: false);
        if (newAnchor != oldAnchor) _emphCtrl.forward(from: 0);
        return;
      }
      final newGeo = _geomFor(widget, size);
      final from = <int, double>{};
      for (var i = 0; i < newGeo.rows.length && i < oldGeo.rows.length; i++) {
        from[i] = _settledTop(
          oldGeo,
          i,
          picked: old.picked == null
              ? null
              : old.picked! + (oldGeo.prelude ? 1 : 0),
          topInset: old.topInset,
        );
      }
      // Emphasis restarts whenever the anchor line changes.
      if (newAnchor != oldAnchor) _emphCtrl.forward(from: 0);
      if (widget.picked != old.picked) {
        // Pick / pick-clear (or pick move): 240 ms tween between the
        // top-aligned rest offset and the centred pick offset, no stagger.
        _startScroll(from, NpLyricsView.pickMs.toDouble(), stagger: false);
      } else if ((newAnchor - oldAnchor).abs() > 2) {
        // Seek / track jump: snap.
        _snapScroll();
      } else {
        _startScroll(from, NpLyricsView.scrollMs.toDouble(), stagger: true);
      }
    } else if (oldPrelude != newPrelude ||
        old.singing != widget.singing ||
        old.blurSigmaFactor != widget.blurSigmaFactor ||
        old.topInset != widget.topInset) {
      // Roles/layout changed without moving the anchor: snap. A prelude
      // show/hide also restarts the emphasis on the new focal row.
      _snapScroll();
      if (oldPrelude != newPrelude) _emphCtrl.forward(from: 0);
    }
  }

  /// Screen y of the anchor line's top for the given mode: at rest the
  /// current line's block starts [NpLyricsView.restDropFactor] line-heights
  /// below [topInset] (r11: 1.5 line-heights ≈ 93.7 px → top ≈ 211.4 at
  /// 720, so with one-line rows the history above the current line leaves
  /// half a line of the previous line cut by the top edge and the next
  /// lines bleed past the bottom edge), or the picked row centred at 50 %
  /// of the view height in pick mode.
  double _anchorLineTop(
    _Geom g, {
    required int? picked,
    required double topInset,
  }) {
    if (picked != null) {
      final rowH = g.rows[g.anchor].height;
      return g.size.height * NpLyricsView.pickCenterFactor - rowH / 2;
    }
    return topInset +
        NpLyricsView.activeMainSizeFor(g.size.height) *
            NpLyricsView.mainLineHeight *
            NpLyricsView.restDropFactor;
  }

  /// Settled screen top of row [i] in [g] for the given mode.
  double _settledTop(
    _Geom g,
    int i, {
    required int? picked,
    required double topInset,
  }) {
    final anchorTop = g.rows[g.anchor].top;
    return _anchorLineTop(g, picked: picked, topInset: topInset) +
        g.rows[i].top -
        anchorTop;
  }

  void _startScroll(Map<int, double> from, double ms, {required bool stagger}) {
    _fromScreenTop = from;
    _scrollMs = ms;
    _stagger = stagger;
    _scrollCtrl.duration = Duration(milliseconds: ms.round());
    _scrollCtrl.forward(from: 0);
  }

  void _snapScroll() {
    _geom = null;
    _scrollCtrl.stop();
    _scrollCtrl.value = 0;
    _fromScreenTop = null;
    _scrollMs = 0;
    _stagger = false;
  }

  void _snapAll({required bool resetEmphasis}) {
    _snapScroll();
    if (resetEmphasis) _emphCtrl.value = 1.0;
  }

  _Geom _geomFor(NpLyricsView w, Size size) {
    // Prelude mode is a pure function of the widget state (no position source
    // needed): before the first line, not picking, karaoke on.
    final wantPrelude =
        w.karaoke &&
        w.picked == null &&
        w.rows.isNotEmpty &&
        w.singing < 0 &&
        w.anchor != null &&
        w.anchor! < 0 &&
        w.rows.first.startMs > 0;
    if (wantPrelude != _prelude) {
      _prelude = wantPrelude;
      _geom = null;
    }
    final anchor = _anchorFor(w.picked, w.anchor, w.singing, w.rows.length);
    final c = _geom;
    if (c != null &&
        _geomSize == size &&
        _geomAnchor == anchor &&
        _geomSinging == w.singing &&
        _geomPicked == w.picked &&
        _geomFactor == w.blurSigmaFactor &&
        _geomPrelude == _prelude &&
        _geomRows != null &&
        _rowsEqual(_geomRows!, w.rows)) {
      return c;
    }
    final g = _computeGeom(w, size, anchor);
    _geomPrelude = _prelude;
    _geom = g;
    _geomSize = size;
    _geomAnchor = anchor;
    _geomSinging = w.singing;
    _geomPicked = w.picked;
    _geomFactor = w.blurSigmaFactor;
    _geomRows = List<NpLyricRow>.of(w.rows);
    return g;
  }

  // The last row whose start is at or before the anchor's start (the line
  // that was sung before a blank cue interrupted it).
  static int? _lastRowAtOrBefore(
    NpLyricsView w,
    List<NpLyricRow> rows,
    int anchor,
  ) {
    if (rows.isEmpty || anchor < 0 || anchor >= rows.length) return null;
    final at = rows[anchor].startMs;
    for (var i = anchor; i >= 0; i--) {
      if (rows[i].startMs <= at) return i;
    }
    return null;
  }

  /// End (ms) of the karaoke cue of row [k]: its clearAt (blank cue), else
  /// its endMs, else the next row's start; null when none is later than the
  /// row's start.
  static double? _cueEndOf(List<NpLyricRow> rows, int k) {
    final start = rows[k].startMs;
    final end =
        rows[k].clearAt ??
        rows[k].endMs ??
        (k + 1 < rows.length ? rows[k + 1].startMs : null);
    if (end == null || end <= start) return null;
    return end.toDouble();
  }

  _Geom _computeGeom(NpLyricsView w, Size size, int anchor) {
    final h = size.height;
    final active = NpLyricsView.activeMainSizeFor(h);
    final neighbour = active * NpLyricsView.neighbourScale;
    final _Metrics m = (
      active: active,
      neighbour: neighbour,
      activeSub: active * NpLyricsView.activeSubScale,
      neighbourSub: neighbour * NpLyricsView.neighbourSubScale,
      rowGap: (h * NpLyricsView.rowGapFactor)
          .clamp(NpLyricsView.rowGapMin, NpLyricsView.rowGapMax)
          .toDouble(),
    );
    final rows = w.rows;
    final geos = <_RowGeo>[];
    var y = 0.0;
    // Karaoke row: the singing line, or — when the playback is past the
    // blank cue that ended it (w.singing = −1: interlude before the next
    // line) — the last line above the anchor. Its fill keeps running to the
    // end of its cue (the blank cue timestamp) instead of freezing part way.
    int? kRow;
    if (w.karaoke && w.picked == null && w.rows.isNotEmpty) {
      kRow = (w.singing >= 0 && w.singing < rows.length)
          ? w.singing
          : (w.singing < 0 ? _lastRowAtOrBefore(w, rows, anchor) : null);
      if (w.singing < 0) {
        // Only if the line has a real cue end (clearAt / endMs / next start).
        if (kRow == null || _cueEndOf(rows, kRow) == null) kRow = null;
        // Before the first line (anchor −1): nothing is sung yet — the
        // prelude row takes over (or nothing karaokes if there is no prelude).
        if (w.anchor != null && w.anchor! < 0) kRow = null;
      }
    }
    // Prelude row: a "· · ·" row shown in place of the first line (which
    // moves one slot below) while the playback is before the first line and
    // the view is at rest (not picking). It is the anchor's row: focal, big,
    // karaoke-filled by the prelude progress.
    final showPrelude =
        _prelude &&
        w.karaoke &&
        w.picked == null &&
        rows.isNotEmpty &&
        w.singing < 0 &&
        w.anchor != null &&
        w.anchor! < 0;
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      // While picking, only the picked line is the big, crisp anchor; the
      // still-sung line drops back to a neighbour so two lines never compete.
      final picked = i == w.picked;
      // The karaoke row also stays the focal (big, crisp) line while its
      // fill is still running through an interlude; once the fill has ended
      // the focus returns to the anchor (which none of the lines is yet).
      final karaokeRow = i == kRow;
      final singingHere = w.picked == null && i == w.singing;
      // Focal = the speaking/sung line while it is being sung or its cue is
      // still filling. Anchor is normally the same row except during an
      // interlude, when a blank cue already ended the line (singing = −1).
      final focal = karaokeRow || singingHere;
      // In prelude mode the prelude row is the focal anchor; line 0 (the
      // internal anchor slot) follows as a regular neighbour row.
      final anchorBig = i == anchor && kRow == null && !showPrelude;
      final big = anchorBig || focal;
      final mainSize = big ? m.active : m.neighbour;
      final subSize = big ? m.activeSub : m.neighbourSub;
      // The picked row's text starts after the marker + gap (19 px) instead
      // of the plain 14 px left pad.
      final pickedExtra = picked
          ? (_markerL + _markerW + _markerGap - _padL)
          : 0;
      final textW = size.width - _padL - _padR - pickedExtra;
      final mainStyle = _lyricStyle(
        mainSize,
        w: big ? w800 : w700,
        c: white,
        h: NpLyricsView.mainLineHeight,
        ls: big ? 0.25 : 0.20,
      );
      final subStyle = _lyricStyle(
        subSize,
        w: w600,
        c: white,
        h: NpLyricsView.subLineHeight,
        ls: 0.10,
      );
      var height = _measureHeight(row.main, mainStyle, textW);
      if (row.sub != null) {
        height +=
            NpLyricsView.mainSubGap + _measureHeight(row.sub!, subStyle, textW);
      }
      final crisp = anchorBig || focal;
      final dist = crisp ? 0 : (i - anchor).abs();
      final alpha = big ? NpLyricsView.activeAlpha : npLyricRowAlpha(dist);
      final subAlpha = big
          ? NpLyricsView.activeSubAlpha
          : (NpLyricsView.neighbourSubAlpha *
                    npLyricRowAlpha(dist) /
                    npLyricRowAlpha(1))
                .clamp(0.0, NpLyricsView.neighbourSubAlpha)
                .toDouble();
      final sigma = crisp
          ? 0.0
          : npLyricBlurSigma(dist, m.neighbour, factor: w.blurSigmaFactor);
      geos.add(
        _RowGeo(
          top: y,
          height: height,
          big: big,
          picked: picked,
          mainSize: mainSize,
          subSize: subSize,
          alpha: alpha,
          subAlpha: subAlpha,
          blurSigma: sigma,
          textW: textW,
          // Karaoke only for the line being sung at rest (never while picking
          // another line, never on a blurred row).
          karaoke: karaokeRow && w.picked == null && sigma <= 0.01,
          karaokeStartMs: karaokeRow ? rows[i].startMs : null,
        ),
      );
      y += height + m.rowGap;
    }
    if (showPrelude) {
      final textW = size.width - _padL - _padR;
      final mainStyle = _lyricStyle(
        m.active,
        w: w800,
        c: white,
        h: NpLyricsView.mainLineHeight,
        ls: 0.25,
      );
      // The prelude row's paragraph is the three dots; measured here so the
      // first lyric row sits exactly one gap below it.
      final preH = _measureHeight(NpLyricsView.preludeText, mainStyle, textW);
      final pre = _RowGeo(
        top: 0,
        height: preH,
        big: true,
        picked: false,
        mainSize: m.active,
        subSize: m.activeSub,
        alpha: NpLyricsView.activeAlpha,
        subAlpha: NpLyricsView.activeSubAlpha,
        blurSigma: 0,
        textW: textW,
        karaoke: true,
        karaokeStartMs: 0,
        prelude: true,
      );
      final shifted = <_RowGeo>[pre];
      var py = preH + m.rowGap;
      for (final g in geos) {
        shifted.add(
          _RowGeo(
            top: py,
            height: g.height,
            big: g.big,
            picked: g.picked,
            mainSize: g.mainSize,
            subSize: g.subSize,
            alpha: g.alpha,
            subAlpha: g.subAlpha,
            blurSigma: g.blurSigma,
            textW: g.textW,
            karaoke: g.karaoke,
            karaokeStartMs: g.karaokeStartMs,
            prelude: g.prelude,
          ),
        );
        py += g.height + m.rowGap;
      }
      // The prelude row takes the anchor's slot: it is the anchor (row 0)
      // and the first lyric line follows below it.
      return _Geom(
        rows: shifted,
        metrics: m,
        anchor: 0,
        size: size,
        prelude: true,
      );
    }
    return _Geom(rows: geos, metrics: m, anchor: anchor, size: size);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.rows.isEmpty) {
      return const SizedBox.shrink(key: ValueKey('np-lyrics'));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.hasBoundedWidth ? constraints.maxWidth : 680.0;
        final h = constraints.hasBoundedHeight ? constraints.maxHeight : 720.0;
        final size = Size(w, h);
        _lastSize = size;
        final g = _geomFor(widget, size);
        // Only the scroll controller rebuilds the row stack. The emphasis
        // pulse (a 2 % scale on the active row) does not rebuild anything:
        // its Transform.scale listens to a value notifier driven by
        // _emphCtrl, so a tick only re-applies one transform.
        final rowsStack = AnimatedBuilder(
          animation: _scrollCtrl,
          builder: (context, _) => _buildStack(g),
        );
        return SizedBox(
          key: const ValueKey('np-lyrics'),
          width: w,
          height: h,
          child: ValueListenableBuilder<double>(
            valueListenable: _fade,
            child: rowsStack,
            builder: (context, bottom, child) => NpLyricsFadeMask(
              key: const ValueKey('np-lyrics-fade'),
              bottomFade: bottom,
              child: child!,
            ),
          ),
        );
      },
    );
  }

  Widget _buildStack(_Geom g) {
    final size = g.size;
    final anchor = g.anchor;
    final anchorTop = g.rows[anchor].top;
    final picked = widget.picked;
    final anchorLineTop = _anchorLineTop(
      g,
      // In prelude mode the pick index (lyric row, 0-based) maps to the
      // internal row index (shifted by one); prelude mode never picks
      // anyway (picking hides it).
      picked: picked == null ? null : picked + (g.prelude ? 1 : 0),
      topInset: widget.topInset,
    );

    double screenTop(int i) => anchorLineTop + g.rows[i].top - anchorTop;

    double dyFor(int i) {
      final from = _fromScreenTop;
      if (from == null || !_scrollCtrl.isAnimating || _scrollMs <= 0) return 0;
      final old = from[i];
      if (old == null) return 0;
      final fromDy = old - screenTop(i);
      final elapsed = _scrollCtrl.value * _scrollMs;
      final delay = _stagger
          ? NpLyricsView.staggerDelayMs(i - anchor).toDouble()
          : 0.0;
      final span = _scrollMs - delay;
      final t = span <= 0 ? 1.0 : ((elapsed - delay) / span).clamp(0.0, 1.0);
      return fromDy * (1 - _kScrollCurve.transform(t));
    }

    final children = <Widget>[];
    final shift = g.prelude ? 1 : 0;
    if (picked != null &&
        picked + shift >= 0 &&
        picked + shift < g.rows.length) {
      final pi = picked + shift;
      final pg = g.rows[pi];
      children.add(
        Positioned(
          key: const ValueKey('np-lyrics-picked'),
          left: 0,
          top: screenTop(pi) + dyFor(pi) - _backdropV,
          width: size.width,
          height: pg.height + _backdropV * 2,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: wa(_backdropAlpha),
              borderRadius: BorderRadius.circular(_backdropRadius),
            ),
          ),
        ),
      );
    }
    for (var i = 0; i < g.rows.length; i++) {
      if (!g.rows[i].prelude && (i - anchor).abs() > _kWindow) continue;
      // Rows above the anchor are built at rest too: they sit above the
      // current line and fade out through the top edge (full-height lyric
      // column), and they are already mounted when the anchor advances so
      // the FLIP scroll slides them up smoothly.
      final top = screenTop(i);
      if (top > size.height + _kOverscan ||
          top + g.rows[i].height < -_kOverscan) {
        continue;
      }
      children.add(_buildRow(i, g, top + dyFor(i)));
    }
    return Stack(clipBehavior: Clip.hardEdge, children: children);
  }

  Widget _buildRow(int i, _Geom g, double top) {
    final geo = g.rows[i];
    final row = geo.prelude
        ? const NpLyricRow(main: NpLyricsView.preludeText, startMs: 0)
        : widget.rows[i - (g.prelude ? 1 : 0)];
    final mainStyle = _lyricStyle(
      geo.mainSize,
      w: geo.big ? w800 : w700,
      c: wa(geo.alpha),
      h: NpLyricsView.mainLineHeight,
      ls: geo.big ? 0.25 : 0.20,
    );
    final subStyle = _lyricStyle(
      geo.subSize,
      w: w600,
      c: wa(geo.subAlpha),
      h: NpLyricsView.subLineHeight,
      ls: 0.10,
    );
    final scaler = _kTextScalerOf(context, geo.textW);
    Widget main = CjkText(
      row.main,
      maxLines: 4,
      overflow: TextOverflow.ellipsis,
      softWrap: true,
      style: mainStyle,
    );
    if (geo.karaoke) {
      // Karaoke fill: dim base + bright sweep. The schedule depends only on
      // position (never on the wall clock), so a paused line shows progress
      // up to where it stopped and resumes from there. With per-word timing
      // (and the original text shown as the main text) the fill follows the
      // words; the prelude row is always a plain linear sweep.
      final t = _karaokeTarget();
      final cueStart = t?.start.toInt() ?? 0;
      final cueEnd = t?.end.toInt() ?? 0;
      final useWords =
          !geo.prelude &&
          row.words.isNotEmpty &&
          (row.original == null || row.original == row.main);
      main = NpLyricsKaraokeText(
        key: const ValueKey('np-karaoke-active'),
        text: row.main,
        style: mainStyle,
        baseColor: wa(geo.alpha * NpLyricsView.kNpKaraokeBase),
        fillColor: wa(geo.alpha),
        progress: _kProgress,
        textScaler: scaler,
        paragraphWidth: geo.textW,
        words: useWords ? row.words : const [],
        cueStartMs: cueStart,
        cueEndMs: cueEnd,
      );
    }
    Widget col = Column(
      key: i == g.anchor ? const ValueKey('np-lyrics-active') : null,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        main,
        if (row.sub != null) ...[
          const SizedBox(height: NpLyricsView.mainSubGap),
          CjkText(
            row.sub!,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            softWrap: true,
            style: subStyle,
          ),
        ],
      ],
    );
    if (geo.blurSigma > 0.01 && !geo.karaoke) {
      col = ImageFiltered(
        key: ValueKey('np-lyric-blur-$i'),
        imageFilter: ui.ImageFilter.blur(
          sigmaX: geo.blurSigma,
          sigmaY: geo.blurSigma,
        ),
        child: col,
      );
    }
    if (geo.big) {
      // Emphasis pulse: 0.98 → 1.0 over emphasisDuration on the active row
      // only. A ValueListenableBuilder<Transform> rebuilds nothing but the
      // single Transform widget (the child subtree is handed through), driven
      // by [_emphScale] which follows _emphCtrl.
      col = _NpEmphasis(scale: _emphScale, child: col);
    }
    final Widget body;
    if (geo.picked) {
      body = Padding(
        padding: const EdgeInsets.only(left: _markerL, right: _padR),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.only(top: geo.mainSize * 0.08),
              child: Container(
                key: const ValueKey('tv-np-lyric-sel'),
                width: _markerW,
                height: geo.mainSize * 1.12,
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(2.5),
                ),
              ),
            ),
            const SizedBox(width: _markerGap),
            Expanded(child: col),
          ],
        ),
      );
    } else {
      body = Padding(
        padding: const EdgeInsets.only(left: _padL, right: _padR),
        child: col,
      );
    }
    return Positioned(
      key: geo.prelude
          ? const ValueKey('np-lyrics-prelude')
          : ValueKey('np-lyric-${i - (g.prelude ? 1 : 0)}'),
      left: 0,
      top: top,
      width: g.size.width,
      child: body,
    );
  }
}
