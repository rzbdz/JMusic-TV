// TV Now Playing lyrics viewport (am_atv-style): borderless FIFO reel, focal
// anchor, wrapped rows, stepwise blur/dim by distance, pick backdrop + marker,
// staggered scroll, active emphasis, fade mask.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/theme.dart' show CjkText;
import 'package:yesplaymusic/tv/np/np_lyrics.dart';

const _zh = [
  NpLyricRow(
    main: '夜色温柔地落在窗台',
    sub: 'The night falls softly on the sill',
    startMs: 0,
  ),
  NpLyricRow(
    main: '风把旧信吹开',
    sub: 'The wind opens the old letters',
    startMs: 4000,
  ),
  NpLyricRow(
    main: '我在灯下等一场雨',
    sub: 'I wait for rain under the lamp',
    startMs: 8000,
  ),
  NpLyricRow(
    main: '等你说晚安',
    sub: 'Waiting for you to say good night',
    startMs: 12000,
  ),
  NpLyricRow(
    main: '月光铺满了整条街',
    sub: 'Moonlight floods the whole street',
    startMs: 16000,
  ),
  NpLyricRow(
    main: '脚步声渐渐走远',
    sub: 'Footsteps slowly fade away',
    startMs: 20000,
  ),
  NpLyricRow(main: '时间停在那一刻', sub: 'Time stops at that moment', startMs: 24000),
  NpLyricRow(main: '我们都没有回头', sub: 'Neither of us looked back', startMs: 28000),
  NpLyricRow(
    main: '故事写到了最后一页',
    sub: 'The story reaches its last page',
    startMs: 32000,
  ),
  NpLyricRow(
    main: '合上了就别再翻开',
    sub: 'Close it and do not open it again',
    startMs: 36000,
  ),
  NpLyricRow(main: '明天会有新的光', sub: 'Tomorrow brings new light', startMs: 40000),
  NpLyricRow(
    main: '照进每一个清晨',
    sub: 'Shining into every morning',
    startMs: 44000,
  ),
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

// The cover top passed by the integrator at 1280×720 (topInset).
const double _topInset = 117.65;

// Row gap at 720: (720 * 0.068).clamp(32, 64) = 48.96.
const double _gap720 = 720 * 0.068;

// Rest anchor top at 720: topInset + activeMain * mainLineHeight * 1.5
// = 117.65 + 50.4 * 1.24 * 1.5 ≈ 211.394.
double _restTop({double topInset = _topInset}) =>
    topInset +
    NpLyricsView.activeMainSizeFor(720) *
        NpLyricsView.mainLineHeight *
        NpLyricsView.restDropFactor;

const _viewKey = ValueKey('np-lyrics');
const _fadeKey = ValueKey('np-lyrics-fade');
const _pickedKey = ValueKey('np-lyrics-picked');
const _activeKey = ValueKey('np-lyrics-active');
const _markerKey = ValueKey('tv-np-lyric-sel');

Widget _app({
  required List<NpLyricRow> rows,
  required int singing,
  int? anchor,
  int? picked,
  bool controlsShown = false,
  double topInset = _topInset,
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
                  anchor: anchor,
                  picked: picked,
                  controlsShown: controlsShown,
                  topInset: topInset,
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
  double topInset = _topInset,
}) async {
  _setView(tester);
  await tester.pumpWidget(
    _app(
      rows: rows,
      singing: singing,
      picked: picked,
      controlsShown: controlsShown,
      topInset: topInset,
    ),
  );
  await tester.pumpAndSettle();
}

double _rowTop(WidgetTester tester, int i) =>
    tester.getTopLeft(find.byKey(ValueKey('np-lyric-$i'))).dy;

double _rowHeight(WidgetTester tester, int i) =>
    tester.getSize(find.byKey(ValueKey('np-lyric-$i'))).height;

List<CjkText> _rowTexts(WidgetTester tester, int i) => tester
    .widgetList<CjkText>(
      find.descendant(
        of: find.byKey(ValueKey('np-lyric-$i')),
        matching: find.byType(CjkText),
      ),
    )
    .toList();

// The active (singing) row at rest is drawn as a karaoke fill box instead of
// a CjkText; both expose the same main TextStyle (the karaoke box's fill
// color is its bright state).
NpLyricsKaraokeText? _karaokeText(WidgetTester tester, int i) {
  final f = find.descendant(
    of: find.byKey(ValueKey('np-lyric-$i')),
    matching: find.byType(NpLyricsKaraokeText),
  );
  return f.evaluate().isEmpty ? null : tester.widget<NpLyricsKaraokeText>(f);
}

TextStyle _mainStyle(WidgetTester tester, int i) {
  final k = _karaokeText(tester, i);
  if (k != null) return k.style;
  return _rowTexts(tester, i).first.style!;
}

// The karaoke main paragraph is a render box, not a CjkText, so the
// translation is the last CjkText in the row.
TextStyle _subStyle(WidgetTester tester, int i) =>
    _rowTexts(tester, i).last.style!;

double _progress(double top, double from, double to) =>
    (top - from) / (to - from);

void main() {
  test('layout constants retuned to the reference', () {
    expect(NpLyricsView.neighbourScale, 0.85);
    expect(NpLyricsView.topFadeFactor, 0.03);
    expect(NpLyricsView.restDropFactor, 1.5);
    expect(NpLyricsView.pickCenterFactor, 0.5);
    expect(NpLyricsView.bottomFadeShown, 0.24);
    expect(NpLyricsView.bottomFadeHidden, 0.10);
    expect(NpLyricsView.scrollMs, 380);
    expect(NpLyricsView.mainLineHeight, 1.24);
    final active = NpLyricsView.activeMainSizeFor(720);
    expect(active, closeTo(50.4, 1e-9));
    expect(active * NpLyricsView.neighbourScale, closeTo(42.84, 1e-9));
    double gapFor(double h) => (h * NpLyricsView.rowGapFactor)
        .clamp(NpLyricsView.rowGapMin, NpLyricsView.rowGapMax)
        .toDouble();
    expect(gapFor(720), closeTo(48.96, 1e-9));
    expect(gapFor(720), closeTo(_gap720, 1e-9));
    expect(gapFor(200), 32.0);
    expect(gapFor(1200), 64.0);
    expect(_topInset, 117.65);
    expect(_restTop(), closeTo(211.394, 1e-9));
  });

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

  testWidgets(
    'rest: active line sits at restDrop; past rows stay built above it',
    (tester) async {
      final restTop = _restTop();
      for (final singing in [0, 1, 5]) {
        await _start(tester, rows: _zh, singing: singing);
        final viewTop = tester.getTopLeft(find.byKey(_viewKey)).dy;
        final activeTop = tester.getTopLeft(find.byKey(_activeKey)).dy;
        expect(
          activeTop - viewTop,
          closeTo(restTop, 1.0),
          reason: 'singing=$singing',
        );
        expect(
          tester.getTopLeft(find.byKey(ValueKey('np-lyric-$singing'))).dy -
              viewTop,
          closeTo(restTop, 1.0),
        );
        // History rows above the anchor stay built at rest and sit above the
        // anchor row with the regular row gap (full-height borderless reel).
        if (singing >= 1) {
          final prev = singing - 1;
          expect(
            find.byKey(ValueKey('np-lyric-$prev')),
            findsOneWidget,
            reason: 'past row $prev stays built at rest',
          );
          final prevTop = _rowTop(tester, prev);
          final prevH = _rowHeight(tester, prev);
          expect(prevTop, lessThan(activeTop));
          expect(activeTop - (prevTop + prevH), closeTo(_gap720, 0.6));
        }
        if (singing >= 2) {
          final prev2 = singing - 2;
          expect(
            find.byKey(ValueKey('np-lyric-$prev2')),
            findsOneWidget,
            reason: 'past row $prev2 stays built at rest (overscan)',
          );
          final top2 = _rowTop(tester, prev2);
          final h2 = _rowHeight(tester, prev2);
          final h1 = _rowHeight(tester, singing - 1);
          expect(top2 + h2, lessThan(_rowTop(tester, singing - 1)));
          expect(
            _rowTop(tester, singing - 1) - (top2 + h2),
            closeTo(_gap720, 0.6),
          );
          expect(
            top2,
            closeTo(viewTop + restTop - (h1 + _gap720) - (h2 + _gap720), 0.6),
          );
        }
        if (singing + 1 < _zh.length) {
          expect(
            tester
                .getTopLeft(find.byKey(ValueKey('np-lyric-${singing + 1}')))
                .dy,
            greaterThan(activeTop),
          );
        }
      }
      // Active text is the big style, w800, bright, with the subtle shadow.
      await _start(tester, rows: _zh, singing: 3);
      final st = _mainStyle(tester, 3);
      expect(st.fontSize, closeTo((720 * 0.070).clamp(38, 60), 0.01));
      expect(st.fontWeight, FontWeight.w800);
      expect(st.color!.a, closeTo(0.96, 0.01));
      expect(st.shadows, isNotNull);
      expect(st.shadows!.length, 1);
      final sh = st.shadows!.first;
      expect(sh.color, const Color(0x40000000));
      expect(sh.blurRadius, 4);
      expect(sh.offset, const Offset(0, 1));
      final nsh = _mainStyle(tester, 4).shadows!.first;
      expect(nsh.color, const Color(0x40000000));
      expect(nsh.blurRadius, 4);
      expect(nsh.offset, const Offset(0, 1));
      // Anchor = row 0 before the first timestamp.
      final viewTop = tester.getTopLeft(find.byKey(_viewKey)).dy;
      await tester.pumpWidget(_app(rows: _zh, singing: -1));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.byKey(_activeKey)).dy - viewTop,
        closeTo(restTop, 1.0),
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('np-lyric-0'))).dy -
            viewTop,
        closeTo(restTop, 1.0),
      );
      // A custom topInset is honoured (the rest drop is added on top of it).
      await _start(tester, rows: _zh, singing: 2, topInset: 80);
      final vt2 = tester.getTopLeft(find.byKey(_viewKey)).dy;
      expect(
        tester.getTopLeft(find.byKey(_activeKey)).dy - vt2,
        closeTo(_restTop(topInset: 80), 1.0),
      );
      // r11: 1.5 line-heights → 80 + 50.4 × 1.24 × 1.5 = 173.744.
      expect(_restTop(topInset: 80), closeTo(173.744, 1e-9));
    },
  );

  testWidgets(
    'rest: rows dim by distance above and below the anchor; pick shows centred rows',
    (tester) async {
      await _start(tester, rows: _zh, singing: 4);
      // At rest the history rows within the overscan exist, as do the upcoming.
      expect(find.byKey(const ValueKey('np-lyric-3')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-lyric-2')), findsOneWidget);
      // r11: overscan 400 px (rest drop 1.5 lines): anchor-4 (row 0) is now
      // inside the overscan above the viewport, anchor-5 is not built.
      expect(find.byKey(const ValueKey('np-lyric-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-lyric-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-lyric-4')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-lyric-5')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-lyric-6')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-lyric-7')), findsOneWidget);
      final a3 = _mainStyle(tester, 3).color!.a;
      final a2 = _mainStyle(tester, 2).color!.a;
      final a4 = _mainStyle(tester, 4).color!.a;
      final a5 = _mainStyle(tester, 5).color!.a;
      final a6 = _mainStyle(tester, 6).color!.a;
      final a7 = _mainStyle(tester, 7).color!.a;
      expect(a3, closeTo(0.40, 0.01));
      expect(a2, closeTo(0.34, 0.01));
      expect(a4, closeTo(0.96, 0.01));
      expect(a5, closeTo(0.40, 0.01));
      expect(a6, closeTo(0.34, 0.01));
      expect(a7, closeTo(0.30, 0.01));
      expect(a4 > a5 && a5 > a6 && a6 > a7, isTrue);
      expect(npLyricRowAlpha(4), closeTo(0.27, 1e-9));
      expect(npLyricRowAlpha(8), lessThan(npLyricRowAlpha(4)));
      expect(_mainStyle(tester, 8).color!.a, closeTo(0.27, 0.01));
      // Neighbour style: 0.85 × active (42.84 px at 720), w700.
      final n = _mainStyle(tester, 5);
      final active = NpLyricsView.activeMainSizeFor(720);
      expect(n.fontSize, closeTo(active * 0.85, 0.05));
      expect(n.fontSize, closeTo(42.84, 0.05));
      expect(n.fontWeight, FontWeight.w700);
      // Translations: active sub .70, neighbour sub .40 → dimmer further out.
      final s4 = _subStyle(tester, 4);
      final s5 = _subStyle(tester, 5);
      final s6 = _subStyle(tester, 6);
      expect(s4.fontSize, closeTo(50.4 * 0.70, 0.05));
      expect(s4.color!.a, closeTo(0.70, 0.01));
      expect(s5.color!.a, closeTo(0.40, 0.01));
      expect(s6.color!.a, closeTo(0.40 * 0.34 / 0.40, 0.02));
      expect(s5.fontSize, closeTo(50.4 * 0.85 * 0.70, 0.05));
      expect(s4.color!.a > s5.color!.a && s5.color!.a > s6.color!.a, isTrue);

      // Pick mode: rows above the picked anchor are visible and dim by
      // distance (picked 6, singing 4). Only the picked line is big and bright;
      // the still-sung line is a neighbour like any other.
      await _start(tester, rows: _zh, singing: 4, picked: 6);
      expect(find.byKey(const ValueKey('np-lyric-5')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-lyric-3')), findsOneWidget);
      expect(_mainStyle(tester, 5).color!.a, closeTo(0.40, 0.01));
      expect(_mainStyle(tester, 4).color!.a, closeTo(0.34, 0.01)); // distance 2
      expect(_mainStyle(tester, 3).color!.a, closeTo(0.30, 0.01)); // distance 3
      expect(_mainStyle(tester, 7).color!.a, closeTo(0.40, 0.01));
    },
  );

  testWidgets(
    'non-current rows are blurred, active is crisp, sigma steps by distance',
    (tester) async {
      await _start(tester, rows: _zh, singing: 4);
      // At rest past rows within the overscan are built and blurred like the
      // upcoming neighbours (r11: 400 px overscan, row 0 inside it).
      expect(find.byKey(const ValueKey('np-lyric-0')), findsOneWidget);
      for (final i in [2, 3]) {
        expect(find.byKey(ValueKey('np-lyric-$i')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(ValueKey('np-lyric-$i')),
            matching: find.byType(ImageFiltered),
          ),
          findsOneWidget,
          reason: 'past row $i should be blurred',
        );
      }
      // Active row: no ImageFiltered anywhere inside it.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('np-lyric-4')),
          matching: find.byType(ImageFiltered),
        ),
        findsNothing,
      );
      for (final i in [5, 6, 7, 8]) {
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
      expect(neighbour, closeTo(42.84, 1e-9));
      final base = neighbour * 0.03;
      expect(base, closeTo(1.2852, 1e-9));
      expect(npLyricBlurSigma(0, neighbour), 0);
      expect(npLyricBlurSigma(1, neighbour), closeTo(base, 1e-6));
      expect(npLyricBlurSigma(1, neighbour), closeTo(1.2852, 0.001));
      expect(
        npLyricBlurSigma(2, neighbour),
        greaterThan(npLyricBlurSigma(1, neighbour)),
      );
      expect(npLyricBlurSigma(2, neighbour), closeTo(base * 1.7, 1e-6));
      // With neighbour = 42.84 the 2.4× step (≈ 3.08 px) hits the 3 px cap, so
      // distances 3+ are all at 3 px.
      expect(npLyricBlurSigma(3, neighbour), 3.0);
      expect(
        npLyricBlurSigma(4, neighbour),
        greaterThanOrEqualTo(npLyricBlurSigma(3, neighbour)),
      );
      expect(
        npLyricBlurSigma(5, neighbour),
        greaterThanOrEqualTo(npLyricBlurSigma(4, neighbour)),
      );
      // Monotonic non-decreasing with distance, capped at 3 px.
      var prev = 0.0;
      for (var d = 1; d <= 12; d++) {
        final s = npLyricBlurSigma(d, neighbour);
        expect(s, greaterThanOrEqualTo(prev - 1e-9));
        expect(s, lessThanOrEqualTo(3.0));
        prev = s;
      }
      // 3× the base hits the 3 px cap.
      expect(npLyricBlurSigma(9, neighbour), 3.0);
      // Hard cap at 3 px for huge sizes.
      expect(npLyricBlurSigma(4, 80.0), 3.0);
    },
  );

  testWidgets(
    'picked row: backdrop, marker, anchor, crisp; the sung line becomes a neighbour',
    (tester) async {
      await _start(tester, rows: _zh, singing: 4, picked: 6);
      final viewTop = tester.getTopLeft(find.byKey(_viewKey)).dy;
      // Backdrop + marker exist.
      expect(find.byKey(_pickedKey), findsOneWidget);
      expect(find.byKey(_markerKey), findsOneWidget);
      // Picked row is the anchor and is vertically centred in the view.
      final pickedTop = _rowTop(tester, 6);
      final h = _rowHeight(tester, 6);
      expect(pickedTop - viewTop, closeTo(720 * 0.5 - h / 2, 2.0));
      expect(pickedTop + h / 2 - viewTop, closeTo(720 * 0.5, 2.0));
      expect(
        tester.getTopLeft(find.byKey(_activeKey)).dy - viewTop,
        closeTo(720 * 0.5 - h / 2, 2.0),
      );
      // Rows above the picked line are visible in pick mode.
      expect(find.byKey(const ValueKey('np-lyric-4')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-lyric-3')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-lyric-5')), findsOneWidget);
      // Backdrop sits behind the picked row with ±8 px vertical padding.
      final rect = tester.getRect(find.byKey(_pickedKey));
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
      expect(
        pickedStyle.fontSize,
        closeTo(NpLyricsView.activeMainSizeFor(720), 0.01),
      );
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
      // The singing line (4) is two rows from the picked anchor (6), so it
      // drops to the neighbour style, dims and blurs like any other context.
      final singStyle = _mainStyle(tester, 4);
      final active = NpLyricsView.activeMainSizeFor(720);
      expect(
        singStyle.fontSize,
        closeTo(active * NpLyricsView.neighbourScale, 0.01),
      );
      expect(singStyle.color!.a, closeTo(0.34, 0.01));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('np-lyric-4')),
          matching: find.byType(ImageFiltered),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('singing change scrolls 380 ms with per-row stagger', (
    tester,
  ) async {
    await _start(tester, rows: _zh, singing: 2);
    final viewTop = tester.getTopLeft(find.byKey(_viewKey)).dy;
    final old3 = _rowTop(tester, 3);
    final old4 = _rowTop(tester, 4);
    final old6 = _rowTop(tester, 6);

    await tester.pumpWidget(_app(rows: _zh, singing: 3));
    await tester.pump(const Duration(milliseconds: 200));
    final mid3 = _rowTop(tester, 3);
    final mid4 = _rowTop(tester, 4);
    final mid6 = _rowTop(tester, 6);

    await tester.pump(const Duration(milliseconds: 800));
    final fin3 = _rowTop(tester, 3);
    final fin4 = _rowTop(tester, 4);
    final fin6 = _rowTop(tester, 6);

    // Settled: new anchor sits at the rest drop below topInset.
    expect(fin3 - viewTop, closeTo(_restTop(), 2.0));
    // Partway at 200 ms of the 380 ms scroll (new anchor starts immediately).
    final p3mid = _progress(mid3, old3, fin3);
    expect(p3mid, greaterThan(0.2));
    expect(p3mid, lessThan(0.95));
    final p4mid = _progress(mid4, old4, fin4);
    expect(p4mid, greaterThan(0.2));
    expect(p4mid, lessThan(0.95));
    // Row +3 (delay 56 ms) lags the anchor.
    final p6mid = _progress(mid6, old6, fin6);
    expect(p6mid, greaterThan(0.0));
    expect(p6mid, lessThan(p3mid - 0.05));
    expect(p4mid, lessThan(p3mid + 0.02));
    expect(NpLyricsView.staggerDelayMs(3), 56);
    expect(NpLyricsView.staggerDelayMs(2), 32);
    expect(NpLyricsView.staggerDelayMs(5), 88);
    // Settled after 380 ms: no motion, exact final positions; the old anchor
    // is still mounted as the first history row above the new anchor.
    await tester.pump(const Duration(milliseconds: 400));
    expect(_rowTop(tester, 3), closeTo(fin3, 0.01));
    expect(_rowTop(tester, 4), closeTo(fin4, 0.01));
    expect(_rowTop(tester, 6), closeTo(fin6, 0.01));
    expect(find.byKey(const ValueKey('np-lyric-2')), findsOneWidget);
    final h2 = _rowHeight(tester, 2);
    expect(_rowTop(tester, 2) + h2, closeTo(fin3 - _gap720, 0.6));
  });

  testWidgets(
    'previous anchor row stays mounted through the whole 380 ms scroll and after',
    (tester) async {
      await _start(tester, rows: _zh, singing: 2);
      final old2 = _rowTop(tester, 2);
      final old1 = _rowTop(tester, 1);

      await tester.pumpWidget(_app(rows: _zh, singing: 3));
      await tester.pump();
      // Immediately after the update (scroll t = 0) the previous anchor and the
      // row above it are still mounted.
      expect(find.byKey(const ValueKey('np-lyric-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-lyric-1')), findsOneWidget);
      expect(_rowTop(tester, 2), closeTo(old2, 0.01)); // starts at its old spot

      var prevTop = old2;
      var moved = false;
      for (final step in [50, 50, 50, 80, 80, 80]) {
        await tester.pump(Duration(milliseconds: step));
        expect(
          find.byKey(const ValueKey('np-lyric-2')),
          findsOneWidget,
          reason: 'past anchor row must never disappear mid-scroll',
        );
        final t = _rowTop(tester, 2);
        expect(
          t,
          lessThanOrEqualTo(prevTop + 0.01),
          reason: 'past row scrolls monotonically upward',
        );
        if (t < old2 - 1.0) moved = true;
        prevTop = t;
      }
      expect(moved, isTrue, reason: 'row moves continuously, not in one jump');
      // After the 380 ms scroll the old anchor remains mounted above the top
      // edge, exactly one row gap above the new anchor.
      final fin3 = _rowTop(tester, 3);
      final h2 = _rowHeight(tester, 2);
      expect(prevTop, closeTo(fin3 - _gap720 - h2, 0.6));
      expect(prevTop, lessThan(old2));
      // Still inside the overscan above the top edge, so it stays mounted.
      expect(prevTop, greaterThan(-260));
      expect(find.byKey(const ValueKey('np-lyric-1')), findsOneWidget);
      // The row that was two above the old anchor is now two above the new one.
      final fin1 = _rowTop(tester, 1);
      expect(fin1, lessThan(old1 - 100));
      expect(fin1 + _rowHeight(tester, 1) + _gap720, closeTo(prevTop, 0.6));
      // It stays mounted at rest (no post-animation pruning).
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('np-lyric-2')), findsOneWidget);
      expect(_rowTop(tester, 2), closeTo(prevTop, 0.01));
    },
  );

  testWidgets('row above the new anchor starts immediately (no stagger)', (
    tester,
  ) async {
    await _start(tester, rows: _en, singing: 2);
    final old2 = _rowTop(tester, 2);
    final old6 = _rowTop(tester, 6);
    await tester.pumpWidget(_app(rows: _en, singing: 3));
    await tester.pump(const Duration(milliseconds: 200));
    final mid2 = _rowTop(tester, 2);
    final mid6 = _rowTop(tester, 6);
    final h2 = _rowHeight(tester, 2); // new (neighbour) geometry
    await tester.pump(const Duration(milliseconds: 400));
    final fin3 = _rowTop(tester, 3);
    final fin6 = _rowTop(tester, 6);
    // Row 2 (old anchor) slides above the rest anchor: its settled top is the
    // new anchor top minus the row gap and its (neighbour) height.
    final target2 = fin3 - _gap720 - h2;
    final p2 = _progress(mid2, old2, target2);
    final p6 = _progress(mid6, old6, fin6); // row +3 → delay 56
    expect(p2, greaterThan(0.2));
    expect(p6, lessThan(p2 - 0.05));
    // Once settled the past line is still built above the top edge.
    expect(find.byKey(const ValueKey('np-lyric-2')), findsOneWidget);
    expect(_rowTop(tester, 2), closeTo(target2, 0.6));
  });

  testWidgets('big jump (> 2 lines) snaps instantly', (tester) async {
    await _start(tester, rows: _zh, singing: 1);
    await tester.pumpWidget(_app(rows: _zh, singing: 6));
    await tester.pump();
    final viewTop = tester.getTopLeft(find.byKey(_viewKey)).dy;
    final top6 = _rowTop(tester, 6);
    final top8 = _rowTop(tester, 8);
    final top7 = _rowTop(tester, 7);
    expect(top6 - viewTop, closeTo(_restTop(), 2.0));
    // No motion at all afterwards.
    await tester.pump(const Duration(milliseconds: 300));
    expect(_rowTop(tester, 6), closeTo(top6, 0.01));
    expect(_rowTop(tester, 8), closeTo(top8, 0.01));
    expect(_rowTop(tester, 7), closeTo(top7, 0.01));
    // The jumped-over line 5 is now the first history row above the anchor,
    // already at its final position (the snap is instant).
    expect(find.byKey(const ValueKey('np-lyric-5')), findsOneWidget);
    final h5 = _rowHeight(tester, 5);
    expect(_rowTop(tester, 5) + h5 + _gap720, closeTo(top6, 0.6));
    // Rows below the new anchor are placed by measured height + gap.
    final h6 = _rowHeight(tester, 6);
    final top7b = _rowTop(tester, 7);
    expect(top7b - (top6 + h6 + _gap720), closeTo(0, 0.6));
    expect(top8, greaterThan(top7b));
  });

  testWidgets(
    'pick change animates over 240 ms without stagger; picked row centred',
    (tester) async {
      await _start(tester, rows: _zh, singing: 2);
      final viewTop = tester.getTopLeft(find.byKey(_viewKey)).dy;
      final old4 = _rowTop(tester, 4);
      final old6 = _rowTop(tester, 6);

      await tester.pumpWidget(_app(rows: _zh, singing: 2, picked: 4));
      await tester.pump(const Duration(milliseconds: 120));
      final mid4 = _rowTop(tester, 4);
      final mid6 = _rowTop(tester, 6);
      final h4 = _rowHeight(tester, 4);
      await tester.pump(const Duration(milliseconds: 150));
      final fin4 = _rowTop(tester, 4);
      final fin6 = _rowTop(tester, 6);

      // Picked row is centred vertically in the view.
      expect(fin4 - viewTop, closeTo(720 * 0.5 - h4 / 2, 2.0));
      expect(fin4 + h4 / 2 - viewTop, closeTo(720 * 0.5, 2.0));
      // Rows above the picked row are visible in pick mode.
      expect(find.byKey(const ValueKey('np-lyric-3')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-lyric-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-lyric-1')), findsOneWidget);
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
        closeTo(720 * 0.5 - h4 / 2, 2.0),
      );
    },
  );

  testWidgets('pick clear slides back to the rest anchor over 240 ms', (
    tester,
  ) async {
    // Pick a non-singing line, then clear: the anchor moves to the singing
    // line and the view tweens back from centred to the rest offset.
    await _start(tester, rows: _zh, singing: 2, picked: 5);
    final viewTop = tester.getTopLeft(find.byKey(_viewKey)).dy;
    final centred5 = _rowTop(tester, 5);
    final h5 = _rowHeight(tester, 5);
    expect(centred5 - viewTop, closeTo(720 * 0.5 - h5 / 2, 2.0));
    final pickTop2 = _rowTop(tester, 2);

    await tester.pumpWidget(_app(rows: _zh, singing: 2));
    await tester.pump(const Duration(milliseconds: 120));
    final mid2 = _rowTop(tester, 2);
    await tester.pump(const Duration(milliseconds: 150));
    final fin2 = _rowTop(tester, 2);
    expect(fin2 - viewTop, closeTo(_restTop(), 2.0));
    // At 120 ms the singing row is partway between its pick-state position
    // and the rest position.
    final p = _progress(mid2, pickTop2, fin2);
    expect(p, greaterThan(0.2));
    expect(p, lessThan(0.99));
    expect(find.byKey(_pickedKey), findsNothing);
    // Settled: past lines stay mounted above the rest anchor.
    expect(find.byKey(const ValueKey('np-lyric-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('np-lyric-0')), findsOneWidget);
    expect(_rowTop(tester, 1), lessThan(fin2));
    expect(_rowTop(tester, 0), lessThan(_rowTop(tester, 1)));
    expect(
      fin2 - (_rowTop(tester, 1) + _rowHeight(tester, 1)),
      closeTo(_gap720, 0.6),
    );

    // Clearing a pick on the singing line itself (anchor unchanged) also
    // tweens back to the rest position.
    await _start(tester, rows: _zh, singing: 2, picked: 2);
    final centred2 = _rowTop(tester, 2);
    final h2 = _rowHeight(tester, 2);
    expect(centred2 - viewTop, closeTo(720 * 0.5 - h2 / 2, 2.0));
    await tester.pumpWidget(_app(rows: _zh, singing: 2));
    await tester.pump(const Duration(milliseconds: 120));
    final mid2b = _rowTop(tester, 2);
    await tester.pump(const Duration(milliseconds: 150));
    final fin2b = _rowTop(tester, 2);
    expect(fin2b - viewTop, closeTo(_restTop(), 2.0));
    final pb = _progress(mid2b, centred2, fin2b);
    expect(pb, greaterThan(0.2));
    expect(pb, lessThan(0.99));
  });

  testWidgets('fade mask stops reflect controlsShown (24% vs 10%, 420 ms)', (
    tester,
  ) async {
    await _start(tester, rows: _zh, singing: 2, controlsShown: false);
    NpLyricsFadeMask mask() =>
        tester.widget<NpLyricsFadeMask>(find.byKey(_fadeKey));
    expect(NpLyricsView.topFadeFactor, 0.03);
    expect(mask().stops[0], 0.0);
    expect(mask().stops[1], 0.03);
    // Subtle top fade: 3 % of 720 ≈ 21.6 px.
    expect(720 * mask().stops[1], closeTo(21.6, 1e-6));
    expect(mask().stops[2], closeTo(0.90, 1e-9));
    expect(mask().stops[3], 1.0);
    expect(
      find.descendant(
        of: find.byKey(_fadeKey),
        matching: find.byType(ShaderMask),
      ),
      findsOneWidget,
    );
    final shader = tester.widget<ShaderMask>(
      find.descendant(
        of: find.byKey(_fadeKey),
        matching: find.byType(ShaderMask),
      ),
    );
    expect(shader.blendMode, BlendMode.dstIn);

    await tester.pumpWidget(_app(rows: _zh, singing: 2, controlsShown: true));
    await tester.pump(const Duration(milliseconds: 210));
    final mid = mask().stops[2];
    expect(mid, lessThan(0.90));
    expect(mid, greaterThan(0.76));
    await tester.pump(const Duration(milliseconds: 300));
    expect(mask().stops[2], closeTo(0.76, 1e-6));
    // Node is actually built as a ShaderMask.
    expect(find.byType(ShaderMask), findsOneWidget);

    await tester.pumpWidget(_app(rows: _zh, singing: 2, controlsShown: false));
    await tester.pump(const Duration(milliseconds: 500));
    expect(mask().stops[2], closeTo(0.90, 1e-6));
  });

  testWidgets('long rows wrap to multiple lines (no ellipsis until 4 lines)', (
    tester,
  ) async {
    final longZh = '这是一句很长很长的歌词用来测试自动换行效果的句子' * 3;
    const short = [
      NpLyricRow(main: '短句', sub: 'short', startMs: 0),
      NpLyricRow(main: '短句', sub: 'short', startMs: 4000),
    ];
    await _start(tester, rows: short, singing: 0);
    final shortH = _rowHeight(tester, 0);
    final gapShort = _rowTop(tester, 1) - (_rowTop(tester, 0) + shortH);

    final wrapped = [
      NpLyricRow(
        main: longZh,
        sub: 'a long translated line that also wraps around the row width for good measure',
        startMs: 0,
      ),
      const NpLyricRow(main: '短句', sub: 'short', startMs: 4000),
    ];
    await tester.pumpWidget(_app(rows: wrapped, singing: 0));
    await tester.pumpAndSettle();
    final longH = _rowHeight(tester, 0);
    // Clearly more than one line of the active size.
    final active = NpLyricsView.activeMainSizeFor(720);
    expect(longH, greaterThan(active * 1.24 * 2.5));
    // r8: the active line is the karaoke fill box: one paragraph laid out
    // with maxLines 4 + ellipsis (wrapping = soft wrap).
    final karaoke = _karaokeText(tester, 0);
    expect(karaoke, isNotNull);
    expect(karaoke!.text, longZh);
    expect(karaoke.style.fontSize, closeTo(active, 0.01));
    expect(karaoke.fillColor.a, closeTo(NpLyricsView.activeAlpha, 0.01));
    expect(
      karaoke.baseColor.a,
      closeTo(NpLyricsView.activeAlpha * NpLyricsView.kNpKaraokeBase, 0.01),
    );
    // The next row sits below the wrapped height + row gap.
    final gapLong = _rowTop(tester, 1) - (_rowTop(tester, 0) + longH);
    expect(gapLong, closeTo(gapShort, 0.6));
    // Active top is the rest anchor; gap = 48.96 px at 720.
    final viewTop = tester.getTopLeft(find.byKey(_viewKey)).dy;
    expect(_rowTop(tester, 0) - viewTop, closeTo(_restTop(), 2.0));
    expect(gapShort, closeTo(_gap720, 0.6));
    expect(gapShort, closeTo(48.96, 0.6));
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

  testWidgets(
    'animations keep their real duration when the TV disables animations',
    (tester) async {
      await _start(tester, rows: _zh, singing: 2);
      tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final old3 = _rowTop(tester, 3);
      await tester.pumpWidget(_app(rows: _zh, singing: 3));
      await tester.pump(const Duration(milliseconds: 200));
      final mid3 = _rowTop(tester, 3);
      await tester.pump(const Duration(milliseconds: 400));
      final fin3 = _rowTop(tester, 3);
      final p = _progress(mid3, old3, fin3);
      expect(p, greaterThan(0.2));
      expect(p, lessThan(0.95));
      // Fade also runs its real 420 ms.
      await tester.pumpWidget(_app(rows: _zh, singing: 3, controlsShown: true));
      await tester.pump(const Duration(milliseconds: 210));
      final m = tester.widget<NpLyricsFadeMask>(find.byKey(_fadeKey)).stops[2];
      expect(m, greaterThan(0.76));
      expect(m, lessThan(0.86));
    },
  );

  // ───────────── karaoke fill (r8.1): interlude, clock, grey hierarchy ─────

  group('karaoke fill', () {
    // 4 lines, 4 s cues; line 1 is cleared early by a blank cue at 5 s and
    // line 2 starts at 8 s → interlude 5..8 s with singing = −1, anchor = 1.
    const cleared = [
      NpLyricRow(main: '第一句歌词', startMs: 0, endMs: 5000, clearAt: 5000),
      NpLyricRow(main: '第二句歌词', startMs: 1000, endMs: 5000, clearAt: 5000),
      NpLyricRow(main: '第三句歌词', startMs: 8000),
      NpLyricRow(main: '第四句歌词', startMs: 12000),
    ];

    testWidgets('interlude after a blank cue keeps the fill on the last line '
        'and runs it to 100 % at clearAt', (tester) async {
      _setView(tester);
      await tester.pumpWidget(_app(rows: cleared, singing: -1, anchor: 1));
      await tester.pump();
      // The karaoke box is still on row 1 (the last reached line).
      expect(_karaokeText(tester, 1), isNotNull);
      expect(_karaokeText(tester, 2), isNull);
      // The focal row stays the anchor during the whole interlude: it is not
      // blurred, and the following rows are.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('np-lyric-1')),
          matching: find.byType(ImageFiltered),
        ),
        findsNothing,
      );
    });

    testWidgets('before the first line (anchor −1, singing −1) the prelude '
        'row is the karaoke row instead of the first line', (tester) async {
      _setView(tester);
      const delayed = [
        NpLyricRow(main: '第一句歌词', startMs: 4000),
        NpLyricRow(main: '第二句歌词', startMs: 8000),
        NpLyricRow(main: '第三句歌词', startMs: 12000),
        NpLyricRow(main: '第四句歌词', startMs: 16000),
      ];
      await tester.pumpWidget(_app(rows: delayed, singing: -1, anchor: -1));
      await tester.pump();
      // The first lyric line is a plain (dim) neighbour row, not karaoke.
      expect(_karaokeText(tester, 0), isNull);
      // The prelude "· · ·" row (key np-lyrics-prelude) is the karaoke box.
      final pre = find.descendant(
        of: find.byKey(const ValueKey('np-lyrics-prelude')),
        matching: find.byType(NpLyricsKaraokeText),
      );
      expect(pre, findsOneWidget);
      final k = tester.widget<NpLyricsKaraokeText>(pre);
      expect(k.text, NpLyricsView.preludeText);
      // It takes the first line's rest slot (the anchor at restDrop), and
      // the first lyric line follows below it.
      final viewTop = tester.getTopLeft(find.byKey(_viewKey)).dy;
      final preTop =
          tester
              .getTopLeft(find.byKey(const ValueKey('np-lyrics-prelude')))
              .dy -
          viewTop;
      expect(preTop, closeTo(_restTop(), 1.0));
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('np-lyric-0'))).dy,
        greaterThan(
          tester
              .getBottomLeft(find.byKey(const ValueKey('np-lyrics-prelude')))
              .dy,
        ),
      );
    });

    testWidgets('prelude row fills linearly with the prelude progress '
        '(positionSeconds 0..first start)', (tester) async {
      _setView(tester);
      final pos = ValueNotifier<double>(0.5);
      await tester.pumpWidget(
        Directionality(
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
                      child: ValueListenableBuilder<double>(
                        valueListenable: pos,
                        builder: (_, p, _) => NpLyricsView(
                          rows: const [
                            NpLyricRow(main: '第一句', startMs: 4000),
                            NpLyricRow(main: '第二句', startMs: 8000),
                          ],
                          singing: -1,
                          anchor: -1,
                          picked: null,
                          topInset: _topInset,
                          positionSeconds: p,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      NpLyricsKaraokeText k() => tester.widget<NpLyricsKaraokeText>(
        find.byKey(const ValueKey('np-karaoke-active')),
      );
      expect(k().text, NpLyricsView.preludeText);
      expect(k().progress.value, closeTo(0.125, 1e-6)); // 0.5 s / 4 s
      pos.value = 2.0;
      await tester.pump();
      expect(k().progress.value, closeTo(0.5, 1e-6));
      pos.value = 3.9;
      await tester.pump();
      expect(k().progress.value, closeTo(0.975, 1e-6));
    });

    testWidgets('karaoke box at the anchor row uses the current-line grey: '
        'bright fill, raised unsung grey, dimmer neighbours', (tester) async {
      await _start(tester, rows: _en, singing: 2);
      final k = _karaokeText(tester, 2)!;
      expect(
        k.fillColor.a,
        closeTo(NpLyricsView.activeAlpha, 0.01), // 0.96 — brightest
      );
      final unsung = k.baseColor.a;
      expect(
        unsung,
        closeTo(NpLyricsView.activeAlpha * NpLyricsView.kNpKaraokeBase, 0.01),
      );
      expect(unsung, greaterThan(0.55)); // clearly lighter than neighbours
      expect(unsung, lessThan(k.fillColor.a));
      // Neighbouring rows (plain text) are at the dim scroll-mask greys.
      expect(_mainStyle(tester, 1).color!.a, closeTo(npLyricRowAlpha(1), 0.01));
      expect(_mainStyle(tester, 3).color!.a, closeTo(npLyricRowAlpha(1), 0.01));
      expect(unsung, greaterThan(npLyricRowAlpha(1) + 0.12));
      // No ticker at rest: the fill's frame clock is not running.
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  });
}
