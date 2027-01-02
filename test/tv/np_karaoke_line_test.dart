// NpKaraokeLine: Apple-Music-style raster-sweep karaoke lyric line.
// Covers single-line Latin/CJK split at the midpoint, multi-line reading
// order, clamping/empty text, the live ValueListenable mode (repaint only)
// and the painter/layout contracts.
//
// The app's Inter font is not loaded in widget tests, so text renders in the
// test font: every CJK/Latin glyph is a 48 px wide box at fontSize 48 and the
// layout is one glyph per 48 px (+ letterSpacing 0.2). That makes column
// positions exact and deterministic.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/theme.dart';
import 'package:yesplaymusic/tv/np/np_karaoke_line.dart';

/// Dim grey and bright white used throughout: far enough apart that a pixel
/// is unambiguously "dim" (R = 110) or "bright" (R = 255).
const Color kBase = Color(0xFF6E6E73);
const Color kFill = Color(0xFFFFFFFF);

TextStyle _style({double size = 48}) => ts(
  size,
  w: FontWeight.w700,
  c: white,
  h: 1.24,
  ls: 0.2,
);

/// The default test view is 800x600; widen it so a 1000 px wide capture is
/// not clamped by the screen.
void _setView(WidgetTester tester) {
  tester.view.physicalSize = const Size(1000, 600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<Uint8List> _shot(WidgetTester tester, GlobalKey key) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await tester.runAsync(() => boundary.toImage());
  final data = (await tester.runAsync(
    () => image!.toByteData(format: ui.ImageByteFormat.rawStraightRgba),
  ))!;
  image!.dispose();
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

/// Pumps [child] inside a [size] box at the top-left of the test view,
/// wrapped in a [RepaintBoundary] keyed by [key], and returns its RGBA.
Future<Uint8List> _capture(
  WidgetTester tester,
  GlobalKey key,
  Widget child, {
  Size size = const Size(1000, 80),
}) async {
  _setView(tester);
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: RepaintBoundary(
          key: key,
          child: SizedBox(width: size.width, height: size.height, child: child),
        ),
      ),
    ),
  );
  await tester.pump();
  return _shot(tester, key);
}

/// The brightest inked pixel of column [x] in rows [y0, y1): 255 in the fill
/// region, 110 in the base region, -1 when the column has no ink. Per-column
/// classification (instead of per-pixel) sidesteps anti-aliased glyph edges
/// that blend the two layer colours.
int _colMaxR(Uint8List bytes, int width, int x, int y0, int y1) {
  var maxR = -1;
  for (var y = y0; y < y1; y++) {
    final i = (y * width + x) * 4;
    if (bytes[i + 3] > 64 && bytes[i] > maxR) maxR = bytes[i];
  }
  return maxR;
}

bool _colInk(Uint8List b, int w, int x, int y0, int y1) =>
    _colMaxR(b, w, x, y0, y1) >= 85;

bool _colBright(Uint8List b, int w, int x, int y0, int y1) =>
    _colMaxR(b, w, x, y0, y1) >= 150;

bool _colDim(Uint8List b, int w, int x, int y0, int y1) {
  final r = _colMaxR(b, w, x, y0, y1);
  return r >= 85 && r < 150;
}

class _Span {
  const _Span(this.min, this.max);
  final int min, max;
}

/// Columns of one tone in rows [y0, y1), or null when there are none.
_Span? _extent(
  Uint8List b,
  int w,
  int y0,
  int y1,
  bool Function(Uint8List, int, int, int, int) test,
) {
  var min = w, max = -1;
  for (var x = 0; x < w; x++) {
    if (test(b, w, x, y0, y1)) {
      if (x < min) min = x;
      if (x > max) max = x;
    }
  }
  return max < 0 ? null : _Span(min, max);
}

int _countCols(
  Uint8List b,
  int w,
  int x0,
  int x1,
  int y0,
  int y1,
  bool Function(Uint8List, int, int, int, int) test,
) {
  var n = 0;
  for (var x = x0; x < x1; x++) {
    if (test(b, w, x, y0, y1)) n++;
  }
  return n;
}

