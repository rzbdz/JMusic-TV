// TV Now Playing lyrics viewport (am_atv-style): focal anchor, wrapped rows,
// stepwise blur/dim by distance, pick backdrop + marker, staggered scroll,
// active emphasis, fade mask.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/theme.dart' show CjkText;
import 'package:yesplaymusic/tv/np/np_lyrics.dart';

const _zh = [
  NpLyricRow(main: '夜色温柔地落在窗台', sub: 'The night falls softly on the sill', startMs: 0),
  NpLyricRow(main: '风把旧信吹开', sub: 'The wind opens the old letters', startMs: 4000),
  NpLyricRow(main: '我在灯下等一场雨', sub: 'I wait for rain under the lamp', startMs: 8000),
  NpLyricRow(main: '等你说晚安', sub: 'Waiting for you to say good night', startMs: 12000),
  NpLyricRow(main: '月光铺满了整条街', sub: 'Moonlight floods the whole street', startMs: 16000),
  NpLyricRow(main: '脚步声渐渐走远', sub: 'Footsteps slowly fade away', startMs: 20000),
  NpLyricRow(main: '时间停在那一刻', sub: 'Time stops at that moment', startMs: 24000),
  NpLyricRow(main: '我们都没有回头', sub: 'Neither of us looked back', startMs: 28000),
  NpLyricRow(main: '故事写到了最后一页', sub: 'The story reaches its last page', startMs: 32000),
  NpLyricRow(main: '合上了就别再翻开', sub: 'Close it and do not open it again', startMs: 36000),
  NpLyricRow(main: '明天会有新的光', sub: 'Tomorrow brings new light', startMs: 40000),
  NpLyricRow(main: '照进每一个清晨', sub: 'Shining into every morning', startMs: 44000),
];

const _en = [
  NpLyricRow(main: 'City lights are fading out', startMs: 0),
  NpLyricRow(main: 'I can hear the quiet now', startMs: 4000),
  NpLyricRow(main: 'Every street remembers you', startMs: 8000),
  NpLyricRow(main: 'Every window holds the truth', startMs: 12000),
  NpLyricRow(main: 'Take me back to where we started', startMs: 16000),
  NpLyricRow(main: 'Before the summer left us guarded', startMs: 20000),
  NpLyricRow(main: 'I will meet you in the morning', startMs: 24000),
  NpLyricRow(main: 'When the sky is bright and burning', startMs: 28000),
  NpLyricRow(main: 'Hold on, hold on', startMs: 32000),
  NpLyricRow(main: 'We are almost home', startMs: 36000),
  NpLyricRow(main: 'We are almost home', startMs: 40000),
  NpLyricRow(main: 'We are almost home', startMs: 44000),
];

const _viewKey = ValueKey('np-lyrics');
const _fadeKey = ValueKey('np-lyrics-fade');
const _pickedKey = ValueKey('np-lyrics-picked');
const _activeKey = ValueKey('np-lyrics-active');
const _markerKey = ValueKey('tv-np-lyric-sel');

