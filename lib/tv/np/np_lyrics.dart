// Adapted from AM for TV (MIT) — see THIRD_PARTY_NOTICES.md.
//
// Apple Music / am_atv–style lyric viewport for the TV Now Playing page.
//
// Layout & motion (adapted from am_atv's LyricViewport / PlayerScreen lyrics
// and scaled from its 540-high reference to our 1280×720 logical screen):
// - at rest the active (singing) line is TOP-ALIGNED: its top sits at
//   [NpLyricsView.topInset] (the integrator passes the cover top), so the
//   first visible line is the current line and past lines scroll up above
//   the top edge (clipped; only the current and following lines show);
// - in pick mode (UP/DOWN) the picked row is centred vertically in the view
//   (its middle at 50 % of the view height), context lines above/below shown;
// - rows are measured (wrapped, no ellipsis up to 4 lines) and placed in a
//   Stack; only a window of ±8 rows around the anchor is built;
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
// - top 9 % fade + bottom fade (24 % with controls shown, 14 % hidden, 420 ms)
//   via a ShaderMask with BlendMode.dstIn (same as am_atv's DST_IN mask);
// - a picked row (our UP/DOWN pick mode) is the anchor, crisp and bright, with
//   am_atv's rounded focus backdrop (white α .17, radius 16, ±8 px vertical)
//   and our thin accent marker bar.
//
// All controllers use AnimationBehavior.preserve: the TV reports animations
// disabled, which would otherwise shorten every run to ~5 %. Nothing ticks at
// rest.

import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:yesplaymusic/theme.dart';

/// One display row of lyrics (integrator precomputes main / translation text).
class NpLyricRow {
  const NpLyricRow({required this.main, this.sub, required this.startMs});

  /// Original text (or translation when the mode says so).
  final String main;

  /// Secondary line (translation), or null.
  final String? sub;

  /// Start time of the line in milliseconds.
  final int startMs;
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

/// Gradient stops of the viewport fade mask: top 9 % transparent → opaque,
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
    required this.picked,
    this.controlsShown = false,
    this.blurSigmaFactor = 0.03,
    this.topInset = 0,
  });

  /// Display rows (main + optional translation).
  final List<NpLyricRow> rows;

  /// Index of the currently sung line (`app.lyricIndex`), -1 before the first.
  final int singing;

  /// Index chosen with UP/DOWN (our pick mode), or null.
  final int? picked;

  /// Bottom fade: 24 % when the controls are shown, 14 % when hidden.
  final bool controlsShown;

  /// Blur factor of non-current lines (nearest neighbours); ours is 0.03.
  final double blurSigmaFactor;

  /// Rest-mode top inset: at rest the active (singing) line's top is placed
  /// at this offset from the view's top. The view spans the full height
  /// (`Positioned(top: 0, bottom: 0)`), so the integrator passes the cover
  /// top y relative to the view top; past lines scroll above it.
  final double topInset;

  // ---- layout numbers (at h = 720) ----
  /// Pick mode: the picked row's vertical centre sits at 50 % of the view
  /// height (its top at `h * 0.5 - rowHeight / 2`).
  static const double pickCenterFactor = 0.5;

  /// Top fade gradient length as a fraction of the view height.
  static const double topFadeFactor = 0.09;

  /// Bottom fade with the controls shown / hidden.
  static const double bottomFadeShown = 0.24;
  static const double bottomFadeHidden = 0.10;

  /// Active main text size: `(h * 0.070).clamp(38, 60)` → 50.4 px at 720.
  static double activeMainSizeFor(double h) =>
      (h * 0.070).clamp(38.0, 60.0).toDouble();

  static const double neighbourScale = 0.67; // 33.8 px at 720
  static const double activeSubScale = 0.70; // 35.3 px at 720
  static const double neighbourSubScale = 0.70; // 22.6 px at 720
  static const double mainLineHeight = 1.24;
  static const double subLineHeight = 1.32;
  static const double mainSubGap = 5.0; // main → translation
  static const double activeAlpha = 0.96;
  static const double activeSubAlpha = 0.70;
  static const double neighbourSubAlpha = 0.40;

  static const int scrollMs = 750;
  static const int pickMs = 240;
  static const Duration emphasisDuration = Duration(milliseconds: 650);
  static const Duration fadeDuration = Duration(milliseconds: 420);

  /// Stagger delay (ms) for a row [m] lines below the new anchor.
  static int staggerDelayMs(int m) {
    if (m <= 1) return 0;
    const table = [0, 65, 114, 146, 163];
    return table[(m.clamp(1, 5)) - 1];
  }

  @override
  State<NpLyricsView> createState() => _NpLyricsViewState();
}

const _softTextShadow = [
  Shadow(color: Color(0x59000000), blurRadius: 8, offset: Offset(0, 2)),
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
const double _kOverscan = 260;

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

bool _rowsEqual(List<NpLyricRow> a, List<NpLyricRow> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].startMs != b[i].startMs ||
        a[i].main != b[i].main ||
        a[i].sub != b[i].sub) {
      return false;
    }
  }
  return true;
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
}

class _Geom {
  const _Geom({
    required this.rows,
    required this.metrics,
    required this.anchor,
    required this.size,
  });

  final List<_RowGeo> rows;
  final _Metrics metrics;
  final int anchor;
  final Size size;
}