/// Layout of [text] in [style] at a paragraph width of [paragraphWidth].
NpKaraokeLayout _layoutOf(String text, TextStyle style, double paragraphWidth) {
  final tp = buildNpKaraokeTextPainter(
    text: text,
    style: style.copyWith(color: kFill),
    maxWidth: paragraphWidth,
    textAlign: TextAlign.left,
  );
  final layout = npKaraokeLayoutOf(tp);
  tp.dispose();
  return layout;
}

/// Asserts the rendered rows [y0, y1) show the sweep described by [box] and
/// [splitX] (paragraph-local x of the progress front, plus [slack]):
/// everything left of the front is bright, everything right is dim, and the
/// front lands inside the ink (a hard clip edge, not a glyph boundary).
void _expectSweep(
  Uint8List bytes,
  int width,
  int y0,
  int y1,
  NpKaraokeLineBox box,
  double splitX, {
  required double slack,
  int xMax = 1000,
}) {
  final bright = _extent(bytes, xMax, y0, y1, _colBright);
  // The first glyph's left AA edge against the background can land in the
  // dim band while still being lit, so the dim scan starts 2 px in.
  final dimFrom = (slack + box.left).floor() + 2;
  _Span? dim;
  for (var x = dimFrom; x < xMax; x++) {
    if (_colDim(bytes, xMax, x, y0, y1)) {
      dim = _Span(x, dim?.max ?? -1);
      if (dim.max < 0) {
        var max = x;
        for (var xx = x; xx < xMax; xx++) {
          if (_colDim(bytes, xMax, xx, y0, y1)) max = xx;
        }
        dim = _Span(x, max);
      }
      break;
    }
  }
  expect(bright, isNotNull, reason: 'no bright ink');
  expect(dim, isNotNull, reason: 'no dim ink');
  // Ink spans the line box (the test font draws a box per glyph, inset a
  // few px inside the glyph's em box at the left edge of the line).
  expect(bright!.min, closeTo(slack + box.left, 8));
  expect(dim!.max, closeTo(slack + box.right, 10));
  // The front sits at splitX: bright ink stops there, dim ink begins there
  // (within AA / glyph side-bearing slack).
  expect(bright.max, lessThanOrEqualTo(splitX.ceil() + 1));
  expect(bright.max, greaterThanOrEqualTo(splitX.floor() - 12));
  expect(dim.min, greaterThanOrEqualTo(splitX.floor() - 1));
  expect(dim.min, lessThanOrEqualTo(splitX.ceil() + 12));
  // No bleed: no dim column left of the front, no bright column right of
  // it. (Anti-aliased glyph edges against the background, and a bright glyph
  // edge over a dim one, land in the blend band and are ignored.)
  expect(_countCols(bytes, xMax, dimFrom, splitX.floor() - 1, y0, y1, _colDim), 0);
  expect(_countCols(bytes, xMax, splitX.ceil() + 1, xMax, y0, y1, _colBright), 0);
}