Widget _app({
  required List<NpLyricRow> rows,
  required int singing,
  int? picked,
  bool controlsShown = false,
}) {
  return Directionality(
    textDirection: TextDirection.ltr,
    child: MediaQuery(
      data: const MediaQueryData(size: Size(1280, 720)),
      child: DefaultTextStyle(
        style: const TextStyle(color: Color(0xFFFFFFFF)),
        child: ColoredBox(
          color: const Color(0xFF000000),
          child: Stack(
            children: [
              Positioned(
                left: 550,
                top: 0,
                width: 680,
                height: 720,
                child: NpLyricsView(
                  rows: rows,
                  singing: singing,
                  picked: picked,
                  controlsShown: controlsShown,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

void _setView(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 720);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<void> _start(
  WidgetTester tester, {
  required List<NpLyricRow> rows,
  required int singing,
  int? picked,
  bool controlsShown = false,
}) async {
  _setView(tester);
  await tester.pumpWidget(_app(
    rows: rows,
    singing: singing,
    picked: picked,
    controlsShown: controlsShown,
  ));
  await tester.pumpAndSettle();
}

double _rowTop(WidgetTester tester, int i) =>
    tester.getTopLeft(find.byKey(ValueKey('np-lyric-$i'))).dy;

double _rowHeight(WidgetTester tester, int i) =>
    tester.getSize(find.byKey(ValueKey('np-lyric-$i'))).height;

List<CjkText> _rowTexts(WidgetTester tester, int i) => tester
    .widgetList<CjkText>(find.descendant(
      of: find.byKey(ValueKey('np-lyric-$i')),
      matching: find.byType(CjkText),
    ))
    .toList();

TextStyle _mainStyle(WidgetTester tester, int i) => _rowTexts(tester, i).first.style!;
TextStyle _subStyle(WidgetTester tester, int i) => _rowTexts(tester, i)[1].style!;

double _progress(double top, double from, double to) => (top - from) / (to - from);

void main() {
  testWidgets('empty rows render a shrink box', (tester) async {
    _setView(tester);
    await tester.pumpWidget(_app(rows: const [], singing: 0));
    await tester.pump();
    final sb = tester.widget<SizedBox>(find.byKey(_viewKey));
    expect(sb.width, 0);
    expect(sb.height, 0);
    expect(find.byType(CjkText), findsNothing);
    expect(find.byKey(_activeKey), findsNothing);
  });

  testWidgets('active row sits at 26% of the view height', (tester) async {
    await _start(tester, rows: _zh, singing: 3);
    final viewTop = tester.getTopLeft(find.byKey(_viewKey)).dy;
    final activeTop = tester.getTopLeft(find.byKey(_activeKey)).dy;
    expect(activeTop - viewTop, closeTo(720 * 0.26, 2.0));
    // Active text is the big style, w800, bright.
    final st = _mainStyle(tester, 3);
    expect(st.fontSize, closeTo((720 * 0.070).clamp(38, 60), 0.01));
    expect(st.fontWeight, FontWeight.w800);
    expect(st.color!.a, closeTo(0.96, 0.01));
    // Anchor = row 0 before the first timestamp.
    await tester.pumpWidget(_app(rows: _zh, singing: -1));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byKey(_activeKey)).dy - viewTop,
      closeTo(720 * 0.26, 2.0),
    );
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('np-lyric-0'))).dy - viewTop,
      closeTo(720 * 0.26, 2.0),
    );
  });

  testWidgets('rows above and below exist and are dimmer by distance', (tester) async {
    await _start(tester, rows: _zh, singing: 4);
    expect(find.byKey(const ValueKey('np-lyric-3')), findsOneWidget);
    expect(find.byKey(const ValueKey('np-lyric-5')), findsOneWidget);
    final a4 = _mainStyle(tester, 4).color!.a;
    final a3 = _mainStyle(tester, 3).color!.a;
    final a2 = _mainStyle(tester, 2).color!.a;
    final a5 = _mainStyle(tester, 5).color!.a;
    final a6 = _mainStyle(tester, 6).color!.a;
    final a7 = _mainStyle(tester, 7).color!.a;
    expect(a4, closeTo(0.96, 0.01));
    expect(a3, closeTo(0.42, 0.01));
    expect(a5, closeTo(0.42, 0.01));
    expect(a2, closeTo(0.34, 0.01));
    expect(a6, closeTo(0.34, 0.01));
    expect(a7, closeTo(0.28, 0.01));
    expect(a4 > a3 && a3 > a2 && a2 > a7, isTrue);
    expect(a5 > a6 && a6 > a7, isTrue);
    // Rows further away keep fading (distance 3 above the anchor is still on
    // screen; row 0 at distance 4 is outside the build window).
    expect(_mainStyle(tester, 1).color!.a, closeTo(0.28, 0.01));
    expect(npLyricRowAlpha(4), closeTo(0.25, 1e-9));
    expect(npLyricRowAlpha(8), lessThan(npLyricRowAlpha(4)));
    // Neighbour style: smaller, w700.
    final n = _mainStyle(tester, 5);
    expect(n.fontSize, closeTo(50.4 * 0.64, 0.05));
    expect(n.fontWeight, FontWeight.w700);
    // Translations: active sub .70, neighbour sub .40 → dimmer further out.
    final s4 = _subStyle(tester, 4);
    final s5 = _subStyle(tester, 5);
    final s6 = _subStyle(tester, 6);
    expect(s4.fontSize, closeTo(50.4 * 0.62, 0.05));
    expect(s4.color!.a, closeTo(0.70, 0.01));
    expect(s5.color!.a, closeTo(0.40, 0.01));
    expect(s6.color!.a, closeTo(0.40 * 0.34 / 0.42, 0.02));
    expect(s5.fontSize, closeTo(50.4 * 0.64 * 0.70, 0.05));
    expect(s4.color!.a > s5.color!.a && s5.color!.a > s6.color!.a, isTrue);
  });

  testWidgets('non-current rows are blurred, active is crisp, sigma steps by distance', (tester) async {
    await _start(tester, rows: _zh, singing: 4);
    // Active row: no ImageFiltered anywhere inside it.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('np-lyric-4')),
        matching: find.byType(ImageFiltered),
      ),
      findsNothing,
    );
    for (final i in [1, 2, 3, 5, 6, 7, 9]) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey('np-lyric-$i')),
          matching: find.byType(ImageFiltered),
        ),
        findsOneWidget,
        reason: 'row $i should be blurred',
      );
    }
    final active = NpLyricsView.activeMainSizeFor(720);
    final neighbour = active * NpLyricsView.neighbourScale;
    final base = neighbour * 0.03;
    expect(npLyricBlurSigma(0, neighbour), 0);
    expect(npLyricBlurSigma(1, neighbour), greaterThanOrEqualTo(base - 1e-9));
    expect(npLyricBlurSigma(2, neighbour), greaterThan(npLyricBlurSigma(1, neighbour)));
    expect(npLyricBlurSigma(3, neighbour), greaterThan(npLyricBlurSigma(2, neighbour)));
    expect(npLyricBlurSigma(4, neighbour), greaterThan(npLyricBlurSigma(3, neighbour)));
    expect(npLyricBlurSigma(5, neighbour), greaterThanOrEqualTo(npLyricBlurSigma(4, neighbour)));
    // Monotonic non-decreasing with distance, capped at 3 px.
    var prev = 0.0;
    for (var d = 1; d <= 12; d++) {
      final s = npLyricBlurSigma(d, neighbour);
      expect(s, greaterThanOrEqualTo(prev - 1e-9));
      expect(s, lessThanOrEqualTo(3.0));
      prev = s;
    }
    expect(npLyricBlurSigma(2, neighbour), closeTo(base * 1.7, 1e-6));
    expect(npLyricBlurSigma(3, neighbour), closeTo(base * 2.4, 1e-6));
    expect(npLyricBlurSigma(9, neighbour), closeTo(base * 3, 1e-6));
    // Hard cap at 3 px for huge sizes.
    expect(npLyricBlurSigma(4, 80.0), 3.0);
  });

  testWidgets('picked row: backdrop, marker, anchor, crisp; singing keeps big style', (tester) async {
    await _start(tester, rows: _zh, singing: 4, picked: 6);
    final viewTop = tester.getTopLeft(find.byKey(_viewKey)).dy;
    // Backdrop + marker exist.
    expect(find.byKey(_pickedKey), findsOneWidget);
    expect(find.byKey(_markerKey), findsOneWidget);
    // Picked row is the anchor (top at the focal line).
    final pickedTop = _rowTop(tester, 6);
    expect(pickedTop - viewTop, closeTo(720 * 0.26, 2.0));
    expect(
      tester.getTopLeft(find.byKey(_activeKey)).dy - viewTop,
      closeTo(720 * 0.26, 2.0),
    );
    // Backdrop sits behind the picked row with ±8 px vertical padding.
    final rect = tester.getRect(find.byKey(_pickedKey));
    final h = _rowHeight(tester, 6);
    expect(rect.top, closeTo(pickedTop - 8, 0.5));
    expect(rect.bottom, closeTo(pickedTop + h + 8, 0.5));
    expect(rect.width, closeTo(680, 0.5));
    // Picked row is crisp and bright.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('np-lyric-6')),
        matching: find.byType(ImageFiltered),
      ),
      findsNothing,
    );
    final pickedStyle = _mainStyle(tester, 6);
    expect(pickedStyle.color!.a, closeTo(0.96, 0.01));
    expect(pickedStyle.fontSize, closeTo(NpLyricsView.activeMainSizeFor(720), 0.01));
    // Marker is inside the picked row (accent bar).
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('np-lyric-6')),
        matching: find.byKey(_markerKey),
      ),
      findsOneWidget,
    );
    // Neighbours of the picked row are still blurred.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('np-lyric-7')),
        matching: find.byType(ImageFiltered),
      ),
      findsOneWidget,
    );
    // The singing line (4) keeps its big style and stays crisp.
    final singStyle = _mainStyle(tester, 4);
    expect(singStyle.fontSize, closeTo(NpLyricsView.activeMainSizeFor(720), 0.01));
    expect(singStyle.color!.a, closeTo(0.96, 0.01));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('np-lyric-4')),
        matching: find.byType(ImageFiltered),
      ),
      findsNothing,
    );
  });

  testWidgets('singing change scrolls 750 ms with per-row stagger', (tester) async {
    await _start(tester, rows: _zh, singing: 2);
    final viewTop = tester.getTopLeft(find.byKey(_viewKey)).dy;
    final old0 = _rowTop(tester, 0);
    final old3 = _rowTop(tester, 3);
    final old6 = _rowTop(tester, 6);

    await tester.pumpWidget(_app(rows: _zh, singing: 3));
    await tester.pump(const Duration(milliseconds: 300));
    final mid0 = _rowTop(tester, 0);
    final mid3 = _rowTop(tester, 3);
    final mid6 = _rowTop(tester, 6);

    await tester.pump(const Duration(milliseconds: 800));
    final fin0 = _rowTop(tester, 0);
    final fin3 = _rowTop(tester, 3);
    final fin6 = _rowTop(tester, 6);

    // Settled: new anchor at focal line.
    expect(fin3 - viewTop, closeTo(720 * 0.26, 2.0));
    // Partway at 300 ms (row 0 starts immediately, 750 ms curve).
    final p0mid = _progress(mid0, old0, fin0);
    expect(p0mid, greaterThan(0.2));
    expect(p0mid, lessThan(0.95));
    final p3mid = _progress(mid3, old3, fin3);
    expect(p3mid, greaterThan(0.2));
    expect(p3mid, lessThan(0.95));
    // Row +3 (delay 114 ms) lags row 0.
    final p6mid = _progress(mid6, old6, fin6);
    expect(p6mid, greaterThan(0.0));
    expect(p6mid, lessThan(p0mid - 0.05));
    expect(NpLyricsView.staggerDelayMs(3), 114);
    expect(NpLyricsView.staggerDelayMs(2), 65);
    expect(NpLyricsView.staggerDelayMs(5), 163);
    // Settled after 750 ms: no motion, exact final positions.
    await tester.pump(const Duration(milliseconds: 800));
    expect(_rowTop(tester, 0), closeTo(fin0, 0.01));
    expect(_rowTop(tester, 3), closeTo(fin3, 0.01));
    expect(_rowTop(tester, 6), closeTo(fin6, 0.01));
  });

  testWidgets('row above the new anchor starts immediately (no stagger)', (tester) async {
    await _start(tester, rows: _en, singing: 2);
    final old1 = _rowTop(tester, 1);
    final old7 = _rowTop(tester, 7);
    await tester.pumpWidget(_app(rows: _en, singing: 3));
    await tester.pump(const Duration(milliseconds: 300));
    final mid1 = _rowTop(tester, 1);
    final mid7 = _rowTop(tester, 7);
    await tester.pump(const Duration(milliseconds: 800));
    final fin1 = _rowTop(tester, 1);
    final fin7 = _rowTop(tester, 7);
    final p1 = _progress(mid1, old1, fin1);
    final p7 = _progress(mid7, old7, fin7); // row +4 → delay 146
    expect(p1, greaterThan(0.2));
    expect(p7, lessThan(p1 - 0.05));
  });

  testWidgets('big jump (> 2 lines) snaps instantly', (tester) async {
    await _start(tester, rows: _zh, singing: 1);
    await tester.pumpWidget(_app(rows: _zh, singing: 6));
    await tester.pump();
    final viewTop = tester.getTopLeft(find.byKey(_viewKey)).dy;
    final top6 = _rowTop(tester, 6);
    final top8 = _rowTop(tester, 8);
    final top3 = _rowTop(tester, 3);
    expect(top6 - viewTop, closeTo(720 * 0.26, 2.0));
    // No motion at all afterwards.
    await tester.pump(const Duration(milliseconds: 300));
    expect(_rowTop(tester, 6), closeTo(top6, 0.01));
    expect(_rowTop(tester, 8), closeTo(top8, 0.01));
    expect(_rowTop(tester, 3), closeTo(top3, 0.01));
    // Rows below the new anchor are placed by measured height + gap.
    final h6 = _rowHeight(tester, 6);
    final top7 = _rowTop(tester, 7);
    expect(top7 - (top6 + h6 + 24), closeTo(0, 0.6));
    expect(top8, greaterThan(top7));
  });

  testWidgets('pick change animates over 240 ms without stagger', (tester) async {
    await _start(tester, rows: _zh, singing: 2);
    final viewTop = tester.getTopLeft(find.byKey(_viewKey)).dy;
    final old4 = _rowTop(tester, 4);
    final old6 = _rowTop(tester, 6);

    await tester.pumpWidget(_app(rows: _zh, singing: 2, picked: 4));
    await tester.pump(const Duration(milliseconds: 120));
    final mid4 = _rowTop(tester, 4);
    final mid6 = _rowTop(tester, 6);
    await tester.pump(const Duration(milliseconds: 150));
    final fin4 = _rowTop(tester, 4);
    final fin6 = _rowTop(tester, 6);

    expect(fin4 - viewTop, closeTo(720 * 0.26, 2.0));
    // 240 ms tween: at 120 ms it is partway (not settled yet).
    final p4 = _progress(mid4, old4, fin4);
    expect(p4, greaterThan(0.2));
    expect(p4, lessThan(0.99));
    // No stagger: row below moves with the same progress as the picked row.
    final p6 = _progress(mid6, old6, fin6);
    expect(p6, closeTo(p4, 0.015));
    // Settled by 270 ms.
    expect(_rowTop(tester, 4), closeTo(fin4, 0.01));
    expect(_rowTop(tester, 6), closeTo(fin6, 0.01));
    // Picked row is the anchor and shows the backdrop.
    expect(find.byKey(_pickedKey), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(_activeKey)).dy - viewTop,
      closeTo(720 * 0.26, 2.0),
    );
  });

  testWidgets('fade mask stops reflect controlsShown (24% vs 14%, 420 ms)', (tester) async {
    await _start(tester, rows: _zh, singing: 2, controlsShown: false);
    NpLyricsFadeMask mask() => tester.widget<NpLyricsFadeMask>(find.byKey(_fadeKey));
    expect(mask().stops[0], 0.0);
    expect(mask().stops[1], 0.09);
    expect(mask().stops[2], closeTo(0.86, 1e-9));
    expect(mask().stops[3], 1.0);
    expect(find.descendant(of: find.byKey(_fadeKey), matching: find.byType(ShaderMask)),
        findsOneWidget);
    final shader = tester.widget<ShaderMask>(
      find.descendant(of: find.byKey(_fadeKey), matching: find.byType(ShaderMask)),
    );
    expect(shader.blendMode, BlendMode.dstIn);

    await tester.pumpWidget(_app(rows: _zh, singing: 2, controlsShown: true));
    await tester.pump(const Duration(milliseconds: 210));
    final mid = mask().stops[2];
    expect(mid, lessThan(0.86));
    expect(mid, greaterThan(0.76));
    await tester.pump(const Duration(milliseconds: 300));
    expect(mask().stops[2], closeTo(0.76, 1e-6));
    // Node is actually built as a ShaderMask.
    expect(find.byType(ShaderMask), findsOneWidget);

    await tester.pumpWidget(_app(rows: _zh, singing: 2, controlsShown: false));
    await tester.pump(const Duration(milliseconds: 500));
    expect(mask().stops[2], closeTo(0.86, 1e-6));
  });

  testWidgets('long rows wrap to multiple lines (no ellipsis until 4 lines)', (tester) async {
    final longZh = '这是一句很长很长的歌词用来测试自动换行效果的句子' * 3;
    const short = [
      NpLyricRow(main: '短句', sub: 'short', startMs: 0),
      NpLyricRow(main: '短句', sub: 'short', startMs: 4000),
    ];
    await _start(tester, rows: short, singing: 0);
    final shortH = _rowHeight(tester, 0);
    final gapShort = _rowTop(tester, 1) - (_rowTop(tester, 0) + shortH);

    final wrapped = [
      NpLyricRow(main: longZh, sub: 'a long translated line that also wraps around the row width for good measure', startMs: 0),
      const NpLyricRow(main: '短句', sub: 'short', startMs: 4000),
    ];
    await tester.pumpWidget(_app(rows: wrapped, singing: 0));
    await tester.pumpAndSettle();
    final longH = _rowHeight(tester, 0);
    // Clearly more than one line of the active size.
    final active = NpLyricsView.activeMainSizeFor(720);
    expect(longH, greaterThan(active * 1.24 * 2.5));
    final main = _rowTexts(tester, 0).first;
    expect(main.maxLines, 4);
    expect(main.overflow, TextOverflow.ellipsis);
    expect(main.softWrap, isNot(false));
    // The next row sits below the wrapped height + row gap.
    final gapLong = _rowTop(tester, 1) - (_rowTop(tester, 0) + longH);
    expect(gapLong, closeTo(gapShort, 0.6));
    // Active top is still at the focal line; gap ≈ 24 px at 720.
    final viewTop = tester.getTopLeft(find.byKey(_viewKey)).dy;
    expect(_rowTop(tester, 0) - viewTop, closeTo(720 * 0.26, 2.0));
    expect(gapShort, closeTo(24, 0.6));
    // Neighbour rows also wrap when long.
    final wrapped2 = [
      const NpLyricRow(main: '短句', sub: 'short', startMs: 0),
      NpLyricRow(main: longZh, startMs: 4000),
    ];
    await tester.pumpWidget(_app(rows: wrapped2, singing: 0));
    await tester.pumpAndSettle();
    final n = _mainStyle(tester, 1).fontSize!;
    expect(_rowHeight(tester, 1), greaterThan(n * 1.24 * 2.5));
  });

  testWidgets('animations keep their real duration when the TV disables animations',
      (tester) async {
    await _start(tester, rows: _zh, singing: 2);
    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    final old0 = _rowTop(tester, 0);
    await tester.pumpWidget(_app(rows: _zh, singing: 3));
    await tester.pump(const Duration(milliseconds: 300));
    final mid0 = _rowTop(tester, 0);
    await tester.pump(const Duration(milliseconds: 800));
    final fin0 = _rowTop(tester, 0);
    final p = _progress(mid0, old0, fin0);
    expect(p, greaterThan(0.2));
    expect(p, lessThan(0.95));
    // Fade also runs its real 420 ms.
    await tester.pumpWidget(_app(rows: _zh, singing: 3, controlsShown: true));
    await tester.pump(const Duration(milliseconds: 210));
    final m = tester.widget<NpLyricsFadeMask>(find.byKey(_fadeKey)).stops[2];
    expect(m, greaterThan(0.76));
    expect(m, lessThan(0.86));
  });
}