class _NpLyricsViewState extends State<NpLyricsView>
    with TickerProviderStateMixin {
  late final AnimationController _scrollCtrl;
  late final AnimationController _emphCtrl;
  late final AnimationController _fadeCtrl;
  late final ValueNotifier<double> _fade;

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
    );
    _fadeCtrl = AnimationController(
      vsync: this,
      duration: NpLyricsView.fadeDuration,
      animationBehavior: AnimationBehavior.preserve,
    )..addListener(_onFadeTick);
    _bottomFrom = _bottomFor(widget.controlsShown);
    _bottomTo = _bottomFrom;
    _fade = ValueNotifier<double>(_bottomFrom);
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _emphCtrl.dispose();
    _fadeCtrl.dispose();
    _fade.dispose();
    super.dispose();
  }

  double _bottomFor(bool shown) =>
      shown ? NpLyricsView.bottomFadeShown : NpLyricsView.bottomFadeHidden;

  void _onFadeTick() {
    final t = Curves.easeOutCubic.transform(_fadeCtrl.value);
    _fade.value = _bottomFrom + (_bottomTo - _bottomFrom) * t;
  }

  int _anchorFor(int? picked, int singing, int length) {
    final a = picked ?? (singing >= 0 ? singing : 0);
    if (length <= 0) return 0;
    return a.clamp(0, length - 1);
  }

  @override
  void didUpdateWidget(covariant NpLyricsView old) {
    super.didUpdateWidget(old);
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
    final oldAnchor = _anchorFor(old.picked, old.singing, old.rows.length);
    final newAnchor = _anchorFor(
      widget.picked,
      widget.singing,
      widget.rows.length,
    );
    if (newAnchor != oldAnchor || old.picked != widget.picked) {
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
          picked: old.picked,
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
    } else if (old.singing != widget.singing ||
        old.blurSigmaFactor != widget.blurSigmaFactor ||
        old.topInset != widget.topInset) {
      // Roles/layout changed without moving the anchor: snap.
      _snapScroll();
    }
  }

  /// Screen y of the anchor line's top for the given mode: [topInset] at
  /// rest (top-aligned with the cover), or the picked row centred at 50 % of
  /// the view height in pick mode.
  double _anchorLineTop(
    _Geom g, {
    required int? picked,
    required double topInset,
  }) {
    if (picked != null) {
      final rowH = g.rows[g.anchor].height;
      return g.size.height * NpLyricsView.pickCenterFactor - rowH / 2;
    }
    return topInset;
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
    final anchor = _anchorFor(w.picked, w.singing, w.rows.length);
    final c = _geom;
    if (c != null &&
        _geomSize == size &&
        _geomAnchor == anchor &&
        _geomSinging == w.singing &&
        _geomPicked == w.picked &&
        _geomFactor == w.blurSigmaFactor &&
        _geomRows != null &&
        _rowsEqual(_geomRows!, w.rows)) {
      return c;
    }
    final g = _computeGeom(w, size, anchor);
    _geom = g;
    _geomSize = size;
    _geomAnchor = anchor;
    _geomSinging = w.singing;
    _geomPicked = w.picked;
    _geomFactor = w.blurSigmaFactor;
    _geomRows = List<NpLyricRow>.of(w.rows);
    return g;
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
      rowGap: (h * 0.0333).clamp(16.0, 32.0).toDouble(),
    );
    final rows = w.rows;
    final geos = <_RowGeo>[];
    var y = 0.0;
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      // While picking, only the picked line is the big, crisp anchor; the
      // still-sung line drops back to a neighbour so two lines never compete.
      final picked = i == w.picked;
      final big = i == anchor || (w.picked == null && i == w.singing);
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
      final crisp = i == anchor || (w.picked == null && i == w.singing);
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
        ),
      );
      y += height + m.rowGap;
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
        final rowsStack = AnimatedBuilder(
          animation: Listenable.merge([_scrollCtrl, _emphCtrl]),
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
    final rows = widget.rows;
    final size = g.size;
    final anchor = g.anchor;
    final anchorTop = g.rows[anchor].top;
    final picked = widget.picked;
    final emphScale =
        0.98 + 0.02 * Curves.easeOutCubic.transform(_emphCtrl.value);
    final anchorLineTop = _anchorLineTop(
      g,
      picked: picked,
      topInset: widget.topInset,
    );
    final animating = _scrollCtrl.isAnimating && _scrollMs > 0;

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
    if (picked != null && picked >= 0 && picked < g.rows.length) {
      final pg = g.rows[picked];
      children.add(
        Positioned(
          key: const ValueKey('np-lyrics-picked'),
          left: 0,
          top: screenTop(picked) + dyFor(picked) - _backdropV,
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
    for (var i = 0; i < rows.length; i++) {
      if ((i - anchor).abs() > _kWindow) continue;
      // At rest only the current line and the following lines are shown:
      // past lines have scrolled above the top edge (they are kept only
      // while a scroll/tween is still sliding them out).
      if (picked == null && i < anchor && !animating) continue;
      final top = screenTop(i);
      if (top > size.height + _kOverscan ||
          top + g.rows[i].height < -_kOverscan) {
        continue;
      }
      children.add(_buildRow(i, g, top + dyFor(i), emphScale));
    }
    return Stack(clipBehavior: Clip.hardEdge, children: children);
  }

  Widget _buildRow(int i, _Geom g, double top, double emphScale) {
    final geo = g.rows[i];
    final row = widget.rows[i];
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
    Widget col = Column(
      key: i == g.anchor ? const ValueKey('np-lyrics-active') : null,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CjkText(
          row.main,
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
          softWrap: true,
          style: mainStyle,
        ),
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
    if (geo.blurSigma > 0.01) {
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
      col = Transform.scale(
        scale: emphScale,
        alignment: Alignment.topLeft,
        child: col,
      );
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
      key: ValueKey('np-lyric-$i'),
      left: 0,
      top: top,
      width: g.size.width,
      child: body,
    );
  }
}