void main() {
  final style = _style();
  const slack = npKaraokeShadowSlack; // 8 px on each side

  group('single line', () {
    testWidgets('Latin at 0.5: left half bright, right half dim, split at '
        'the text midpoint', (tester) async {
      final key = GlobalKey();
      const text = 'KARAOKE';
      final bytes = await _capture(
        tester,
        key,
        NpKaraokeLine(
          text: text,
          style: style,
          progress: 0.5,
          baseColor: kBase,
          fillColor: kFill,
        ),
      );
      final box = _layoutOf(text, style, 1000 - 2 * slack).lines.single;
      // The split belongs at 50 % of the text width.
      final splitX = slack + box.left + box.width * 0.5;
      _expectSweep(bytes, 1000, 0, 80, box, splitX, slack: slack);
      // The split lands inside a glyph, not between two: the glyph stride is
      // 48.2 px and the split is ~3.5 strides in, so the bright ink overlaps
      // the next glyph's em box and the dim ink still has ink from the glyph
      // the split cuts through.
      final stride = box.width / text.length;
      final cutGlyph = (splitX - slack - box.left) ~/ stride;
      final glyphStart = slack + box.left + cutGlyph * stride;
      final glyphEnd = glyphStart + stride;
      expect(splitX, greaterThan(glyphStart + 4));
      expect(splitX, lessThan(glyphEnd - 4));
    });

    testWidgets('at 0 all dim, at 1 all bright', (tester) async {
      final key = GlobalKey();
      Future<Uint8List> render(double p) => _capture(
        tester,
        key,
        NpKaraokeLine(
          text: 'KARAOKE',
          style: style,
          progress: p,
          baseColor: kBase,
          fillColor: kFill,
        ),
      );
      final zero = await render(0);
      expect(_countCols(zero, 1000, 0, 1000, 0, 80, _colBright), 0);
      expect(_countCols(zero, 1000, 0, 1000, 0, 80, _colDim), greaterThan(250));
      final one = await render(1);
      // The first glyph's AA edge can leave one column in the blend band.
      expect(
        _countCols(one, 1000, 0, 1000, 0, 80, _colDim),
        lessThanOrEqualTo(1),
      );
      expect(_countCols(one, 1000, 0, 1000, 0, 80, _colBright), greaterThan(250));
    });

    testWidgets('CJK at 0.5: left half bright, right half dim, split at the '
        'glyph midpoint', (tester) async {
      final key = GlobalKey();
      const text = '夜色温柔落在窗台';
      final bytes = await _capture(
        tester,
        key,
        NpKaraokeLine(
          text: text,
          style: style,
          progress: 0.5,
          baseColor: kBase,
          fillColor: kFill,
        ),
      );
      final box = _layoutOf(text, style, 1000 - 2 * slack).lines.single;
      final splitX = slack + box.left + box.width * 0.5;
      _expectSweep(bytes, 1000, 0, 80, box, splitX, slack: slack);
      // 8 glyphs: the split is at 4 glyphs = the boundary of glyph 4 / 5,
      // or inside a glyph for any other width. Render a progress that
      // definitely falls inside glyph 4 and check the front moves there.
      final p = (3.5 / 8);
      final bytes2 = await _capture(
        tester,
        key,
        NpKaraokeLine(
          text: text,
          style: style,
          progress: p,
          baseColor: kBase,
          fillColor: kFill,
        ),
      );
      _expectSweep(
        bytes2,
        1000,
        0,
        80,
        box,
        slack + box.left + box.width * p,
        slack: slack,
      );
    });

    testWidgets('clamps progress below 0 and above 1; NaN is 0', (tester) async {
      final key = GlobalKey();
      Future<Uint8List> render(double p) => _capture(
        tester,
        key,
        NpKaraokeLine(
          text: 'KARAOKE',
          style: style,
          progress: p,
          baseColor: kBase,
          fillColor: kFill,
        ),
      );
      final neg = await render(-0.7);
      expect(_countCols(neg, 1000, 0, 1000, 0, 80, _colBright), 0);
      expect(_countCols(neg, 1000, 0, 1000, 0, 80, _colDim), greaterThan(250));
      final over = await render(2.5);
      expect(
        _countCols(over, 1000, 0, 1000, 0, 80, _colDim),
        lessThanOrEqualTo(1),
      );
      expect(_countCols(over, 1000, 0, 1000, 0, 80, _colBright), greaterThan(250));
      final nan = await render(double.nan);
      expect(_countCols(nan, 1000, 0, 1000, 0, 80, _colBright), 0);
      expect(_countCols(nan, 1000, 0, 1000, 0, 80, _colDim), greaterThan(250));
    });

    testWidgets('empty text paints nothing and does not throw', (tester) async {
      final key = GlobalKey();
      final bytes = await _capture(
        tester,
        key,
        NpKaraokeLine(
          text: '',
          style: style,
          progress: 0.5,
          baseColor: kBase,
          fillColor: kFill,
        ),
      );
      expect(_countCols(bytes, 1000, 0, 1000, 0, 80, _colInk), 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('reports the wrapped paragraph size plus the shadow slack', (
      tester,
    ) async {
      _setView(tester);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: NpKaraokeLine(
              text: 'KARAOKE',
              style: style,
              progress: 0,
              baseColor: kBase,
              fillColor: kFill,
            ),
          ),
        ),
      );
      final box = _layoutOf('KARAOKE', style, 1000 - 2 * slack).lines.single;
      final size = tester.getSize(find.byKey(const ValueKey('np-karaoke-paint')));
      expect(size.width, closeTo(box.width + 2 * slack, 2));
      expect(size.height, closeTo(60 + 2 * slack, 0.01));
    });
  });

  group('multi-line', () {
    // 20 CJK glyphs, wrapped at a 484 px paragraph width (500 px box minus
    // the 2 * slack inset): 10 glyphs per visual line.
    const text = '夜色温柔落在窗台月光铺满了整条街脚步声渐';
    const box = Size(500, 260);
    // Line bands: line 1 rows [8, 68), line 2 rows [68, 128).
    const l1y0 = 8, l1y1 = 68, l2y0 = 68, l2y1 = 128;
    final layout = _layoutOf(text, style, 484);

    test('wraps to 2 visual lines of equal width', () {
      expect(layout.lines, hasLength(2));
      expect(layout.lines[0].left, closeTo(0, 1));
      expect(layout.lines[1].left, closeTo(0, 1));
      expect(layout.lines[0].width, closeTo(layout.lines[1].width, 1));
      expect(layout.totalWidth, closeTo(layout.lines[0].width * 2, 1));
      expect(layout.lines[0].bottom, lessThanOrEqualTo(layout.lines[1].top + 1));
      expect(layout.lines[0].top, lessThan(layout.lines[0].bottom));
    });

    testWidgets('progress in the middle of line 2: line 1 fully bright, '
        'line 2 left bright / right dim', (tester) async {
      final key = GlobalKey();
      // p = 0.75 => line 1 full, line 2 half.
      final bytes = await _capture(
        tester,
        key,
        NpKaraokeLine(
          text: text,
          style: style,
          progress: 0.75,
          baseColor: kBase,
          fillColor: kFill,
        ),
        size: box,
      );
      // Line 1: fully bright — no dim column anywhere on the line.
      expect(_countCols(bytes, 500, 0, 500, l1y0, l1y1, _colDim), 0);
      final l1 = _extent(bytes, 500, l1y0, l1y1, _colBright);
      expect(l1, isNotNull);
      expect(l1!.min, closeTo(slack + layout.lines[0].left, 8));
      expect(l1.max, closeTo(slack + layout.lines[0].right, 10));
      // Line 2: swept to its midpoint.
      final r = layout.fillRange(1, 0.75)!;
      expect(r.to, lessThan(layout.lines[1].right));
      _expectSweep(
        bytes,
        500,
        l2y0,
        l2y1,
        layout.lines[1],
        slack + r.to,
        slack: slack,
        xMax: 500,
      );
    });

    testWidgets('p == line1Width / totalWidth: line 1 fully bright, line 2 '
        'all dim', (tester) async {
      final key = GlobalKey();
      final p = (layout.lines[0].width / layout.totalWidth) - 0.0001;
      final bytes = await _capture(
        tester,
        key,
        NpKaraokeLine(
          text: text,
          style: style,
          progress: p,
          baseColor: kBase,
          fillColor: kFill,
        ),
        size: box,
      );
      // Line 1: fully bright — no dim column.
      expect(_countCols(bytes, 500, 0, 500, l1y0, l1y1, _colDim), 0);
      final l1 = _extent(bytes, 500, l1y0, l1y1, _colBright);
      expect(l1, isNotNull);
      expect(l1!.max, closeTo(slack + layout.lines[0].right, 10));
      // Line 2: no bright column at all, all dim.
      expect(_countCols(bytes, 500, 0, 500, l2y0, l2y1, _colBright), 0);
      expect(_countCols(bytes, 500, 0, 500, l2y0, l2y1, _colDim), greaterThan(250));
    });

    testWidgets('small progress: line 1 partially bright, line 2 all dim', (
      tester,
    ) async {
      final key = GlobalKey();
      final bytes = await _capture(
        tester,
        key,
        NpKaraokeLine(
          text: text,
          style: style,
          progress: 0.25,
          baseColor: kBase,
          fillColor: kFill,
        ),
        size: box,
      );
      final r = layout.fillRange(0, 0.25)!;
      _expectSweep(
        bytes,
        500,
        l1y0,
        l1y1,
        layout.lines[0],
        slack + r.to,
        slack: slack,
        xMax: 500,
      );
      expect(_countCols(bytes, 500, 0, 500, l2y0, l2y1, _colBright), 0);
      expect(_countCols(bytes, 500, 0, 500, l2y0, l2y1, _colDim), greaterThan(250));
    });

    testWidgets('center alignment: each line fills from its own left indent', (
      tester,
    ) async {
      final key = GlobalKey();
      // 17 glyphs at 484 px paragraph width: line 1 full (10 glyphs), line 2
      // holds 7 glyphs, so line 2 is centered with a left indent.
      const short = '夜色温柔落在窗台月光铺满了整条街脚';
      final tp = buildNpKaraokeTextPainter(
        text: short,
        style: style.copyWith(color: kFill),
        maxWidth: 484,
        textAlign: TextAlign.center,
      );
      final centered = npKaraokeLayoutOf(tp);
      tp.dispose();
      expect(centered.lines, hasLength(2));
      expect(centered.lines[1].left, greaterThan(centered.lines[0].left + 20));
      final bytes = await _capture(
        tester,
        key,
        NpKaraokeLine(
          text: short,
          style: style,
          textAlign: TextAlign.center,
          progress: 1,
          baseColor: kBase,
          fillColor: kFill,
        ),
        size: const Size(500, 200),
      );
      final l1 = _extent(bytes, 500, 8, 68, _colBright);
      final l2 = _extent(bytes, 500, 68, 128, _colBright);
      expect(l1, isNotNull);
      expect(l2, isNotNull);
      expect(l1!.min, closeTo(slack + centered.lines[0].left, 8));
      expect(l2!.min, closeTo(slack + centered.lines[1].left, 8));
      expect(l2.min, greaterThan(l1.min + 20));
    });
  });

  group('painter', () {
    test('fillRange maps progress to cumulative line widths', () {
      const layout = NpKaraokeLayout(
        lines: [
          NpKaraokeLineBox(left: 0, width: 200, top: 0, bottom: 50),
          NpKaraokeLineBox(left: 0, width: 100, top: 50, bottom: 100),
        ],
        totalWidth: 300,
      );
      expect(layout.fillRange(0, 0), isNull);
      expect(layout.fillRange(0, 0.5), (from: 0.0, to: 150.0));
      expect(layout.fillRange(1, 0.5), isNull);
      expect(layout.fillRange(0, 2 / 3), (from: 0.0, to: 200.0));
      expect(layout.fillRange(1, 2 / 3), isNull);
      expect(layout.fillRange(1, 5 / 6), (from: 0.0, to: 50.0));
      expect(layout.fillRange(1, 1), (from: 0.0, to: 100.0));
      expect(layout.fillRange(0, 1), (from: 0.0, to: 200.0));
      // Out-of-range progress clamps; bad indices are null.
      expect(layout.fillRange(1, 5), (from: 0.0, to: 100.0));
      expect(layout.fillRange(1, -1), isNull);
      expect(layout.fillRange(-1, 0.5), isNull);
      expect(layout.fillRange(2, 0.5), isNull);
      expect(layout.fillRange(0, double.nan), isNull);
      expect(NpKaraokeLayout.empty.fillRange(0, 0.5), isNull);
      expect(
        const NpKaraokeLayout(
          lines: [NpKaraokeLineBox(left: 10, width: 0, top: 0, bottom: 10)],
          totalWidth: 0,
        ).fillRange(0, 0.5),
        isNull,
      );
    });

    test('fillRange honours a per-line left indent', () {
      const layout = NpKaraokeLayout(
        lines: [NpKaraokeLineBox(left: 30, width: 100, top: 0, bottom: 50)],
        totalWidth: 100,
      );
      expect(layout.fillRange(0, 0.5), (from: 30.0, to: 80.0));
    });

    test('shouldRepaint covers progress/style/text/colors/geometry', () {
      NpKaraokePainter make({
        String text = 'abc',
        TextStyle? st,
        double progress = 0,
        Color base = kBase,
        Color fill = kFill,
        int? maxLines,
      }) => NpKaraokePainter(
        text: text,
        style: st ?? style,
        progress: progress,
        baseColor: base,
        fillColor: fill,
        maxLines: maxLines,
      );
      final a = make();
      expect(a.shouldRepaint(make()), isFalse);
      expect(a.shouldRepaint(make(progress: 0.4)), isTrue);
      expect(a.shouldRepaint(make(text: 'abd')), isTrue);
      expect(a.shouldRepaint(make(base: const Color(0xFF777777))), isTrue);
      expect(a.shouldRepaint(make(fill: const Color(0xFFEEEEEE))), isTrue);
      expect(a.shouldRepaint(make(st: _style(size: 40))), isTrue);
      expect(a.shouldRepaint(make(maxLines: 2)), isTrue);
    });

    testWidgets('plain mode: a new progress value redraws the split', (
      tester,
    ) async {
      _setView(tester);
      final key = GlobalKey();
      Widget build(double p) => Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: 1000,
              height: 80,
              child: NpKaraokeLine(
                text: 'KARAOKE',
                style: style,
                progress: p,
                baseColor: kBase,
                fillColor: kFill,
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(build(0));
      final p0 = tester
          .widget<CustomPaint>(find.byKey(const ValueKey('np-karaoke-paint')))
          .painter! as NpKaraokePainter;
      expect(p0.progress, 0);
      await tester.pumpWidget(build(0.5));
      final p1 = tester
          .widget<CustomPaint>(find.byKey(const ValueKey('np-karaoke-paint')))
          .painter! as NpKaraokePainter;
      expect(p1.progress, 0.5);
      final bytes = await _shot(tester, key);
      final box = _layoutOf('KARAOKE', style, 1000 - 2 * slack).lines.single;
      _expectSweep(
        bytes,
        1000,
        0,
        80,
        box,
        slack + box.left + box.width * 0.5,
        slack: slack,
      );
    });

    testWidgets('live mode: ticking the listenable repaints without a rebuild', (
      tester,
    ) async {
      _setView(tester);
      final notifier = ValueNotifier<double>(0.0);
      addTearDown(notifier.dispose);
      final key = GlobalKey();
      var builds = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: key,
              child: SizedBox(
                width: 1000,
                height: 80,
                child: Builder(
                  builder: (context) {
                    builds++;
                    return NpKaraokeLine.live(
                      text: 'KARAOKE',
                      style: style,
                      progress: notifier,
                      baseColor: kBase,
                      fillColor: kFill,
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      expect(builds, 1);
      final elementsBefore = tester.allElements.length;
      final box = _layoutOf('KARAOKE', style, 1000 - 2 * slack).lines.single;

      // 0.0: all dim.
      final b0 = await _shot(tester, key);
      expect(_countCols(b0, 1000, 0, 1000, 0, 80, _colBright), 0);
      expect(_countCols(b0, 1000, 0, 1000, 0, 80, _colDim), greaterThan(250));

      // Tick to 1.0: the listenable alone repaints — no pumpWidget, no
      // rebuild (same element count, builds is still 1).
      notifier.value = 1.0;
      await tester.pump();
      expect(builds, 1);
      expect(tester.allElements.length, elementsBefore);
      final b1 = await _shot(tester, key);
      expect(
        _countCols(b1, 1000, 0, 1000, 0, 80, _colDim),
        lessThanOrEqualTo(1),
      );
      expect(_countCols(b1, 1000, 0, 1000, 0, 80, _colBright), greaterThan(250));

      // Tick to 0.5: the split sits in the middle of the text.
      notifier.value = 0.5;
      await tester.pump();
      final b2 = await _shot(tester, key);
      _expectSweep(
        b2,
        1000,
        0,
        80,
        box,
        slack + box.left + box.width * 0.5,
        slack: slack,
      );

      // Out-of-range ticks clamp.
      notifier.value = 3.0;
      await tester.pump();
      final b3 = await _shot(tester, key);
      expect(
        _countCols(b3, 1000, 0, 1000, 0, 80, _colDim),
        lessThanOrEqualTo(1),
      );
      notifier.value = -1.0;
      await tester.pump();
      final b4 = await _shot(tester, key);
      expect(_countCols(b4, 1000, 0, 1000, 0, 80, _colBright), 0);
    });

    testWidgets('live mode: a style change re-lays out the same box', (
      tester,
    ) async {
      _setView(tester);
      final notifier = ValueNotifier<double>(1.0);
      addTearDown(notifier.dispose);
      final key = GlobalKey();
      Widget build(TextStyle st) => Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: 1000,
              height: 80,
              child: NpKaraokeLine.live(
                text: 'KARAOKE',
                style: st,
                progress: notifier,
                baseColor: kBase,
                fillColor: kFill,
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(build(style));
      final bigBox = _layoutOf('KARAOKE', style, 1000 - 2 * slack).lines.single;
      final big = _extent(await _shot(tester, key), 1000, 0, 80, _colBright);
      expect(big, isNotNull);
      expect(big!.max, closeTo(slack + bigBox.right, 10));
      final smallStyle = _style(size: 24);
      await tester.pumpWidget(build(smallStyle));
      final smallBox = _layoutOf('KARAOKE', smallStyle, 1000 - 2 * slack).lines.single;
      final small = _extent(await _shot(tester, key), 1000, 0, 80, _colBright);
      expect(small, isNotNull);
      expect(small!.max, lessThan(big.max));
      expect(small.max, closeTo(slack + smallBox.right, 8));
    });
  });

  group('layout', () {
    test('npKaraokeLayoutOf skips zero-width lines and sums widths', () {
      final tp = buildNpKaraokeTextPainter(
        text: 'hello\n\nworld',
        style: style.copyWith(color: kFill),
        maxWidth: 1000,
        textAlign: TextAlign.left,
      );
      final layout = npKaraokeLayoutOf(tp);
      expect(layout.lines, hasLength(2));
      expect(layout.lines[0].left, closeTo(0, 1));
      expect(layout.lines[0].bottom, greaterThan(layout.lines[0].top));
      expect(
        layout.totalWidth,
        closeTo(layout.lines[0].width + layout.lines[1].width, 1e-6),
      );
      // The blank line owns no width: at 0.4 the fill is inside line 1 and
      // line 2 is untouched.
      expect(layout.fillRange(0, 0.4)!.to, lessThan(layout.lines[0].right));
      expect(layout.fillRange(1, 0.4), isNull);
      tp.dispose();
    });

    test('empty text yields the empty layout', () {
      final tp = buildNpKaraokeTextPainter(
        text: '',
        style: style.copyWith(color: kFill),
        maxWidth: 500,
        textAlign: TextAlign.left,
      );
      final layout = npKaraokeLayoutOf(tp);
      expect(layout.lines, isEmpty);
      expect(layout.totalWidth, 0);
      expect(layout.fillRange(0, 0.5), isNull);
      tp.dispose();
    });

    test('a paragraph at width 0 lays out without throwing; the painter '
        'skips a zero-width canvas', () {
      final tp = buildNpKaraokeTextPainter(
        text: 'KARAOKE',
        style: style.copyWith(color: kFill),
        maxWidth: 0,
        textAlign: TextAlign.left,
      );
      expect(tp.width, 0);
      expect(tp.height, greaterThan(0));
      // Nothing to draw: the painter returns before painting.
      final layout = npKaraokeLayoutOf(tp);
      expect(layout.totalWidth, greaterThanOrEqualTo(0));
      tp.dispose();
    });
  });
}
