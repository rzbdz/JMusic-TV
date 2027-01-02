import 'dart:async';

// Apple TV Now Playing: artwork, title/artist and lyrics show at rest, the
// controls stay hidden until OK, and the remote drives it directly. The
// transition table in docs/tv-now-playing-state-machine.md is the source of
// truth:
//   Hidden            OK short = play/pause + controls (on a lyric pick:
//                     seek there), LEFT/RIGHT = prev/next, UP/DOWN = pick a
//                     lyric. Long OK no longer toggles playback.
//   ControlsRow(i)    mode · prev · play · next · 译? · queue (no like
//                     button — the heart sits under the artwork).
//                     LEFT/RIGHT short = move focus, long = prev/next,
//                     UP = heart zone, DOWN = scrubber, OK short = activate
//                     the focused button.
//   HeartZone         the heart under the title is focused: wrapped in a
//                     rounded-rectangle focus block (accent border + tint);
//                     OK short = toggle like, LEFT/RIGHT = no-op, DOWN = row,
//                     UP = no-op.
//   ControlsScrubber  LEFT/RIGHT short = seek ±5 s, long = prev/next,
//                     UP = row (remembers the button), DOWN = no-op, OK
//                     short = no-op.
//   Like gesture      hold OK ≥ 800 ms in ANY state (hidden or shown): the
//                     NpLikeOverlay fades in — dim scrim + circular frosted
//                     lens + big floating heart, small heart hidden — and the
//                     big heart traces over 2 s (2.8 s total): liking
//                     CLOCKWISE, unliking COUNTER-CLOCKWISE. Completing while
//                     held toggles like (solid heart + burst when liking),
//                     holds the overlay ~350 ms then fades it. Release
//                     550–800 ms, release during the trace, arrow keys,
//                     focus change, skip, track change or Back cancel without
//                     any action. Timer-driven, so it also works when the TV
//                     reports animations disabled. The heart under the
//                     artwork can also be tapped to toggle immediately.
//                     Artwork slot at the lyric baseline; three close scales:
//                     rest 1.0, controls shown + playing 0.95, paused 0.91
//                     (with or without controls) — the title row (flush-left
//                     title/artist/hint, NpBandIndicator beside the artist,
//                     NpHeart flush right) scales with it; the boxes are
//                     shared by playing/paused. NpLyricsView fills the right
//                     half of the screen to the right edge (text ink from
//                     max(47 % of the width, cover right + 98)) as a
//                     borderless waterfall: the anchor line sits half a line
//                     height below the cover top, historical lines above and
//                     upcoming lines below are built and hard-clipped to the
//                     screen, FLIP scrolling, stepwise blur on non-current
//                     rows, a rounded backdrop + accent marker on the picked
//                     line. NpChromeFade + NpControlButton row stays mounted
//                     in a fixed slot under the text; NpProgressLine at the
//                     bottom with labels 16 px from the edges; no tray/mask.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/motion.dart';
import 'package:yesplaymusic/music/eq.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/music/player.dart';
import 'package:yesplaymusic/music/source.dart';
import 'package:yesplaymusic/pages/now_playing.dart';
import 'package:yesplaymusic/state.dart';
import 'package:yesplaymusic/theme.dart';
import 'package:yesplaymusic/tv.dart';
import 'package:yesplaymusic/tv/np/np_backdrop.dart';
import 'package:yesplaymusic/tv/np/np_controls.dart';
import 'package:yesplaymusic/tv/np/np_cover.dart';
import 'package:yesplaymusic/tv/np/np_heart.dart';
import 'package:yesplaymusic/tv/np/np_lyrics.dart';
import 'package:yesplaymusic/tv/tv_now_playing.dart';
import 'package:yesplaymusic/tv_back.dart';
import 'package:yesplaymusic/ui/misc.dart' show toast;
import 'package:yesplaymusic/tv_input.dart';
import 'package:yesplaymusic/ui.dart' show Cover, Ico;
import 'package:yesplaymusic/ui/modal_depth.dart' show appModalDepth;

import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

class _LyricsSource extends Source {
  _LyricsSource(
    this._lrc, {
    this._translation = '',
    this.byId = const {},
    this.wordSync = false,
    this.lines,
  });
  final String _lrc;
  final String _translation;

  /// Full line lists (with per-word timing) overriding the YRC fixture.
  final List<m.LyricLine>? lines;

  /// Per-track translations (overrides [_translation] for that track id).
  final Map<String, String> byId;

  /// Songs whose lyrics carry per-word timing (YRC words in `lines`).
  final bool wordSync;

  @override
  m.SourceInfo get info => const m.SourceInfo(id: 'test', name: 'Test');

  @override
  Set<String> get ops => const {Op.lyrics, Op.stream};

  @override
  Future<m.Lyrics> lyrics(String id) async {
    final custom = lines;
    if (custom != null) {
      return m.Lyrics(lrc: _lrc, translation: _translation, lines: custom);
    }
    if (!wordSync) {
      return m.Lyrics(lrc: _lrc, translation: byId[id] ?? _translation);
    }
    // YRC-style lines: every word carries its own start/end.
    return m.Lyrics(
      lrc: _lrc,
      translation: byId[id] ?? _translation,
      lines: [
        for (var i = 0; i < 4; i++)
          m.LyricLine(
            start: i * 10000,
            end: (i + 1) * 10000,
            text: 'Line ${['one', 'two', 'three', 'four'][i]}',
            words: [
              m.LyricWord(
                start: i * 10000,
                end: i * 10000 + 400,
                text: 'Line ',
              ),
              m.LyricWord(
                start: i * 10000 + 400,
                end: i * 10000 + 900,
                text: ['one', 'two', 'three', 'four'][i],
              ),
            ],
          ),
      ],
    );
  }

  @override
  Future<m.AudioStream> stream(String id, {String quality = 'high'}) async =>
      m.AudioStream(url: 'file:///music/$id.mp3', type: 'mp3');
}

/// No-op playback engine: keeps [AppState.playing] under the test's control
/// and never advances the position on its own.
class _FakeEngine implements PlaybackEngine {
  @override
  void Function(Duration)? onPosition, onDuration;
  @override
  void Function(bool)? onPlaying;
  @override
  void Function()? onCompleted;
  @override
  void Function(String)? onError;
  @override
  void Function(String key)? onAdvanced;
  @override
  String? queuedKey;
  @override
  Duration duration = Duration.zero;

  @override
  Future<Duration> readDuration() async => duration;

  @override
  Future<void> open(
    m.AudioStream s, {
    required String key,
    bool play = true,
    Duration? start,
    String rg = 'no',
    double gainDb = 0,
  }) async {}

  @override
  Future<void> queueNext(
    m.AudioStream s, {
    required String key,
    String rg = 'no',
    double gainDb = 0,
  }) async => queuedKey = key;

  @override
  Future<void> dropQueued() async => queuedKey = null;
  @override
  Future<void> setReplayGain(String rg, double gainDb) async {}
  @override
  Future<void> setEq(EqSettings s) async {}
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> seek(Duration d) async {}
  @override
  Future<void> setVolume(double v) async {}
  @override
  Future<void> setFade(double f) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

const _lrc =
    '[00:00.00]Line one\n'
    '[00:10.00]Line two\n'
    '[00:20.00]Line three\n'
    '[00:30.00]Line four';

/// Chinese translation of the English [_lrc].
const _enTrans =
    '[00:00.00]第一行译文\n'
    '[00:10.00]第二行译文\n'
    '[00:20.00]第三行译文\n'
    '[00:30.00]第四行译文';

/// Chinese original lyrics with an English translation.
const _zhLrc =
    '[00:00.00]第一行歌词\n'
    '[00:10.00]第二行歌词\n'
    '[00:20.00]第三行歌词\n'
    '[00:30.00]第四行歌词';
const _zhTrans =
    '[00:00.00]Line one translated\n'
    '[00:10.00]Line two translated\n'
    '[00:20.00]Line three translated\n'
    '[00:30.00]Line four translated';

/// No letters at all: the default falls back to the UI language.
const _symbolLrc =
    '[00:00.00]~~~\n'
    '[00:10.00]***\n'
    '[00:20.00]---\n'
    '[00:30.00]...';

const _tracks = [
  Track(
    title: '测试歌曲',
    artist: '测试歌手',
    album: '测试专辑',
    cover: '',
    seconds: 200,
    ref: m.Track(id: 'tv-np-1', name: '测试歌曲', source: 'test', duration: 200000),
  ),
  Track(
    title: '第二首歌',
    artist: '测试歌手',
    album: '测试专辑',
    cover: '',
    seconds: 200,
    ref: m.Track(id: 'tv-np-2', name: '第二首歌', source: 'test', duration: 200000),
  ),
  Track(
    title: '第三首歌',
    artist: '测试歌手',
    album: '测试专辑',
    cover: '',
    seconds: 200,
    ref: m.Track(id: 'tv-np-3', name: '第三首歌', source: 'test', duration: 200000),
  ),
];

Finder _text(String s) =>
    find.byWidgetPredicate((w) => w is CjkText && w.data == s);

// r8 karaoke: the active (singing) lyric line at rest is drawn by a
// NpLyricsKaraokeText paint box instead of a CjkText; both carry the same
// TextStyle, so style lookups check the karaoke box first.
NpLyricsKaraokeText? _karaoke(String s) {
  final f = find.byWidgetPredicate(
    (w) => w is NpLyricsKaraokeText && w.text == s,
  );
  return f.evaluate().isEmpty
      ? null
      : f.evaluate().first.widget as NpLyricsKaraokeText;
}

// Finds a lyric row's main paragraph whether it is drawn as a plain CjkText
// or as the active line's karaoke fill box. [sub] finds a translation line,
// which is always a CjkText.
Finder _lyricText(String s, {bool sub = false}) {
  if (!sub) {
    final k = _karaoke(s);
    if (k != null) {
      return find.byWidgetPredicate(
        (w) => w is NpLyricsKaraokeText && w.text == s,
      );
    }
    final active = find.byKey(const ValueKey('np-karaoke-active'));
    if (active.evaluate().isNotEmpty) {
      final kk = active.evaluate().first.widget as NpLyricsKaraokeText;
      if (_karaokeMain(kk) == s) return active;
    }
  }
  return _text(s);
}

String _karaokeMain(NpLyricsKaraokeText k) => k.text;

TextStyle _lyricStyleOf(WidgetTester t, String s) {
  final k = _karaoke(s);
  return k?.style ?? t.widget<CjkText>(_text(s)).style!;
}

bool _focused(String debugLabel) =>
    FocusManager.instance.primaryFocus?.debugLabel == debugLabel;

void main() {
  late AppState app;

  setUpAll(prepareEnv);

  setUp(() {
    AppState.engineFactory = _FakeEngine.new;
    app = AppState();
    app.clearQueue();
    // Translation is resolved per track (nothing persisted); start every test
    // from the default.
    app.setLyricTranslation(null);
    appModalDepth.value = 0;
  });

  tearDown(() {
    tvLayout = false;
    app.dispose();
    AppState.engineFactory = AudioEngine.new;
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  /// Gives the async lyrics fetch for the current track a chance to settle.
  Future<void> waitLyrics(WidgetTester t) async {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump(const Duration(milliseconds: 350));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump(const Duration(milliseconds: 100));
  }

  Future<void> open(
    WidgetTester t, {
    Widget? child,
    List<Track> tracks = _tracks,
    bool waitForLyrics = true,
    String? lrc,
    String? translation,
    Map<String, String>? translationById,
    bool wordSync = false,
    List<m.LyricLine>? lines,
    Locale locale = const Locale('zh'),
    Size size = const Size(1280, 720),
  }) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    app.sources.add(
      _LyricsSource(
        lrc ?? _lrc,
        translation: translation ?? '',
        byId: translationById ?? const {},
        wordSync: wordSync,
        lines: lines,
      ),
    );
    if (lrc != null || translation != null || wordSync || lines != null) {
      tracks = [
        Track(
          title: tracks.first.title,
          artist: tracks.first.artist,
          album: tracks.first.album,
          cover: '',
          seconds: 200,
          ref: m.Track(
            id: 'tv-np-custom',
            name: tracks.first.title,
            source: 'test',
            duration: 200000,
          ),
        ),
        for (final tr in tracks.skip(1)) tr,
      ];
    }
    app.playList(tracks);
    tvLayout = true;
    await t.pumpWidget(
      appFor(app, child: child ?? const TvNowPlaying(), locale: locale),
    );
    if (waitForLyrics) {
      await waitLyrics(t);
      if (lines == null) expect(app.lyricLines, hasLength(4));
    }
    app.position = 12; // singing line 2 (index 1)
    app.openNowPlaying(NpTab.lyrics);
    await settle(t);
  }

  /// Short OK at rest: pauses (the fixture starts playing) and reveals the
  /// controls focused on Play/Pause.
  Future<void> showControls(WidgetTester t) async {
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pump();
    expect(tvControlsShown, isTrue);
    expect(tvFocusedControl, 'tv-np-play');
    expect(app.playing, isFalse);
  }

  Future<void> press(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyEvent(key);
    await t.pump();
  }

  /// Holds [key] down for [ms] (pumping frames so timers and tickers run),
  /// then releases it.
  Future<void> hold(
    WidgetTester t,
    LogicalKeyboardKey key, {
    int ms = 700,
    int steps = 5,
  }) async {
    await t.sendKeyDownEvent(key);
    await t.pump();
    final each = ms ~/ steps;
    for (var i = 0; i < steps; i++) {
      await t.pump(Duration(milliseconds: each));
    }
    await t.sendKeyUpEvent(key);
    await t.pump();
  }

  /// Pumps frames of [step] ms until [ms] has elapsed.
  Future<void> pumpFor(WidgetTester t, int ms, {int step = 100}) async {
    var left = ms;
    while (left > 0) {
      final d = left < step ? left : step;
      await t.pump(Duration(milliseconds: d));
      left -= d;
    }
  }

  /// Fill colour and corner radius of a control button (NpControlButton's
  /// `np-control-fill` squircle).
  ({Color? color, double radius}) buttonFill(WidgetTester t, String id) {
    final f = find.descendant(
      of: find.byKey(ValueKey(id)),
      matching: find.byKey(const ValueKey('np-control-fill')),
    );
    final deco = t.widget<DecoratedBox>(f.first).decoration as ShapeDecoration;
    final shape = deco.shape as RoundedSuperellipseBorder;
    return (
      color: deco.color,
      radius: (shape.borderRadius as BorderRadius).topLeft.x,
    );
  }

  /// Opacity of the controls row. NpChromeFade keeps the row mounted: 0 while
  /// hidden, 1 while shown; it fades in over 280 ms and out over 360 ms even
  /// on TV, so pump past the fade before asserting the end state.
  double controlsOpacity(WidgetTester t) {
    final row = find.byKey(const ValueKey('tv-np-controls'));
    if (row.evaluate().isEmpty) return -1;
    final op = find.ancestor(of: row, matching: find.byType(Opacity));
    if (op.evaluate().isEmpty) return 1;
    return t.widget<Opacity>(op.first).opacity;
  }

  /// The heart's painter (NpHeart -> CustomPaint `np-heart-paint`).
  NpHeartPainter heartPainter(WidgetTester t) {
    final paint = find.descendant(
      of: find.byKey(const ValueKey('tv-np-heart')),
      matching: find.byKey(const ValueKey('np-heart-paint')),
    );
    return t.widget<CustomPaint>(paint.first).painter! as NpHeartPainter;
  }

  /// The heart's current state: 'heart' (outline), 'heart-filled' (solid) or
  /// 'trace' (the long-OK gesture tracing the outline).
  String heartState(WidgetTester t) {
    final p = heartPainter(t);
    if (p.trace > 0) return 'trace';
    return p.liked ? 'heart-filled' : 'heart';
  }

  /// Whether the short like burst is playing on the heart.
  bool heartBurst(WidgetTester t) {
    final b = heartPainter(t).burst;
    return b > 0 && b < 1;
  }

  /// The like overlay's big-heart painter, or null while no overlay is up.
  NpHeartPainter? overlayHeartPainter(WidgetTester t) {
    final ov = find.byKey(const ValueKey('tv-np-like-overlay'));
    if (ov.evaluate().isEmpty) return null;
    final paint = find.descendant(
      of: ov,
      matching: find.byKey(const ValueKey('np-like-heart-paint')),
    );
    if (paint.evaluate().isEmpty) return null;
    return t.widget<CustomPaint>(paint.first).painter! as NpHeartPainter;
  }

  /// Opacity of the small heart under the title (1 normally; 0 while the
  /// like overlay is up — the big overlay heart replaces it).
  double smallHeartOpacity(WidgetTester t) {
    final heart = find.byKey(const ValueKey('tv-np-heart'));
    final op = find.ancestor(of: heart, matching: find.byType(Opacity));
    if (op.evaluate().isEmpty) return 1;
    return t.widget<Opacity>(op.first).opacity;
  }

  testWidgets(
    'at rest: cover, title/artist and lyrics show; controls stay hidden',
    (t) async {
      await open(t);
      expect(t.takeException(), isNull);

      expect(find.byType(Cover), findsOneWidget);
      expect(find.byType(NpBackdrop), findsOneWidget);
      expect(find.byType(NpCoverArt), findsOneWidget);
      expect(find.byType(NpHeart), findsOneWidget);
      expect(find.byType(NpLyricsView), findsOneWidget);
      expect(find.byType(NpProgressLine), findsOneWidget);
      expect(_text('测试歌曲'), findsOneWidget);
      expect(_text('测试歌手'), findsOneWidget);
      // Borderless waterfall: the sung line (index 1, "Line two") is the
      // anchor with its block half a line height below the cover top; the
      // historical line above it (index 0) stays built and visible (no
      // abrupt disappearance); following lines sit below.
      const activeSize = 50.4; // h * 0.070 at 720
      final anchorTop =
          117.65 +
          (activeSize *
              NpLyricsView.mainLineHeight *
              NpLyricsView.restDropFactor);
      expect(_lyricText('Line two'), findsOneWidget);
      expect(_lyricText('Line three'), findsOneWidget);
      expect(_lyricText('Line four'), findsOneWidget);
      expect(_lyricText('Line one'), findsOneWidget);
      expect(t.getRect(_lyricText('Line two')).top, closeTo(anchorTop, 1.0));
      expect(
        t.getRect(_lyricText('Line one')).top,
        lessThan(t.getRect(_lyricText('Line two')).top),
      );
      expect(
        t.getRect(_lyricText('Line three')).top,
        greaterThan(t.getRect(_lyricText('Line two')).bottom),
      );

      // The controls row stays mounted (NpChromeFade keeps its child so the
      // layout never jumps) but is fully faded out and ignores pointers.
      expect(controlsOpacity(t), 0);
      expect(find.byKey(const ValueKey('np-progress-thumb')), findsNothing);
      expect(tvControlsShown, isFalse);
      expect(tvScrubberFocused, isFalse);
      expect(tvFocusedControl, isNull);
      expect(tvLyricSelection, isNull);
      expect(tvNowPlayingActive, isTrue);
      expect(_focused('tv-np-page'), isTrue);
      // The one persistent progress line is there, with no time labels yet.
      expect(find.byKey(const ValueKey('tv-np-progress')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-progress-elapsed')), findsNothing);
      expect(find.byKey(const ValueKey('np-progress-remaining')), findsNothing);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'layout: cover inset ≥ 2/3 of the top margin, cover baseline anchor, small rounded corners, title flush-left, heart flush right, lyrics to the right edge',
    (t) async {
      await open(t);
      const w = 1280.0, h = 720.0;
      const big = h * 0.072; // 51.84
      const slot = big * 1.87; // 96.94
      const lyricsTop = (h - slot * 5) / 2; // 117.65
      final edgeX = mathMax(w * 0.10, lyricsTop * 2 / 3); // 128
      expect(edgeX, 128);
      const columnW = h * 0.52; // 374.4: the binding cover bound at 1280×720

      // Playing at rest: the artwork fills its slot (1.0 scale).
      final cover = t.getRect(find.byType(Cover));
      expect(cover.left, closeTo(edgeX, 0.5));
      expect(cover.left, greaterThanOrEqualTo(lyricsTop * 2 / 3 - 0.5));
      expect(cover.left, greaterThan(120));
      expect(cover.top, closeTo(lyricsTop, 0.5));
      expect(cover.width, closeTo(columnW, 0.5));
      expect(cover.height, closeTo(columnW, 0.5));

      // Rounded rectangle with a small radius + soft drop shadow (NpCoverArt:
      // radius = slot × 0.04, shadow blur = slot × 0.08, offset y = slot ×
      // 0.035, plus a white inner hairline).
      final coverWidget = t.widget<Cover>(find.byType(Cover));
      expect(coverWidget.r, closeTo(columnW * 0.04, 0.01));
      expect(coverWidget.r, inInclusiveRange(10, 16));
      final coverBox = t
          .widgetList<DecoratedBox>(
            find.ancestor(
              of: find.byType(Cover),
              matching: find.byType(DecoratedBox),
            ),
          )
          .firstWhere(
            (d) => (d.decoration as BoxDecoration?)?.boxShadow != null,
          );
      final deco = coverBox.decoration as BoxDecoration;
      expect(deco.borderRadius, isNotNull);
      final boxShadow = deco.boxShadow!.single;
      expect(boxShadow.blurRadius, closeTo(columnW * 0.08, 0.01)); // ≈ 30
      expect(boxShadow.blurRadius, greaterThanOrEqualTo(16));
      expect(boxShadow.offset.dy, closeTo(columnW * 0.035, 0.01)); // ≈ 13.1
      expect(boxShadow.offset.dy, greaterThan(0));

      // Every text carries a subtle drop shadow (title, artist, lyrics).
      for (final label in ['测试歌曲', '测试歌手']) {
        final st = t.widget<CjkText>(_text(label));
        expect(st.style?.shadows, isNotEmpty, reason: label);
        expect(st.style!.shadows!.first.blurRadius, greaterThan(0));
      }
      for (final label in ['Line two', 'Line three']) {
        final st = _lyricStyleOf(t, label);
        expect(st.shadows, isNotEmpty, reason: label);
        expect(st.shadows!.first.blurRadius, greaterThan(0));
      }
      // The lyric shadow is lighter than before (softer, smaller offset).
      final lyricShadow = _lyricStyleOf(t, 'Line two').shadows!.first;
      expect(lyricShadow.blurRadius, lessThanOrEqualTo(4));
      expect(lyricShadow.offset.dy, lessThanOrEqualTo(1));

      // Focal lyric typography (NpLyricsView): the active line is larger than
      // its neighbours, with generous line height and letter spacing.
      final active = NpLyricsView.activeMainSizeFor(h); // 50.4
      final neighbour = active * NpLyricsView.neighbourScale; // 42.84 @ 0.85
      final sung = _karaoke('Line two');
      expect(sung, isNotNull); // karaoke fill box for the active line
      final nextLine = t.widget<CjkText>(_text('Line three'));
      expect(sung!.text, 'Line two');
      expect(sung.fillColor.a, closeTo(NpLyricsView.activeAlpha, 0.01));
      expect(
        sung.baseColor.a,
        closeTo(NpLyricsView.activeAlpha * NpLyricsView.kNpKaraokeBase, 0.01),
      );
      expect(sung.style.fontSize, closeTo(active, 0.01));
      expect(nextLine.style!.fontSize, closeTo(neighbour, 0.01));
      // The historical line above the anchor is built too (waterfall).
      expect(_lyricText('Line one'), findsOneWidget);
      expect(
        t.getRect(_lyricText('Line one')).top,
        lessThan(t.getRect(_lyricText('Line two')).top),
      );
      expect(sung.style.height, closeTo(NpLyricsView.mainLineHeight, 0.01));
      expect(
        nextLine.style!.height,
        closeTo(NpLyricsView.mainLineHeight, 0.01),
      );
      expect(sung.style.letterSpacing, closeTo(0.25, 0.01));
      expect(nextLine.style!.letterSpacing, closeTo(0.20, 0.01));
      expect(sung.style.letterSpacing, lessThan(sung.style.height!));
      expect(sung.style.color!.a, closeTo(NpLyricsView.activeAlpha, 0.01));
      expect(nextLine.style!.color!.a, closeTo(npLyricRowAlpha(1), 0.01));

      // Title and artist sit under the cover, flush with the cover's left
      // edge; the heart sits right of the title block, flush with the
      // artwork's right edge, centred on the title line, and at least as
      // tall as the title's text. The band indicator sits beside the artist.
      final title = t.getRect(_text('测试歌曲'));
      final artist = t.getRect(_text('测试歌手'));
      final heart = t.getRect(find.byKey(const ValueKey('tv-np-heart')));
      expect(title.top, greaterThan(cover.bottom));
      expect(title.left, closeTo(cover.left, 0.5)); // flush with the cover
      expect(artist.top, greaterThanOrEqualTo(title.bottom));
      expect(artist.left, closeTo(cover.left, 0.5));
      expect(heart.top, greaterThan(cover.bottom));
      expect(heart.left, greaterThanOrEqualTo(title.right - 0.5));
      expect(heart.right, closeTo(edgeX + columnW, 0.5));
      expect(heart.center.dy, closeTo(title.center.dy, 2.0));
      final titleSize = t.widget<CjkText>(_text('测试歌曲')).style!.fontSize!;
      expect(titleSize, closeTo(columnW * 0.074, 0.05));
      expect(heart.height, greaterThanOrEqualTo(titleSize));
      expect(heart.height, closeTo(titleSize * 1.15, 0.5));
      final band = t.getRect(find.byKey(const ValueKey('tv-np-band')));
      expect(band.left, greaterThan(artist.right));
      expect(band.center.dy, closeTo(artist.center.dy, 2.0));
      expect(controlsOpacity(t), 0);

      // The lyric viewport fills the right half to the right edge: left =
      // max(47 % of the width, cover right + 98) − 14 (text ink lines up with
      // the reference at ~601.6), right inset = (w × 0.065).clamp(52, 80) =
      // 80; full height.
      final lyrics = t.getRect(find.byKey(const ValueKey('tv-np-lyrics')));
      expect(
        lyrics.left,
        closeTo(mathMax(w * 0.47, edgeX + columnW + 98) - 14, 0.5),
      ); // 587.6
      expect(lyrics.left, closeTo(587.6, 0.5));
      expect(lyrics.right, closeTo(w - 80, 0.5));
      expect(lyrics.top, 0);
      expect(lyrics.bottom, h);
      expect(lyrics.left, greaterThan(cover.right));

      // Rest: the sung line's block starts half a line height below the cover
      // top (cover top 117.65 + 50.4 × 1.24 × 0.5 ≈ 148.9); the historical
      // line stays above it in the waterfall; following lines below.
      final sungRect = t.getRect(_lyricText('Line two'));
      final restTop =
          117.65 +
          active * NpLyricsView.mainLineHeight * NpLyricsView.restDropFactor;
      expect(sungRect.top, closeTo(restTop, 1.0)); // ≈ 148.9
      expect(sungRect.left, greaterThanOrEqualTo(lyrics.left));
      expect(_lyricText('Line one'), findsOneWidget);
      expect(t.getRect(_lyricText('Line one')).top, lessThan(sungRect.top));
      final lineThree = t.getRect(_lyricText('Line three'));
      final lineFour = t.getRect(_lyricText('Line four'));
      expect(lineThree.top, greaterThan(sungRect.bottom));
      expect(lineFour.top, greaterThan(lineThree.bottom));
      await t.pump(const Duration(seconds: 3));
    },
  );
  testWidgets(
    'visual states: three cover scales — rest 1.0, controls shown + playing 0.95, controls shown + paused 0.91 — cover centre fixed, title/heart scale with it, boxes shared by playing/paused',
    (t) async {
      await open(t);
      const w = 1280.0, h = 720.0;
      const big = h * 0.072;
      const slot = big * 1.87;
      const lyricsTop = (h - slot * 5) / 2;
      const edgeX = 128.0;
      const restW = h * 0.52; // 374.4: cover slot at 1280×720
      const sShown = tvControlsShownScale; // 0.95
      const sPaused = tvControlsPausedScale; // 0.91
      final colLeft = edgeX + restW * (1 - sShown) / 2; // 137.36
      final colW = restW * sShown; // 355.68
      const titleAtRest = restW * 0.074; // 27.7056

      Rect lyricRect(String s) => t.getRect(_lyricText(s));

      // (1) Rest, playing: full-size cover in its slot.
      final rest = t.getRect(find.byType(Cover));
      expect(rest.left, closeTo(edgeX, 0.5));
      expect(rest.top, closeTo(lyricsTop, 0.5));
      expect(rest.width, closeTo(restW, 0.5));
      final center = rest.center;
      final titleRest = t.getRect(_text('测试歌曲'));
      final heartRest = t.getRect(find.byKey(const ValueKey('tv-np-heart')));
      final lyricRects = {
        for (final s in ['Line two', 'Line three', 'Line four'])
          s: lyricRect(s),
      };

      // Short OK pauses and shows the controls → (2) controls shown + paused:
      // the smallest cover (0.91), only a little under the playing state.
      await showControls(t);
      // NpCoverArt animates the scale over 300 ms (decelerate) on TV; let
      // the tween finish before measuring the settled 0.91 geometry.
      await pumpFor(t, 400);
      final paused = t.getRect(find.byType(Cover));
      expect(paused.width, closeTo(restW * sPaused, 0.5));
      expect(paused.height, closeTo(restW * sPaused, 0.5));
      expect(paused.center.dx, closeTo(center.dx, 0.01));
      expect(paused.center.dy, closeTo(center.dy, 0.01));
      expect(sPaused, inInclusiveRange(0.90, 0.93));
      expect(sShown - sPaused, lessThan(0.06)); // subtle step, not a jump
      final titlePaused = t.getRect(_text('测试歌曲'));
      final heartPaused = t.getRect(find.byKey(const ValueKey('tv-np-heart')));
      final pausedTitleSize = t.widget<CjkText>(_text('测试歌曲')).style!.fontSize!;
      expect(pausedTitleSize, closeTo(titleAtRest * sPaused, 0.05));
      expect(heartPaused.height, closeTo(pausedTitleSize * 1.15, 0.5));
      // The heart is flush with the (paused, 0.91) column's right edge and
      // the title with its left edge — the whole column scales together.
      final pColLeft = edgeX + restW * (1 - sPaused) / 2;
      final pColW = restW * sPaused;
      expect(titlePaused.left, closeTo(pColLeft, 1.0));
      expect(heartPaused.right, closeTo(pColLeft + pColW, 0.5));
      expect(heartPaused.center.dy, closeTo(titlePaused.center.dy, 2.0));
      // Title and heart shift/scale with the cover.
      expect(titlePaused.top, lessThan(titleRest.top));
      expect(titlePaused.left, greaterThan(titleRest.left));
      expect(heartPaused.height, lessThan(heartRest.height));
      expect(heartPaused.right, lessThan(heartRest.right));

      // Lyrics never move — only the left column scales.
      for (final e in lyricRects.entries) {
        expect(lyricRect(e.key), e.value, reason: e.key);
      }

      // Button slot: spans the scaled column (left/right == column edges).
      final row = t.getRect(find.byKey(const ValueKey('tv-np-controls')));
      expect(row.top, greaterThan(titlePaused.top));
      expect(row.top, greaterThan(paused.bottom));
      expect(row.left, closeTo(colLeft, 0.5));
      expect(row.right, closeTo(colLeft + colW, 0.5));
      expect(row.width, closeTo(colW, 0.5));
      expect(row.center.dx, closeTo(colLeft + colW / 2, 0.5));
      final rowPaused = row;

      // Progress labels hug the screen edges (16 px), 6 px above the line;
      // the button slot keeps a clear band before them.
      final elapsed = t.getRect(
        find.byKey(const ValueKey('np-progress-elapsed')),
      );
      final remaining = t.getRect(
        find.byKey(const ValueKey('np-progress-remaining')),
      );
      expect(elapsed.left, closeTo(16, 0.5));
      expect(remaining.right, closeTo(w - 16, 0.5));
      expect(elapsed.bottom, closeTo(h - 9, 0.5)); // 3 px line + 6 px gap
      expect(elapsed.top - row.bottom, greaterThanOrEqualTo(28));
      expect(find.text('0:12'), findsOneWidget);
      expect(find.text('−3:08'), findsOneWidget); // U+2212 minus
      expect(find.text('-3:08'), findsNothing);

      // Rounded-square buttons (corners tighter than the artwork's), focused
      // = solid white + dark glyph, unfocused = translucent white; no tray.
      final playFill = buttonFill(t, 'tv-np-play');
      final nextFill = buttonFill(t, 'tv-np-next');
      final playR = playFill.radius;
      final nextR = nextFill.radius;
      final nextRect = t.getRect(find.byKey(const ValueKey('tv-np-next')));
      final playRect = t.getRect(find.byKey(const ValueKey('tv-np-play')));
      expect(nextRect.width, closeTo(nextRect.height, 0.01)); // square
      expect(playRect.width, closeTo(playRect.height, 0.01));
      expect(nextRect.width, closeTo(colW / 6.95, 0.6)); // ≈ 51.2
      expect(playRect.width / nextRect.width, closeTo(1.15, 0.01));
      expect(nextR, closeTo(nextRect.width * 0.22, 0.6));
      expect(nextR, lessThan(nextRect.width * 0.30)); // clearly a square
      final coverR = t.widget<Cover>(find.byType(Cover)).r;
      expect(nextR, lessThan(coverR)); // tighter than the artwork's corner
      expect(playR, lessThan(coverR));
      expect(playFill.color, white);
      expect(nextFill.color, isNot(white));
      expect(nextFill.color!.a, lessThan(1.0));
      expect(find.byKey(const ValueKey('tv-np-like')), findsNothing);
      expect(find.byKey(const ValueKey('tv-np-heart')), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byKey(const ValueKey('tv-np-controls')),
          matching: find.byType(DecoratedBox),
        ),
        findsNothing,
      );
      expect(find.byType(BackdropFilter), findsNothing);

      // Play while the controls are shown → (3) controls shown + playing:
      // the cover grows a little (0.91 → 0.95, still smaller than rest) from
      // the same centre; the title and heart grow with it. The button slot,
      // the labels and the lyrics do not move.
      await press(t, LogicalKeyboardKey.select);
      expect(app.playing, isTrue);
      expect(tvControlsShown, isTrue);
      await pumpFor(t, 400); // cover scale 0.91 → 0.95 (300 ms)
      final playingShown = t.getRect(find.byType(Cover));
      expect(playingShown.width, closeTo(restW * sShown, 0.5));
      expect(playingShown.height, closeTo(restW * sShown, 0.5));
      expect(playingShown.width, greaterThan(paused.width));
      expect(playingShown.width, lessThan(rest.width));
      expect(playingShown.center.dx, closeTo(center.dx, 0.01));
      expect(playingShown.center.dy, closeTo(center.dy, 0.01));
      final titlePlaying = t.getRect(_text('测试歌曲'));
      final heartPlaying = t.getRect(find.byKey(const ValueKey('tv-np-heart')));
      final playingTitleSize = t
          .widget<CjkText>(_text('测试歌曲'))
          .style!
          .fontSize!;
      expect(playingTitleSize, closeTo(titleAtRest * sShown, 0.05));
      expect(playingTitleSize, greaterThan(pausedTitleSize));
      expect(heartPlaying.height, closeTo(playingTitleSize * 1.15, 0.5));
      expect(heartPlaying.right, closeTo(colLeft + colW, 0.5));
      // The title column (title + heart) follows the cover scale exactly:
      // 0.91 when paused → 0.95 when playing → 1.0 at rest, flush with the
      // scaled column edges; the control boxes stay where they were.
      expect(titlePlaying.left, closeTo(colLeft, 1.0));
      expect(heartPlaying.right, closeTo(colLeft + colW, 0.5));
      expect(titlePlaying.left, lessThan(titlePaused.left));
      expect(heartPlaying.right, greaterThan(heartPaused.right));
      expect(titlePlaying.left, greaterThan(titleRest.left));
      expect(heartPlaying.right, lessThan(heartRest.right));
      expect(
        t.getRect(find.byKey(const ValueKey('tv-np-controls'))),
        rowPaused,
      );
      expect(
        t.getRect(find.byKey(const ValueKey('np-progress-elapsed'))),
        elapsed,
      );
      expect(
        t.getRect(find.byKey(const ValueKey('np-progress-remaining'))),
        remaining,
      );
      for (final e in lyricRects.entries) {
        expect(lyricRect(e.key), e.value, reason: e.key);
      }

      // Scrubber focus: the thumb is fully on screen (not clipped at the
      // bottom edge). From the button row, DOWN focuses the progress line.
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(tvScrubberFocused, isTrue);
      final thumb = t.getRect(find.byKey(const ValueKey('np-progress-thumb')));
      expect(thumb.bottom, lessThanOrEqualTo(h + 0.01));
      expect(thumb.top, greaterThanOrEqualTo(h - 26 - 0.01));
      await press(t, LogicalKeyboardKey.arrowUp);

      // Back hides the controls → back to (1) rest: full-size cover, title
      // and heart at their rest geometry.
      await press(t, LogicalKeyboardKey.escape);
      expect(tvControlsShown, isFalse);
      expect(find.byKey(const ValueKey('np-progress-elapsed')), findsNothing);
      // Cover scale animates back to 1.0 over 300 ms; the chrome fades out
      // over 360 ms.
      await pumpFor(t, 400);
      expect(controlsOpacity(t), 0);
      final back = t.getRect(find.byType(Cover));
      expect(back.left, closeTo(edgeX, 0.5));
      expect(back.top, closeTo(lyricsTop, 0.5));
      expect(back.width, closeTo(restW, 0.5));
      expect(back.center.dx, closeTo(center.dx, 0.01));
      expect(back.center.dy, closeTo(center.dy, 0.01));
      expect(t.getRect(_text('测试歌曲')), titleRest);
      expect(t.getRect(find.byKey(const ValueKey('tv-np-heart'))), heartRest);
      for (final e in lyricRects.entries) {
        expect(lyricRect(e.key), e.value, reason: e.key);
      }
      await t.pump(const Duration(seconds: 3));
    },
  );
  testWidgets(
    'visual states: paused at rest (paused externally, no controls) shrinks the cover to 0.91 from the same centre; focused button is a solid white rounded square with a dark glyph',
    (t) async {
      await open(t);
      final rest = t.getRect(find.byType(Cover));
      final center = rest.center;

      // Paused while the controls stay hidden (e.g. paused from the phone):
      // the cover still shrinks to the paused scale (0.91) from the same
      // centre; no controls appear. Long OK at rest no longer toggles play.
      app.pause();
      await t.pump();
      expect(app.playing, isFalse);
      expect(tvControlsShown, isFalse);
      await pumpFor(t, 400); // cover scale 1.0 → 0.91 (300 ms decelerate)
      final paused = t.getRect(find.byType(Cover));
      expect(paused.width, closeTo(rest.width * tvControlsPausedScale, 0.5));
      expect(paused.center.dx, closeTo(center.dx, 0.01));
      expect(paused.center.dy, closeTo(center.dy, 0.01));

      // Resumed externally: the cover grows back to full size at rest.
      app.play();
      await t.pump();
      expect(app.playing, isTrue);
      expect(tvControlsShown, isFalse);
      await pumpFor(t, 400);
      final playing = t.getRect(find.byType(Cover));
      expect(playing.width, closeTo(rest.width, 0.5));
      await t.pump(const Duration(seconds: 3));

      // Raise the controls by pausing (playing → short OK): now the cover
      // shows the smallest scale (0.91) from the same centre and the
      // controls are shown, focused on Play/Pause.
      await press(t, LogicalKeyboardKey.select);
      expect(app.playing, isFalse);
      expect(tvControlsShown, isTrue);
      await pumpFor(t, 400); // cover scale 1.0 → 0.91 (300 ms decelerate)
      final shownPaused = t.getRect(find.byType(Cover));
      expect(
        shownPaused.width,
        closeTo(rest.width * tvControlsPausedScale, 0.5),
      );
      expect(shownPaused.center.dx, closeTo(center.dx, 0.01));
      expect(shownPaused.center.dy, closeTo(center.dy, 0.01));
      final row = find.byKey(const ValueKey('tv-np-controls'));
      expect(row, findsOneWidget);
      expect(
        find.ancestor(of: row, matching: find.byType(DecoratedBox)),
        findsNothing,
      );
      expect(find.byType(BackdropFilter), findsNothing);

      // Focused = solid white rounded square with a dark glyph (the
      // NpControlButton focused ink is 0xFF141416).
      expect(buttonFill(t, 'tv-np-play').color, white);
      final playGlyph = t.widget<Ico>(
        find.descendant(
          of: find.byKey(const ValueKey('tv-np-play')),
          matching: find.byType(Ico),
        ),
      );
      expect(playGlyph.color, const Color(0xFF141416));
      // Unfocused = translucent white rounded square with a light glyph.
      final nextFill = buttonFill(t, 'tv-np-next');
      expect(nextFill.color, isNot(white));
      expect(nextFill.color!.a, lessThan(1.0));
      final nextGlyph = t.widget<Ico>(
        find.descendant(
          of: find.byKey(const ValueKey('tv-np-next')),
          matching: find.byType(Ico),
        ),
      );
      expect(nextGlyph.color, white);

      // Moving the focus moves the solid fill (the button's focus ink
      // tweens over 140 ms on TV).
      await press(t, LogicalKeyboardKey.arrowRight);
      expect(tvFocusedControl, 'tv-np-next');
      await pumpFor(t, 200);
      expect(buttonFill(t, 'tv-np-next').color, white);
      expect(buttonFill(t, 'tv-np-play').color, isNot(white));
      await t.pump(const Duration(seconds: 8));
    },
  );
  testWidgets(
    'controls row: all six buttons (mode, prev, play, next, 译, queue) are rounded squares that fit inside the artwork column',
    (t) async {
      await open(
        t,
        translation: _enTrans,
        child: TvNowPlaying(onShowQueue: () {}),
      );
      await showControls(t);
      const edgeX = 128.0, restW = 374.4;
      final colLeft = edgeX + restW * (1 - tvControlsShownScale) / 2;
      final columnW = restW * tvControlsShownScale;
      expect(find.byKey(const ValueKey('tv-np-trans')), findsOneWidget);
      expect(find.byKey(const ValueKey('tv-np-queue')), findsOneWidget);
      // No like button in the row, at any size.
      expect(find.byKey(const ValueKey('tv-np-like')), findsNothing);
      for (final id in [
        'tv-np-mode',
        'tv-np-prev',
        'tv-np-play',
        'tv-np-next',
        'tv-np-trans',
        'tv-np-queue',
      ]) {
        expect(find.byKey(ValueKey(id)), findsOneWidget, reason: id);
      }
      final row = t.getRect(find.byKey(const ValueKey('tv-np-controls')));
      expect(row.left, closeTo(colLeft, 0.5));
      expect(row.right, closeTo(colLeft + columnW, 0.5));
      final btn = t.getRect(find.byKey(const ValueKey('tv-np-next')));
      final play = t.getRect(find.byKey(const ValueKey('tv-np-play')));
      expect(btn.width, closeTo(btn.height, 0.01)); // rounded square
      expect(play.width, closeTo(play.height, 0.01));
      expect(btn.width, closeTo(columnW / 6.95, 0.6)); // ≈ 51.2 at 720p
      expect(play.width / btn.width, closeTo(1.15, 0.01)); // slightly larger
      // Corners: 0.22 × size (regular), capped under the cover radius, and
      // always tighter than the artwork's own corner.
      final nextR = buttonFill(t, 'tv-np-next').radius;
      final playR = buttonFill(t, 'tv-np-play').radius;
      expect(nextR, closeTo(btn.width * 0.22, 0.6));
      final coverR = t.widget<Cover>(find.byType(Cover)).r;
      expect(nextR, lessThan(coverR));
      expect(playR, lessThan(coverR));
      // Even, tight spacing between the six buttons (0.16 × button size);
      // the first and last button's outer edges are the row's edges.
      final mode = t.getRect(find.byKey(const ValueKey('tv-np-mode')));
      final prev = t.getRect(find.byKey(const ValueKey('tv-np-prev')));
      final queue = t.getRect(find.byKey(const ValueKey('tv-np-queue')));
      expect(prev.left - mode.right, closeTo(btn.width * 0.16, 0.8));
      expect(mode.left, closeTo(row.left, 0.5));
      expect(queue.right, closeTo(row.right, 0.5));
      expect(find.byKey(const ValueKey('tv-np-like-ring')), findsNothing);
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'fit: six-button row, two-line title and heart fit above the labels at 1280×720 and 1920×1080 (calibrated on controls shown + playing)',
    (t) async {
      const longTitle = 'This Is A Very Long Song Title Two Lines';
      for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
        final tracks = [
          Track(
            title: longTitle,
            artist: '测试歌手',
            album: '测试专辑',
            cover: '',
            seconds: 200,
            ref: m.Track(
              id: 'tv-np-fit-${size.height.toInt()}',
              name: longTitle,
              source: 'test',
              duration: 200000,
            ),
          ),
          ..._tracks.skip(1),
        ];
        await open(
          t,
          size: size,
          tracks: tracks,
          translation: _enTrans,
          child: TvNowPlaying(onShowQueue: () {}),
        );
        final w = size.width, h = size.height;
        final big = (h * 0.072).clamp(38.0, 60.0);
        final slot = big * 1.87;
        final edgeY = (h * 0.075).clamp(40.0, 72.0);
        final lyricsTop = mathMax(edgeY, (h - slot * 5) / 2);
        final edgeX = mathMax(w * 0.10, lyricsTop * 2 / 3).clamp(96.0, 220.0);
        final restC = mathMin(
          h * 0.52,
          mathMin(w * 0.30, h - lyricsTop - edgeY - 150),
        ).clamp(180.0, 420.0);

        // Controls shown + playing (level 3) is the geometry the layout is
        // calibrated on.
        await showControls(t);
        await press(t, LogicalKeyboardKey.select);
        expect(app.playing, isTrue);
        expect(tvControlsShown, isTrue);
        expect(t.takeException(), isNull);
        await pumpFor(t, 400); // settle the cover scale at 0.95 (300 ms)

        final cover = t.getRect(find.byType(Cover));
        const s = tvControlsShownScale;
        final c = cover.width / s; // slot after any two-line fit shrink
        expect(c, lessThanOrEqualTo(restC + 0.5));
        // Cover centred in the fixed slot anchored at the lyric baseline.
        expect(cover.left, closeTo(edgeX + (c - cover.width) / 2, 0.5));
        expect(cover.top, closeTo(lyricsTop + (c - cover.height) / 2, 0.5));
        expect(cover.center.dx, closeTo(edgeX + c / 2, 0.5));
        expect(cover.center.dy, closeTo(lyricsTop + c / 2, 0.5));

        final colLeft = edgeX + c * (1 - s) / 2;
        final colW = c * s;
        final titleRect = t.getRect(_text(longTitle));
        final titleSize = t.widget<CjkText>(_text(longTitle)).style!.fontSize!;
        // Long title wraps to two lines and fits between the cover and the
        // button slot.
        expect(titleRect.height, greaterThan(titleSize * 1.14 * 1.5));
        final heart = t.getRect(find.byKey(const ValueKey('tv-np-heart')));
        expect(heart.height, closeTo(titleSize * 1.15, 0.5));
        expect(heart.right, closeTo(colLeft + colW, 0.5));
        // Centred on the first title line.
        expect(
          heart.center.dy,
          closeTo(titleRect.top + titleSize * 1.14 / 2, 2.0),
        );

        final row = t.getRect(find.byKey(const ValueKey('tv-np-controls')));
        expect(row.left, closeTo(colLeft, 0.5));
        expect(row.right, closeTo(colLeft + colW, 0.5));
        expect(row.top, greaterThan(titleRect.bottom));
        expect(row.top, greaterThan(heart.bottom));
        expect(cover.bottom, lessThan(titleRect.top));
        for (final id in [
          'tv-np-mode',
          'tv-np-prev',
          'tv-np-play',
          'tv-np-next',
          'tv-np-trans',
          'tv-np-queue',
        ]) {
          final r = t.getRect(find.byKey(ValueKey(id)));
          expect(r.left, greaterThanOrEqualTo(row.left - 0.01), reason: id);
          expect(r.right, lessThanOrEqualTo(row.right + 0.01), reason: id);
        }
        final sung = t.getRect(_lyricText('Line two'));
        expect(sung.left, greaterThan(row.right)); // clear of the lyrics
        final lyricsRect = t.getRect(
          find.byKey(const ValueKey('tv-np-lyrics')),
        );
        expect(
          lyricsRect.left,
          closeTo(mathMax(w * 0.47, edgeX + c + 98) - 14, 1.0),
        );
        expect(lyricsRect.right, closeTo(w - 80, 0.5)); // 6.5 % clamped to 80
        final elapsed = t.getRect(
          find.byKey(const ValueKey('np-progress-elapsed')),
        );
        final remaining = t.getRect(
          find.byKey(const ValueKey('np-progress-remaining')),
        );
        expect(elapsed.left, closeTo(16, 0.5));
        expect(remaining.right, closeTo(w - 16, 0.5));
        expect(elapsed.top - row.bottom, greaterThanOrEqualTo(28));
        expect(t.takeException(), isNull);
        await t.pump(const Duration(seconds: 6));
        await app.sources.remove('test');
      }
    },
  );

  testWidgets(
    'heart under the artwork: outline when not liked, solid red when liked; tap toggles with a burst and no disc behind it',
    (t) async {
      await open(t);
      final heart = find.byKey(const ValueKey('tv-np-heart'));
      expect(heart, findsOneWidget);
      final coverRest = t.getRect(find.byType(Cover));
      final heartRect = t.getRect(heart);
      final titleRest = t.getRect(_text('测试歌曲'));
      // Under the artwork, right of the title block, on the title line,
      // flush with the column's right edge (= the artwork's right edge).
      expect(heartRect.top, greaterThan(coverRest.bottom));
      expect(heartRect.left, greaterThanOrEqualTo(titleRest.right - 0.5));
      expect(heartRect.right, closeTo(128 + 374.4, 0.5));
      expect(heartRect.center.dy, closeTo(titleRest.center.dy, 2.0));
      // At least as tall as the song title's text, slightly larger.
      final titleSize = t.widget<CjkText>(_text('测试歌曲')).style!.fontSize!;
      expect(heartRect.height, greaterThanOrEqualTo(titleSize));
      expect(heartRect.height, closeTo(titleSize * 1.15, 0.5));
      // No disc / tray behind it: the NpHeart is a bare painted heart.
      expect(
        find.descendant(of: heart, matching: find.byType(DecoratedBox)),
        findsNothing,
      );
      // Not liked: outline heart (stroke only, no fill).
      expect(heartState(t), 'heart');

      // Pointer tap likes immediately with the burst, never touching playback.
      expect(app.isLiked, isFalse);
      await t.tap(heart);
      await t.pump();
      expect(app.isLiked, isTrue);
      expect(app.playing, isTrue);
      await t.pump(const Duration(milliseconds: 60));
      expect(heartBurst(t), isTrue);
      expect(heartState(t), 'heart-filled'); // solid when liked
      final filled = heartPainter(t);
      expect(filled.liked, isTrue);
      expect(filled.trace, 0); // plain solid heart once the gesture ended
      // The reference reds: #F42850 resting/solid, #FF2442 trace.
      expect(npHeartRed, const Color(0xFFF42850));
      expect(npHeartFillRed, const Color(0xFFFF2442));
      await t.pump(const Duration(milliseconds: 700));
      expect(heartBurst(t), isFalse);

      // With controls shown the heart stays under the title on the right,
      // scaling with the artwork and its right edge flush with the scaled
      // column (0.91 while paused).
      await showControls(t);
      final heartShown = t.getRect(heart);
      final titleShown = t.getRect(_text('测试歌曲'));
      final coverShown = t.getRect(find.byType(Cover));
      final colLeft = 128 + 374.4 * (1 - tvControlsPausedScale) / 2;
      final colW = 374.4 * tvControlsPausedScale;
      expect(heartShown.top, greaterThan(coverShown.bottom));
      expect(heartShown.left, greaterThanOrEqualTo(titleShown.right - 0.5));
      expect(heartShown.center.dy, closeTo(titleShown.center.dy, 2.0));
      expect(heartShown.right, closeTo(colLeft + colW, 0.5));
      expect(
        heartShown.height,
        closeTo(heartRect.height * tvControlsPausedScale, 0.5),
      );
      expect(heartShown.right, lessThan(heartRect.right));

      // Tapping again unlikes without a burst.
      await t.tap(heart);
      await t.pump();
      expect(app.isLiked, isFalse);
      expect(heartState(t), 'heart');
      await t.pump(const Duration(milliseconds: 80));
      expect(heartBurst(t), isFalse);
      await t.pump(const Duration(seconds: 8));
    },
  );
  testWidgets(
    'at rest: short OK pauses and raises the controls; OK on Play/Pause resumes and auto-hides after 5 s',
    (t) async {
      await open(t);
      expect(app.playing, isTrue);

      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.playing, isFalse);
      expect(tvControlsShown, isTrue);
      expect(tvFocusedControl, 'tv-np-play');
      await t.pump(const Duration(seconds: 10));
      expect(tvControlsShown, isTrue); // paused never auto-hides

      // Short OK on the focused Play/Pause button resumes playback.
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.playing, isTrue);
      expect(tvControlsShown, isTrue);
      await t.pump(const Duration(seconds: 3));
      expect(tvControlsShown, isTrue);
      await t.pump(const Duration(seconds: 3)); // 6 s since OK → hidden at 5 s
      expect(tvControlsShown, isFalse);
      // NpChromeFade fades the chrome out over 360 ms.
      await pumpFor(t, 400);
      expect(controlsOpacity(t), 0);
      expect(tvFocusedControl, isNull);

      // Paused at rest → OK plays and shows the controls, which then hide
      // themselves after 5 s.
      await t.sendKeyEvent(LogicalKeyboardKey.select); // hidden: pause + show
      await t.pump();
      expect(app.playing, isFalse);
      expect(tvControlsShown, isTrue);
      await t.sendKeyEvent(LogicalKeyboardKey.select); // play, controls stay
      await t.pump();
      expect(app.playing, isTrue);
      expect(tvControlsShown, isTrue);
      await t.pump(const Duration(seconds: 4));
      expect(tvControlsShown, isTrue);
      await t.pump(const Duration(seconds: 2));
      expect(tvControlsShown, isFalse);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'at rest: LEFT/RIGHT skip tracks once per press, short or long, never raising the controls',
    (t) async {
      await open(t);
      expect(app.index, 0);

      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await waitLyrics(t);
      expect(app.index, 1);
      expect(app.track.title, '第二首歌');

      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await waitLyrics(t);
      expect(app.index, 0);
      expect(app.track.title, '测试歌曲');

      // Holding RIGHT still skips exactly once (repeats are swallowed).
      await t.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await t.pump(const Duration(milliseconds: 200));
      await t.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await t.pump(const Duration(milliseconds: 500));
      await t.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await t.pump(const Duration(milliseconds: 200));
      await t.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await waitLyrics(t);
      expect(app.index, 1);

      expect(tvControlsShown, isFalse);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'at rest: UP/DOWN pick a lyric without touching playback; OK seeks to it',
    (t) async {
      await open(t);
      expect(app.position, 12);
      expect(app.playing, isTrue);

      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump();
      expect(tvLyricSelection, 0);
      expect(find.byKey(const ValueKey('tv-np-lyric-sel')), findsOneWidget);

      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      expect(tvLyricSelection, 1);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      expect(tvLyricSelection, 2);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      expect(tvLyricSelection, 3);
      // Clamped at the last line.
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      expect(tvLyricSelection, 3);

      // Picking only moves the cursor, not the song or the position.
      expect(app.position, 12);
      expect(app.playing, isTrue);
      expect(app.index, 0);
      expect(tvControlsShown, isFalse);

      // OK seeks to the picked line (line four starts at 30 s), clears the
      // pick and leaves playback running without showing the controls.
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.position, 30);
      expect(tvLyricSelection, isNull);
      expect(find.byKey(const ValueKey('tv-np-lyric-sel')), findsNothing);
      expect(app.playing, isTrue);
      expect(tvControlsShown, isFalse);

      // A pick is also dropped by another action (skipping tracks).
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump();
      expect(tvLyricSelection, 2);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await waitLyrics(t);
      expect(tvLyricSelection, isNull);
      expect(tvControlsShown, isFalse);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'at rest: a lyric pick times out after 3 s without input; UP/DOWN restart the timer; OK still seeks',
    (t) async {
      await open(t);
      expect(app.playing, isTrue);

      // Pick a line and wait: 2 s later still picked, after 3.1 s cleared.
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(tvLyricSelection, 2);
      await pumpFor(t, 2000, step: 200);
      expect(tvLyricSelection, 2);
      expect(find.byKey(const ValueKey('tv-np-lyric-sel')), findsOneWidget);
      await pumpFor(t, 1200, step: 100); // 3.2 s
      expect(tvLyricSelection, isNull);
      expect(find.byKey(const ValueKey('tv-np-lyric-sel')), findsNothing);
      expect(app.position, 12); // only the pick cleared
      expect(app.playing, isTrue);

      // Every UP/DOWN restarts the 3 s timer: pick, wait 2 s, move again,
      // wait 2 s → still picked; 3.1 s after the last move → cleared.
      await press(t, LogicalKeyboardKey.arrowUp);
      expect(tvLyricSelection, 0);
      await pumpFor(t, 2000, step: 200);
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(tvLyricSelection, 1);
      await pumpFor(t, 2000, step: 200);
      expect(tvLyricSelection, 1);
      await pumpFor(t, 1200, step: 100);
      expect(tvLyricSelection, isNull);

      // OK before the timeout seeks to the picked line and clears the pick.
      await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(tvLyricSelection, 3);
      await pumpFor(t, 1000, step: 100);
      await press(t, LogicalKeyboardKey.select);
      expect(app.position, 30);
      expect(tvLyricSelection, isNull);
      expect(app.playing, isTrue);
      // The cleared timer does not fire later.
      await pumpFor(t, 3500, step: 200);
      expect(tvLyricSelection, isNull);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'lyrics viewport: at rest the sung line is top-aligned with the cover top; a pick centres the picked line with the backdrop, then the 3 s timeout slides back to top-aligned',
    (t) async {
      await open(t);
      const h = 720.0;
      final coverTop = t.getRect(find.byType(Cover)).top;
      expect(coverTop, closeTo(117.65, 0.5));

      // Rest: singing line 1 sits half a line height below the cover top;
      // the historical line above stays in the waterfall; the following
      // lines sit below.
      final sungTop = t.getRect(_lyricText('Line two')).top;
      final restTop =
          coverTop +
          50.4 * NpLyricsView.mainLineHeight * NpLyricsView.restDropFactor;
      expect(sungTop, closeTo(restTop, 1.0));
      expect(_lyricText('Line one'), findsOneWidget);
      expect(t.getRect(_lyricText('Line one')).top, lessThan(sungTop));
      expect(t.getRect(_lyricText('Line three')).top, greaterThan(sungTop));
      final active = _karaoke('Line two')!;
      final next = t.widget<CjkText>(_text('Line three'));
      final activeSize = NpLyricsView.activeMainSizeFor(h);
      expect(active.style.fontSize, closeTo(activeSize, 0.01));
      expect(
        next.style!.fontSize,
        closeTo(activeSize * NpLyricsView.neighbourScale, 0.01),
      );
      expect(find.byKey(const ValueKey('np-lyrics-active')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-lyrics-picked')), findsNothing);

      // Pick DOWN from the anchor line 1 → line 2: the picked line becomes
      // the anchor, centred vertically in the view, with the rounded
      // backdrop + accent marker (240 ms tween).
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(tvLyricSelection, 2);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('np-lyrics-picked')), findsOneWidget);
      expect(find.byKey(const ValueKey('tv-np-lyric-sel')), findsOneWidget);
      final view = t.getRect(find.byKey(const ValueKey('tv-np-lyrics')));
      final pickedRow = t.getRect(find.byKey(const ValueKey('np-lyric-2')));
      expect(pickedRow.center.dy, closeTo(view.top + h * 0.5, 2.0));
      // Context above the picked line is visible in pick mode.
      expect(_lyricText('Line one'), findsOneWidget);
      expect(t.getRect(_lyricText('Line one')).top, lessThan(pickedRow.top));
      final backdrop = t.getRect(
        find.byKey(const ValueKey('np-lyrics-picked')),
      );
      expect(backdrop.top, closeTo(pickedRow.top - 8, 0.5));
      expect(backdrop.bottom, closeTo(pickedRow.bottom + 8, 0.5));
      expect(backdrop.left, closeTo(view.left, 0.5));
      expect(backdrop.right, closeTo(view.right, 0.5));

      // Timeout (3 s without input): the pick clears and the viewport slides
      // back to the top-aligned rest offset.
      await pumpFor(t, 3100, step: 100);
      expect(tvLyricSelection, isNull);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('tv-np-lyric-sel')), findsNothing);
      expect(find.byKey(const ValueKey('np-lyrics-picked')), findsNothing);
      expect(t.getRect(_lyricText('Line two')).top, closeTo(sungTop, 0.01));
      expect(
        _lyricText('Line one'),
        findsOneWidget,
      ); // waterfall stays populated
      expect(
        t.getRect(_lyricText('Line one')).top,
        lessThan(t.getRect(_lyricText('Line two')).top),
      );
      expect(app.playing, isTrue);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'lyrics viewport: before the first timestamp the prelude dots row anchors at the rest slot and line 0 follows in the neighbour style',
    (t) async {
      // Position 3 s is before the first timestamp (0:25 / 0:40).
      t.view.physicalSize = const Size(1280, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      app.sources.add(
        _LyricsSource('[00:25.00]First later\n[00:40.00]Second later'),
      );
      app.playList(const [
        Track(
          title: 'Intro',
          artist: 'A',
          album: 'B',
          cover: '',
          seconds: 90,
          ref: m.Track(
            id: 'tv-np-intro',
            name: 'Intro',
            source: 'test',
            duration: 90000,
          ),
        ),
      ]);
      app.position = 3;
      tvLayout = true;
      await t.pumpWidget(appFor(app, child: const TvNowPlaying()));
      await waitLyrics(t);
      await t.pump(const Duration(milliseconds: 300));
      app.openNowPlaying(NpTab.lyrics);
      await settle(t);
      expect(app.lyricIndex, -1);
      // r11: before the first line the prelude "· · ·" row is the karaoke
      // anchor at the rest slot (restDrop line-heights below the cover top);
      // line 0 follows below it as a regular neighbour row.
      expect(find.byKey(const ValueKey('np-lyrics-prelude')), findsOneWidget);
      expect(
        t.getRect(find.byKey(const ValueKey('np-lyrics-prelude'))).top,
        closeTo(
          117.65 +
              50.4 * NpLyricsView.mainLineHeight * NpLyricsView.restDropFactor,
          1.0,
        ),
      );
      final first = _lyricStyleOf(t, 'First later');
      expect(
        first.fontSize,
        closeTo(
          NpLyricsView.activeMainSizeFor(720) * NpLyricsView.neighbourScale,
          0.01,
        ),
      );
      expect(
        t.getRect(_lyricText('First later')).top,
        greaterThan(
          t.getRect(find.byKey(const ValueKey('np-lyrics-prelude'))).bottom,
        ),
      );
      expect(_lyricText('Second later'), findsOneWidget);
      expect(
        t.getRect(_lyricText('Second later')).top,
        greaterThan(t.getRect(_lyricText('First later')).bottom),
      );
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'at rest: long OK no longer toggles play/pause — 550–800 ms does nothing; past 800 ms the like overlay takes over (release cancels)',
    (t) async {
      await open(t);
      expect(app.playing, isTrue);

      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump();
      expect(tvLyricSelection, 0);

      // 650 ms: past the long-press threshold, before the 800 ms gate.
      await hold(t, LogicalKeyboardKey.select, ms: 650);
      expect(app.playing, isTrue); // no longer toggles play/pause
      expect(tvLyricSelection, 0); // pick untouched
      expect(tvControlsShown, isFalse);
      expect(find.byKey(const ValueKey('tv-np-like-overlay')), findsNothing);
      expect(app.isLiked, isFalse);

      // Hold past the gate: the overlay fades in, the small heart hides, the
      // lyric pick drops and the big heart starts tracing — playback keeps
      // playing.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await pumpFor(t, 800, step: 50);
      expect(tvLikeProgress, 0); // exactly at the gate, not started yet
      await pumpFor(t, 100, step: 50);
      expect(find.byKey(const ValueKey('tv-np-like-overlay')), findsOneWidget);
      expect(tvLikeOverlayAppear, greaterThan(0));
      expect(tvLikeProgress, greaterThan(0));
      expect(tvLikeProgress, lessThan(0.15));
      expect(tvLikeFocused, isTrue);
      expect(tvLyricSelection, isNull);
      expect(app.playing, isTrue);
      expect(app.isLiked, isFalse);
      expect(find.byType(BackdropFilter), findsOneWidget); // frosted lens
      final big = overlayHeartPainter(t)!;
      expect(big.clockwise, isTrue); // liking → clockwise
      expect(big.liked, isFalse);
      expect(big.trace, greaterThan(0));
      expect(smallHeartOpacity(t), lessThan(0.6));
      // Fade-in completes: small heart fully hidden.
      await pumpFor(t, 150, step: 50);
      expect(tvLikeOverlayAppear, 1.0);
      expect(smallHeartOpacity(t), 0);

      // Release before completion: overlay fades out, nothing toggled,
      // playback untouched, controls stay hidden.
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.isLiked, isFalse);
      expect(app.playing, isTrue);
      expect(tvLikeProgress, 0);
      expect(tvLikeFocused, isFalse);
      await pumpFor(t, 300, step: 50);
      expect(find.byKey(const ValueKey('tv-np-like-overlay')), findsNothing);
      expect(smallHeartOpacity(t), 1.0);
      expect(tvControlsShown, isFalse);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'controls row: focus starts on play/pause; LEFT/RIGHT move focus without skipping and stop at the ends',
    (t) async {
      await open(t);
      await showControls(t);
      expect(tvFocusedControl, 'tv-np-play');

      // No translations, no queue: mode · prev · play · next.
      await press(t, LogicalKeyboardKey.arrowRight);
      expect(tvFocusedControl, 'tv-np-next');
      // RIGHT at the last button stays.
      await press(t, LogicalKeyboardKey.arrowRight);
      expect(tvFocusedControl, 'tv-np-next');
      expect(find.byKey(const ValueKey('tv-np-like')), findsNothing);

      await press(t, LogicalKeyboardKey.arrowLeft);
      expect(tvFocusedControl, 'tv-np-play');
      await press(t, LogicalKeyboardKey.arrowLeft);
      expect(tvFocusedControl, 'tv-np-prev');
      await press(t, LogicalKeyboardKey.arrowLeft);
      expect(tvFocusedControl, 'tv-np-mode');
      // LEFT at the first button stays.
      await press(t, LogicalKeyboardKey.arrowLeft);
      expect(tvFocusedControl, 'tv-np-mode');

      // None of that skipped a track or changed the position.
      expect(app.index, 0);
      expect(app.position, 12);
      expect(app.playing, isFalse);
      expect(tvControlsShown, isTrue);
      await t.pump(const Duration(seconds: 8));
    },
  );
  testWidgets(
    'controls row: long LEFT/RIGHT skip tracks once and leave the focus where it was',
    (t) async {
      await open(t);
      await showControls(t);
      await press(t, LogicalKeyboardKey.arrowRight);
      expect(tvFocusedControl, 'tv-np-next');

      await t.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await t.pump(const Duration(milliseconds: 200));
      await t.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await t.pump(const Duration(milliseconds: 500));
      await t.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await waitLyrics(t);
      expect(app.index, 1);
      expect(tvControlsShown, isTrue);
      expect(tvFocusedControl, 'tv-np-next');
      // The skip resumed playback; pause (external) so the controls stay put.
      app.pause();
      await t.pump();

      await hold(t, LogicalKeyboardKey.arrowLeft, ms: 650);
      await waitLyrics(t);
      expect(app.index, 0);
      expect(tvFocusedControl, 'tv-np-next');
      app.pause();
      await t.pump();
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'controls: spatial vertical focus — row ↑ → heart (rounded-rect focus block), row ↓ → scrubber, heart ↓ → row, scrubber ↑ → row, outer edges stop',
    (t) async {
      await open(t);
      await showControls(t);
      await press(t, LogicalKeyboardKey.arrowRight);
      expect(tvFocusedControl, 'tv-np-next');
      expect(tvHeartFocused, isFalse);
      // No focus block around the heart while it is not focused.
      expect(find.byKey(const ValueKey('tv-np-heart-focus')), findsNothing);

      // UP on the row → the heart under the title (HeartZone): rounded-rect
      // highlight with the accent border + tint appears, the row loses its
      // solid fill.
      await press(t, LogicalKeyboardKey.arrowUp);
      expect(tvHeartFocused, isTrue);
      expect(tvFocusedControl, 'heart');
      expect(tvScrubberFocused, isFalse);
      await pumpFor(t, 200, step: 50); // 140 ms focus-block fade
      final block = find.byKey(const ValueKey('tv-np-heart-focus'));
      expect(block, findsOneWidget);
      final deco = t.widget<DecoratedBox>(block).decoration as BoxDecoration;
      expect(deco.borderRadius, BorderRadius.circular(10));
      expect(deco.color, accent.withValues(alpha: 0.16));
      final border = deco.border! as Border;
      expect(border.top.color, accent.withValues(alpha: 0.95));
      expect(border.top.width, 2);
      final heartRect = t.getRect(find.byKey(const ValueKey('tv-np-heart')));
      final blockRect = t.getRect(block);
      expect(blockRect.left, closeTo(heartRect.left - 6, 0.5));
      expect(blockRect.right, closeTo(heartRect.right + 6, 0.5));
      expect(blockRect.top, closeTo(heartRect.top - 6, 0.5));
      expect(blockRect.bottom, closeTo(heartRect.bottom + 6, 0.5));
      // The button row is no longer focused (no solid white fill).
      await pumpFor(t, 200, step: 50);
      expect(buttonFill(t, 'tv-np-play').color, isNot(white));
      expect(buttonFill(t, 'tv-np-next').color, isNot(white));

      // LEFT/RIGHT do nothing on the heart (no focus move, no skip).
      await press(t, LogicalKeyboardKey.arrowRight);
      expect(tvFocusedControl, 'heart');
      await press(t, LogicalKeyboardKey.arrowLeft);
      expect(tvFocusedControl, 'heart');
      expect(app.index, 0);

      // UP at the top edge stays on the heart.
      await press(t, LogicalKeyboardKey.arrowUp);
      expect(tvHeartFocused, isTrue);

      // DOWN returns to the button row, remembering the focused button; the
      // focus block fades out.
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(tvHeartFocused, isFalse);
      expect(tvFocusedControl, 'tv-np-next');
      await pumpFor(t, 200, step: 50);
      expect(find.byKey(const ValueKey('tv-np-heart-focus')), findsNothing);
      expect(buttonFill(t, 'tv-np-next').color, white);

      // DOWN on the row → the persistent bottom progress line is focused.
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(tvScrubberFocused, isTrue);
      expect(tvFocusedControl, 'scrubber');
      expect(find.byKey(const ValueKey('np-progress-thumb')), findsOneWidget);
      // The line stays visible with its time labels while focused.
      expect(find.byKey(const ValueKey('tv-np-progress')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-progress-elapsed')), findsOneWidget);

      // DOWN at the bottom edge stays on the line.
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(tvScrubberFocused, isTrue);
      expect(tvHeartFocused, isFalse);

      // UP returns to the remembered button.
      await press(t, LogicalKeyboardKey.arrowUp);
      expect(tvScrubberFocused, isFalse);
      expect(tvFocusedControl, 'tv-np-next');
      expect(find.byKey(const ValueKey('np-progress-thumb')), findsNothing);
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'heart zone: short OK toggles like with a burst (and again unlikes) without activating the row',
    (t) async {
      await open(t);
      await showControls(t);
      expect(app.isLiked, isFalse);
      await press(t, LogicalKeyboardKey.arrowUp); // row → heart
      expect(tvHeartFocused, isTrue);
      await press(t, LogicalKeyboardKey.select);
      expect(app.isLiked, isTrue);
      expect(app.playing, isFalse); // Play/Pause not activated
      await t.pump(const Duration(milliseconds: 80));
      expect(heartBurst(t), isTrue);
      await pumpFor(t, 600, step: 50);
      expect(heartBurst(t), isFalse);
      expect(heartState(t), 'heart-filled');
      expect(tvHeartFocused, isTrue);
      // Short OK again unlikes without a burst.
      await press(t, LogicalKeyboardKey.select);
      expect(app.isLiked, isFalse);
      await t.pump(const Duration(milliseconds: 80));
      expect(heartBurst(t), isFalse);
      expect(heartState(t), 'heart');
      expect(tvControlsShown, isTrue);
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'scrubber: short LEFT/RIGHT seek ±5 s on release; long press skips; short OK is a no-op',
    (t) async {
      await open(t);
      await showControls(t);
      await press(t, LogicalKeyboardKey.arrowDown); // row ↓ → scrubber
      expect(tvScrubberFocused, isTrue);

      app.position = 20;
      await t.pump();
      // A held LEFT does not seek first; on release before the threshold it
      // seeks −5 s.
      await t.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
      await t.pump(const Duration(milliseconds: 300));
      expect(app.position, 20);
      await t.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
      await t.pump();
      expect(app.position, 15);
      expect(app.index, 0);

      await press(t, LogicalKeyboardKey.arrowRight);
      expect(app.position, 20);
      expect(app.index, 0);

      // OK short on the scrubber does nothing.
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.playing, isFalse);
      expect(tvScrubberFocused, isTrue);

      // Holding RIGHT on the scrubber steps to the next track instead of
      // seeking, and keeps the focus on the line.
      await t.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await t.pump(const Duration(milliseconds: 650));
      await t.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await waitLyrics(t);
      expect(app.index, 1);
      expect(app.position, 0);
      expect(tvScrubberFocused, isTrue);
      app.pause();
      await t.pump();

      await hold(t, LogicalKeyboardKey.arrowLeft, ms: 650);
      await waitLyrics(t);
      expect(app.index, 0);
      expect(tvScrubberFocused, isTrue);
      app.pause();
      await t.pump();
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'like gesture: a short OK press activates the focused button and never toggles like (even with animations disabled)',
    (t) async {
      // Reproduces the TV: the system reports animations disabled, so an
      // AnimationController with the default behaviour would finish at 5 %
      // duration. The like gate is timer-driven and the overlay / trace
      // controllers use AnimationBehavior.preserve, so a short press can
      // never like and the gesture plays at full speed.
      t.binding.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        t.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );

      await open(t);
      await showControls(t);
      expect(app.playing, isFalse);
      expect(tvFocusedControl, 'tv-np-play');

      // 250 ms press on Play/Pause: plays, no trace, no like, no burst.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await t.pump(const Duration(milliseconds: 250));
      expect(tvLikeProgress, 0);
      expect(heartState(t), 'heart');
      expect(app.isLiked, isFalse);
      expect(find.byKey(const ValueKey('tv-np-like-overlay')), findsNothing);
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.playing, isTrue);
      expect(app.isLiked, isFalse);
      expect(heartBurst(t), isFalse);
      expect(tvControlsShown, isTrue);
      app.pause();
      await t.pump();

      // There is no like button in the row: play · next is the end.
      expect(find.byKey(const ValueKey('tv-np-like')), findsNothing);
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'like gesture: 800 ms gate — a release before the gate does nothing; past the gate the overlay traces the big heart (clockwise for liking) and a release cancels',
    (t) async {
      await open(t);
      await showControls(t);
      expect(app.playing, isFalse);

      // 600 ms hold: past the long-press threshold, before the 800 ms gate.
      await hold(t, LogicalKeyboardKey.select, ms: 600, steps: 6);
      expect(app.isLiked, isFalse);
      expect(app.playing, isFalse); // focused Play/Pause not activated
      expect(tvLikeProgress, 0);
      expect(heartState(t), 'heart');
      expect(find.byKey(const ValueKey('tv-np-like-overlay')), findsNothing);

      // 750 ms hold: still inside the gate (nothing visible, no like).
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await pumpFor(t, 750, step: 50);
      expect(tvLikeProgress, 0);
      expect(heartState(t), 'heart');
      expect(find.byKey(const ValueKey('tv-np-like-overlay')), findsNothing);
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.isLiked, isFalse);
      expect(app.playing, isFalse); // 550–800 ms release does nothing

      // Hold past the gate: at 800 ms the overlay starts fading in and the
      // big heart begins tracing clockwise over the next 2 s.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await pumpFor(t, 750, step: 50);
      expect(tvLikeProgress, 0);
      expect(heartState(t), 'heart');
      expect(find.byKey(const ValueKey('tv-np-like-overlay')), findsNothing);
      await pumpFor(t, 150, step: 50); // 900 ms
      expect(tvLikeProgress, greaterThan(0));
      expect(tvLikeProgress, lessThan(0.1));
      expect(tvLikeFocused, isTrue);
      expect(app.isLiked, isFalse);
      final ov = find.byKey(const ValueKey('tv-np-like-overlay'));
      expect(ov, findsOneWidget);
      expect(tvLikeOverlayAppear, greaterThan(0.3));
      expect(smallHeartOpacity(t), lessThan(0.7)); // small heart hides
      final big = overlayHeartPainter(t)!;
      expect(big.clockwise, isTrue); // liking traces clockwise
      expect(big.liked, isFalse);
      expect(big.trace, closeTo(tvLikeProgress, 0.001));
      expect(big.burst, 0);
      // No outer ring / frame: the frosted lens is the only BackdropFilter.
      expect(find.byKey(const ValueKey('tv-np-like-ring')), findsNothing);
      expect(find.byType(BackdropFilter), findsOneWidget);
      // Fade-in completes: overlay at 1, small heart fully hidden.
      await pumpFor(t, 150, step: 50); // ~1.05 s
      expect(tvLikeOverlayAppear, 1.0);
      expect(smallHeartOpacity(t), 0);
      // Released during the trace: cancelled, no like, no activation.
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(tvLikeProgress, 0);
      expect(app.isLiked, isFalse);
      expect(app.playing, isFalse);
      expect(heartState(t), 'heart');
      expect(tvLikeFocused, isFalse);
      // Overlay fades out (220 ms) and the small heart comes back.
      await pumpFor(t, 300, step: 50);
      expect(ov, findsNothing);
      expect(smallHeartOpacity(t), 1.0);
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'like gesture: holding 3.0 s (0.8 s gate + 2 s trace) likes once — overlay shows the solid heart + burst, then fades; holding again unlikes counter-clockwise',
    (t) async {
      await open(t);
      await showControls(t);
      expect(app.playing, isFalse);
      expect(app.isLiked, isFalse);

      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await pumpFor(t, 1400, step: 50); // gate at 0.8 s, tracing 0.6 s
      expect(tvLikeProgress, greaterThan(0.2));
      expect(tvLikeProgress, lessThan(0.4));
      expect(app.isLiked, isFalse);
      final big0 = overlayHeartPainter(t)!;
      expect(big0.clockwise, isTrue);
      expect(big0.liked, isFalse);
      expect(big0.trace, closeTo(tvLikeProgress, 0.001));
      expect(find.byKey(const ValueKey('tv-np-like-overlay')), findsOneWidget);
      expect(smallHeartOpacity(t), 0);

      await pumpFor(t, 1500, step: 50); // 2.9 s → completed at 2.8 s
      expect(app.isLiked, isTrue);
      expect(app.playing, isFalse); // long OK never toggles play
      expect(tvLikeProgress, 0);
      expect(heartState(t), 'heart-filled'); // small heart solid (hidden now)
      // Overlay still up for its 350 ms hold: big heart solid + burst.
      final ov = find.byKey(const ValueKey('tv-np-like-overlay'));
      expect(ov, findsOneWidget);
      final big = overlayHeartPainter(t)!;
      expect(big.liked, isTrue);
      expect(big.trace, 0);
      expect(big.burst, greaterThan(0));
      expect(big.burst, lessThan(1));
      // Releasing afterwards does not activate the focused button either.
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.isLiked, isTrue);
      expect(app.playing, isFalse);
      // After hold (350 ms) + fade (220 ms) the overlay is gone and the small
      // heart is back (solid, liked), burst finished.
      await pumpFor(t, 700, step: 50);
      expect(ov, findsNothing);
      expect(smallHeartOpacity(t), 1.0);
      expect(heartState(t), 'heart-filled');
      expect(heartBurst(t), isFalse);
      expect(tvControlsShown, isTrue);
      expect(app.isLiked, isTrue);

      // Liked track: hold again → the overlay traces COUNTER-CLOCKWISE, the
      // solid fill drains, then unlikes without a burst.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await pumpFor(t, 1500, step: 50);
      expect(tvLikeProgress, greaterThan(0.2));
      expect(tvLikeProgress, lessThan(0.5));
      expect(app.isLiked, isTrue); // not yet toggled
      final big2 = overlayHeartPainter(t)!;
      expect(big2.clockwise, isFalse); // unliking → counter-clockwise
      expect(big2.liked, isTrue);
      expect(big2.grey, isTrue); // r8: the cancel-like big heart is grey
      expect(big2.trace, closeTo(tvLikeProgress, 0.001));
      await pumpFor(t, 1400, step: 50); // 2.9 s → completed at 2.8 s
      expect(app.isLiked, isFalse);
      expect(tvLikeProgress, 0);
      expect(heartState(t), 'heart'); // back to the outline
      // The completed cancel keeps the grey resting outline during the hold.
      final bigDone = overlayHeartPainter(t)!;
      expect(bigDone.grey, isTrue);
      expect(bigDone.liked, isFalse);
      expect(bigDone.trace, 0);
      expect(bigDone.clockwise, isFalse);
      await t.pump(const Duration(milliseconds: 200));
      expect(heartBurst(t), isFalse);
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      await pumpFor(t, 700, step: 50);
      expect(find.byKey(const ValueKey('tv-np-like-overlay')), findsNothing);
      expect(smallHeartOpacity(t), 1.0);
      // After the overlay has closed the small heart is red again
      // (clockwise: true for the resting unliked heart).
      final small = t.widget<NpHeart>(
        find.byKey(const ValueKey('tv-np-heart')),
      );
      expect(small.grey, isFalse);
      expect(small.clockwise, isTrue);
      expect(tvControlsShown, isTrue);
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'like gesture: also works on the scrubber and on the heart; cancels on focus change, arrow keys and Back',
    (t) async {
      await open(t);
      await showControls(t);

      // On the scrubber: hold OK 3.0 s → likes, focus stays on the line.
      await press(t, LogicalKeyboardKey.arrowDown); // row ↓ → scrubber
      expect(tvScrubberFocused, isTrue);
      await hold(t, LogicalKeyboardKey.select, ms: 3000, steps: 30);
      expect(app.isLiked, isTrue);
      expect(tvScrubberFocused, isTrue);
      expect(app.playing, isFalse);
      expect(heartState(t), 'heart-filled');
      // Unlike again.
      await hold(t, LogicalKeyboardKey.select, ms: 3000, steps: 30);
      expect(app.isLiked, isFalse);
      expect(heartState(t), 'heart');
      expect(tvScrubberFocused, isTrue);
      expect(app.playing, isFalse);

      // Moving focus mid-hold cancels the gesture and the pending press.
      await press(t, LogicalKeyboardKey.arrowUp); // scrubber ↑ → row
      expect(tvFocusedControl, 'tv-np-play');
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await pumpFor(t, 300, step: 50);
      expect(heartState(t), 'heart');
      await press(t, LogicalKeyboardKey.arrowRight); // play → next (cancels)
      expect(tvFocusedControl, 'tv-np-next');
      await pumpFor(t, 1400, step: 100);
      expect(tvLikeProgress, 0);
      expect(app.isLiked, isFalse);
      expect(find.byKey(const ValueKey('tv-np-like-overlay')), findsNothing);
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      // The release did not activate the newly focused Next button either.
      expect(app.index, 0);
      expect(app.playing, isFalse);

      // A direction key mid-trace (past the gate) also cancels the gesture.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await pumpFor(t, 1100, step: 100);
      expect(tvLikeProgress, greaterThan(0));
      expect(find.byKey(const ValueKey('tv-np-like-overlay')), findsOneWidget);
      await press(t, LogicalKeyboardKey.arrowLeft); // cancels; next → play
      expect(tvFocusedControl, 'tv-np-play');
      expect(tvLikeProgress, 0);
      await pumpFor(t, 2500, step: 100); // still physically held: no like
      expect(app.isLiked, isFalse);
      expect(find.byKey(const ValueKey('tv-np-like-overlay')), findsNothing);
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.isLiked, isFalse);
      expect(app.playing, isFalse); // release did not activate any button

      // Back mid-hold (in the trace) hides the controls and cancels the like.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await pumpFor(t, 1100, step: 100);
      expect(tvLikeProgress, greaterThan(0));
      expect(heartState(t), 'trace');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(tvControlsShown, isFalse);
      await pumpFor(t, 2500, step: 100);
      expect(app.isLiked, isFalse);
      expect(find.byKey(const ValueKey('tv-np-like-overlay')), findsNothing);
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.isLiked, isFalse);
      expect(tvControlsShown, isFalse);
      await t.pump(const Duration(seconds: 3));

      // From the heart zone: holding OK ≥ 800 ms runs the same gesture.
      // (Controls hidden + paused: a short OK resumes playback and shows
      // them, focused on Play/Pause.)
      await press(t, LogicalKeyboardKey.select);
      expect(tvControlsShown, isTrue);
      expect(app.playing, isTrue);
      await press(t, LogicalKeyboardKey.arrowUp); // row ↑ → heart
      expect(tvHeartFocused, isTrue);
      await hold(t, LogicalKeyboardKey.select, ms: 3000, steps: 30);
      expect(app.isLiked, isTrue);
      expect(tvHeartFocused, isTrue);
      expect(app.playing, isTrue); // long OK never toggles play
      await hold(t, LogicalKeyboardKey.select, ms: 3000, steps: 30);
      expect(app.isLiked, isFalse);
      expect(tvHeartFocused, isTrue);
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'like gesture: a track change mid-hold cancels (no like on the next track)',
    (t) async {
      await open(t);
      await showControls(t);
      // Into the trace (past the 0.8 s gate), then switch tracks externally.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await pumpFor(t, 1100, step: 100);
      expect(tvLikeProgress, greaterThan(0));
      app.next();
      await waitLyrics(t);
      expect(app.index, 1);
      app.pause();
      await t.pump();
      expect(tvLikeProgress, 0);
      expect(tvControlsShown, isTrue);
      // The overlay fades out (220 ms).
      await pumpFor(t, 300, step: 50);
      expect(find.byKey(const ValueKey('tv-np-like-overlay')), findsNothing);
      // Still held on the new track: neither the pending like nor a button
      // activation fires.
      await pumpFor(t, 2500, step: 100);
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.isLiked, isFalse);
      expect(app.playing, isFalse);
      expect(tvControlsShown, isTrue);
      await t.pump(const Duration(seconds: 8));
    },
  );
  testWidgets('short OK activates the focused button: mode, prev, next, play', (
    t,
  ) async {
    await open(t);
    await showControls(t);

    // mode: repeat all → repeat one.
    await press(t, LogicalKeyboardKey.arrowLeft);
    await press(t, LogicalKeyboardKey.arrowLeft);
    expect(tvFocusedControl, 'tv-np-mode');
    expect(app.repeatMode, LoopMode.all);
    await press(t, LogicalKeyboardKey.select);
    expect(app.repeatMode, LoopMode.one);

    // next button skips forward; focus stays on it.
    await press(t, LogicalKeyboardKey.arrowRight); // mode → prev
    await press(t, LogicalKeyboardKey.arrowRight); // prev → play
    await press(t, LogicalKeyboardKey.arrowRight); // play → next
    expect(tvFocusedControl, 'tv-np-next');
    await press(t, LogicalKeyboardKey.select);
    await waitLyrics(t);
    expect(app.index, 1);
    expect(tvFocusedControl, 'tv-np-next');
    app.pause();
    await t.pump();

    // prev button goes back.
    await press(t, LogicalKeyboardKey.arrowLeft); // next → play
    await press(t, LogicalKeyboardKey.arrowLeft); // play → prev
    expect(tvFocusedControl, 'tv-np-prev');
    await press(t, LogicalKeyboardKey.select);
    await waitLyrics(t);
    expect(app.index, 0);
    app.pause();
    await t.pump();

    // The row ends at next: no like button.
    await press(t, LogicalKeyboardKey.arrowRight); // prev → play
    await press(t, LogicalKeyboardKey.arrowRight); // play → next
    await press(t, LogicalKeyboardKey.arrowRight); // clamped at next
    expect(tvFocusedControl, 'tv-np-next');
    expect(app.isLiked, isFalse);
    await t.pump(const Duration(seconds: 8));
  });
  testWidgets('queue button opens the queue sheet via the host callback', (
    t,
  ) async {
    var queue = 0;
    await open(t, child: TvNowPlaying(onShowQueue: () => queue++));
    await showControls(t);
    expect(find.byKey(const ValueKey('tv-np-trans')), findsNothing);
    // mode · prev · play · next · queue.
    await press(t, LogicalKeyboardKey.arrowRight); // play → next
    await press(t, LogicalKeyboardKey.arrowRight); // next → queue
    expect(tvFocusedControl, 'tv-np-queue');
    await press(t, LogicalKeyboardKey.select);
    expect(queue, 1);
    expect(tvControlsShown, isTrue);
    await t.pump(const Duration(seconds: 8));
  });
  testWidgets(
    'auto-hide: restarts on every key while playing; paused keeps the controls forever',
    (t) async {
      await open(t);
      await showControls(t);
      await t.pump(const Duration(seconds: 8));
      expect(tvControlsShown, isTrue);

      // Resume via the focused Play/Pause button: playing arms the timer.
      await press(t, LogicalKeyboardKey.select);
      expect(app.playing, isTrue);
      await t.pump(const Duration(seconds: 3));
      expect(tvControlsShown, isTrue);
      // A key press restarts the 5 s timer (focus move, still playing).
      await press(t, LogicalKeyboardKey.arrowRight);
      expect(app.playing, isTrue);
      await t.pump(const Duration(seconds: 3)); // 6 s since Play, 3 s since key
      expect(tvControlsShown, isTrue);
      await t.pump(const Duration(seconds: 3)); // 6 s since key → hidden
      expect(tvControlsShown, isFalse);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'auto-hide: a pointer interaction on the progress line also restarts the timer',
    (t) async {
      await open(t);
      await press(t, LogicalKeyboardKey.select); // pause + controls
      expect(tvControlsShown, isTrue);
      await press(t, LogicalKeyboardKey.select); // focused play resumes
      expect(app.playing, isTrue);
      await t.pump(const Duration(seconds: 3));
      // Tap the persistent line at 50%: seeks and restarts the timer.
      await t.tapAt(const Offset(640, 711));
      await t.pump();
      expect(app.position, closeTo(100, 0.5));
      await t.pump(const Duration(seconds: 3));
      expect(tvControlsShown, isTrue);
      await t.pump(const Duration(seconds: 3));
      expect(tvControlsShown, isFalse);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets('Back hook: hides the controls, else drops a lyric pick', (
    t,
  ) async {
    await open(t);
    expect(hideTvControls(), isFalse);

    // A lyric pick is consumed first so Back does not leave the page.
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump();
    expect(tvLyricSelection, 2);
    expect(hideTvControls(), isTrue);
    await t.pump();
    expect(tvLyricSelection, isNull);
    expect(hideTvControls(), isFalse);

    // Visible controls are hidden by Back and by Escape.
    expect(showTvControls(), isTrue);
    await t.pump();
    expect(tvControlsShown, isTrue);
    expect(tvFocusedControl, 'tv-np-play');
    expect(hideTvControls(), isTrue);
    await t.pump();
    expect(tvControlsShown, isFalse);
    expect(tvScrubberFocused, isFalse);
    expect(tvFocusedControl, isNull);

    expect(showTvControls(), isTrue);
    await t.pump();
    expect(toggleTvControls(), isTrue);
    await t.pump();
    expect(tvControlsShown, isFalse);

    expect(showTvControls(), isTrue);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(tvControlsShown, isFalse);
    // hideTvControls is idempotent while nothing is up.
    expect(hideTvControls(), isFalse);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('control buttons respond to pointer taps', (t) async {
    var queue = 0;
    await open(t, child: TvNowPlaying(onShowQueue: () => queue++));
    await press(t, LogicalKeyboardKey.select); // controls up (paused)
    expect(tvControlsShown, isTrue);
    expect(app.playing, isFalse);

    await t.tap(find.byKey(const ValueKey('tv-np-queue')));
    await t.pump();
    expect(queue, 1);
    expect(tvControlsShown, isTrue);

    // Heart (under the artwork): immediate toggle with a burst; tap again
    // unlikes without one.
    expect(app.isLiked, isFalse);
    await t.tap(find.byKey(const ValueKey('tv-np-heart')));
    await t.pump();
    expect(app.isLiked, isTrue);
    await t.pump(const Duration(milliseconds: 80));
    expect(heartBurst(t), isTrue);
    await t.pump(const Duration(milliseconds: 600));
    expect(heartBurst(t), isFalse);
    await t.tap(find.byKey(const ValueKey('tv-np-heart')));
    await t.pump();
    expect(app.isLiked, isFalse);
    await t.pump(const Duration(milliseconds: 80));
    expect(heartBurst(t), isFalse);

    // Play resumes; the controls hide 5 s later.
    await t.tap(find.byKey(const ValueKey('tv-np-play')));
    await t.pump();
    expect(app.playing, isTrue);
    await t.pump(const Duration(seconds: 8));
    expect(tvControlsShown, isFalse);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('no lyrics: UP/DOWN are swallowed and a quiet mark is shown', (
    t,
  ) async {
    await open(
      t,
      waitForLyrics: false,
      tracks: [
        Track.of(
          const m.Track(
            id: 'tv-np-instr',
            name: '器乐曲',
            source: 'nosrc',
            duration: 200000,
          ),
        ),
      ],
    );
    expect(app.lyricLines, isEmpty);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump();
    expect(t.takeException(), isNull);
    expect(tvLyricSelection, isNull);
    expect(tvControlsShown, isFalse);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets(
    'the global long-press handler steps aside while TV Now Playing is open',
    (t) async {
      var prev = 0, next = 0, toggles = 0;
      installTvInput(
        onPrev: () => prev++,
        onNext: () => next++,
        onTogglePlay: () => toggles++,
      );
      addTearDown(uninstallTvInput);
      await open(t);
      expect(tvNowPlayingActive, isTrue);

      // Short right: next track once, the global handler did not fire.
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await waitLyrics(t);
      expect(app.index, 1);
      expect(prev + next + toggles, 0);

      // Long OK at rest: the page's like gesture takes it (gate 800 ms) — the
      // global long-press handler stays bypassed and playback is untouched.
      final before = app.playing;
      await hold(t, LogicalKeyboardKey.select, ms: 900);
      expect(app.playing, before);
      expect(app.isLiked, isFalse);
      expect(toggles, 0);
      expect(tvControlsShown, isFalse);
      await pumpFor(t, 400, step: 50); // like overlay fades out

      // Long right: still one next, no global long-press next.
      await hold(t, LogicalKeyboardKey.arrowRight, ms: 700);
      await waitLyrics(t);
      expect(app.index, 2);
      expect(next, 0);

      // Once the page closes the global handler is back in charge.
      app.closeNowPlaying();
      await settle(t);
      expect(tvNowPlayingActive, isFalse);
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump(const Duration(milliseconds: 650));
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(toggles, 1);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'translation: English lyrics default off, other languages default on',
    (t) async {
      // English lyrics with a Chinese translation, Chinese UI: off.
      await open(t, translation: _enTrans);
      expect(_lyricText('Line two'), findsOneWidget);
      expect(_lyricText('第二行译文'), findsNothing);
      expect(_lyricText('第一行译文'), findsNothing);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'translation: non-Japanese/Korean lyrics hide translations by default',
    (t) async {
      await open(t, lrc: _zhLrc, translation: _zhTrans);
      expect(_lyricText('第二行歌词'), findsOneWidget);
      // r11: only Japanese / Korean lyrics default ON — Chinese stays OFF.
      expect(_lyricText('Line two translated'), findsNothing);
      expect(_lyricText('Line three translated'), findsNothing);
      // Waterfall rest: row 1 is the anchor; rows 2/3 follow below and row 0
      // stays built above it.
      expect(_lyricText('第一行歌词'), findsOneWidget);
      expect(
        t.getRect(_lyricText('第一行歌词')).top,
        lessThan(t.getRect(_lyricText('第二行歌词')).top),
      );
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'translation: letterless / unknown lyrics default OFF in every UI language',
    (t) async {
      await open(
        t,
        lrc: _symbolLrc,
        translation: _zhTrans,
        locale: const Locale('zh'),
      );
      expect(app.lyricTranslationOn('zh'), isFalse);
      expect(_lyricText('Line two translated'), findsNothing);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'translation: only Japanese and Korean lyrics default ON; Chinese (incl. Cantonese), English and other languages default OFF',
    (t) async {
      // Pure logic: the default depends only on the lyrics' language.
      bool d(String text) =>
          AppState.defaultLyricTranslationFor([LyricLine(text, 'x')], 'zh');
      expect(d('夜に駆ける 君の声が'), isTrue); // Japanese (kana)
      expect(d('カタカナだけ'), isTrue);
      expect(d('君の名は 漢字'), isTrue); // Japanese with kanji + kana
      expect(d('사랑해 너를'), isTrue); // Korean hangul
      expect(d('안녕하세요'), isTrue);
      expect(d('第一行歌词'), isFalse); // Chinese
      expect(d('原諒我這一生不羈放縱愛自由'), isFalse); // Cantonese (Han)
      expect(d('Line one'), isFalse); // English
      expect(d('~~~'), isFalse); // no letters
      expect(d('Привет мир'), isFalse); // Russian
      // Widget: Chinese with translation is OFF by default.
      await open(t, lrc: _zhLrc, translation: _zhTrans);
      expect(app.lyricTranslationOn('zh'), isFalse);
      expect(_lyricText('Line two translated'), findsNothing);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'translation: Japanese lyrics default ON and turning it off applies only to this track',
    (t) async {
      const jaLrc =
          '[00:00.00]夜に駆ける\n'
          '[00:10.00]君の声が聞こえる\n'
          '[00:20.00]星が降る夜\n'
          '[00:30.00]また会おう';
      await open(t, lrc: jaLrc, translation: _zhTrans);
      expect(app.lyricTranslation, isNull);
      expect(app.lyricTranslationOn('zh'), isTrue);
      expect(_lyricText('Line two translated'), findsOneWidget);
      await showControls(t);
      // Turning it off is an explicit choice for THIS track only.
      await t.tap(find.byKey(const ValueKey('tv-np-trans')));
      await t.pump();
      expect(app.lyricTranslationForTrack, isFalse);
      expect(_lyricText('Line two translated'), findsNothing);
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'translation: the Translate button is focused with LEFT/RIGHT and toggles the current track (explicit choice, not persisted)',
    (t) async {
      await open(t, translation: _enTrans);
      // English lyrics: translation OFF by default.
      expect(app.lyricTranslation, isNull);
      expect(app.lyricTranslationForTrack, isNull);
      expect(app.lyricTranslationOn('zh'), isFalse);
      expect(_lyricText('第二行译文'), findsNothing);
      await showControls(t);

      // The Translate button is in the row when the song has translations:
      // mode · prev · play · next · 译.
      expect(find.byKey(const ValueKey('tv-np-trans')), findsOneWidget);
      await press(t, LogicalKeyboardKey.arrowRight); // play → next
      await press(t, LogicalKeyboardKey.arrowRight); // next → 译
      expect(tvFocusedControl, 'tv-np-trans');
      expect(tvTransFocused, isTrue);

      // OK toggles translation on; the lines appear under the originals.
      await press(t, LogicalKeyboardKey.select);
      expect(app.lyricTranslation, isTrue);
      expect(app.lyricTranslationForTrack, isTrue);
      expect(_lyricText('第二行译文'), findsOneWidget);
      expect(_lyricText('第三行译文'), findsOneWidget); // following line below
      expect(_lyricText('Line two'), findsOneWidget); // original stays
      expect(tvTransFocused, isTrue);
      expect(tvControlsShown, isTrue);

      // OK again turns them off.
      await press(t, LogicalKeyboardKey.select);
      expect(app.lyricTranslation, isFalse);
      expect(_lyricText('第二行译文'), findsNothing);

      // RIGHT at the last button stays on 译.
      await press(t, LogicalKeyboardKey.arrowRight);
      expect(tvTransFocused, isTrue);

      // The explicit choice belongs to THIS track only; clearing it falls
      // back to the per-language default (English → off).
      app.setLyricTranslation(null);
      await t.pump();
      expect(app.lyricTranslationForTrack, isNull);
      expect(app.lyricTranslationOn('zh'), isFalse);
      expect(_lyricText('第二行译文'), findsNothing);
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'translation: explicit choice applies to the current Chinese song without persisting to the next one',
    (t) async {
      await open(t, lrc: _zhLrc, translation: _zhTrans);
      expect(app.lyricTranslation, isNull);
      expect(app.lyricTranslationForTrack, isNull);
      // Chinese lyrics: translation OFF by default.
      expect(app.lyricTranslationOn('zh'), isFalse);
      expect(_lyricText('Line two translated'), findsNothing);
      await showControls(t);
      // Pointer tap on the Translate button turns it on — explicit choice.
      await t.tap(find.byKey(const ValueKey('tv-np-trans')));
      await t.pump();
      expect(app.lyricTranslation, isTrue);
      expect(app.lyricTranslationForTrack, isTrue);
      expect(_lyricText('Line two translated'), findsOneWidget);
      expect(_lyricText('第二行歌词'), findsOneWidget);
      // Next track: the choice does not carry over (default OFF again).
      app.next();
      await waitLyrics(t);
      expect(app.track.ref?.id, isNot('tv-np-custom'));
      expect(app.lyricTranslationForTrack, isNull);
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets('translation: no Translate button without translations', (
    t,
  ) async {
    await open(t); // English lyrics without a translation
    await showControls(t);
    expect(find.byKey(const ValueKey('tv-np-trans')), findsNothing);
    // Row is mode · prev · play · next: RIGHT clamps on next and never
    // reaches a Translate or Like control.
    for (var i = 0; i < 6; i++) {
      await press(t, LogicalKeyboardKey.arrowRight);
    }
    expect(tvFocusedControl, 'tv-np-next');
    expect(tvTransFocused, isFalse);
    await t.pump(const Duration(seconds: 8));
  });

  // r8: the under-artist exit-hint line is replaced by the 「再按返回退出」
  // toast (main.dart / TvBackController, 1 s window). The page itself draws no
  // exit text any more.
  testWidgets(
    'exit hint (r8): the page draws no exit-hint line; the exit toast shows over Now Playing and clears after 1 s',
    (t) async {
      await open(t);
      expect(find.byKey(const ValueKey('tv-np-exit-hint')), findsNothing);
      expect(_text('再按下返回退出'), findsNothing);
      // No stale exit text in another language either.
      expect(_text('Press back again to exit'), findsNothing);

      // The exit toast is the app toast (ui/misc.dart `toast` notifier);
      // Shell's ToastView renders it above the Now Playing page.
      final clock = _ExitClock();
      final c = TvBackController(
        closeOverlays: () => false,
        isNpOpen: () => app.npOpen,
        openNowPlaying: app.openNowPlaying,
        closeNowPlaying: app.closeNowPlaying,
        hideNpControls: hideTvControls,
        canBack: () => app.canBack,
        back: app.back,
        isTvHomeRoot: () => tvLayout && app.path == '/home' && app.hasQueue,
        lang: () => 'zh',
        timerFactory: clock.create,
      );
      app.queue = [
        Track.of(
          const m.Track(
            id: 'toast-1',
            name: 'One',
            source: 'demo',
            duration: 200000,
          ),
        ),
      ];
      // Back at the home root: Now Playing was closed first (normal entry
      // from the rail cover, then Back) and the home rule runs.
      app.closeNowPlaying();
      app.replace('/home');
      await settle(t);
      expect(app.path, '/home');
      expect(c.handle(), TvBackAction.exitArmed);
      expect(app.npOpen, isTrue);
      expect(toast.value, '再按返回退出');
      expect(clock.active.single.duration, tvExitToastDuration);

      // The 1 s window expires: the toast is gone, Now Playing stays normal.
      clock.active.single.fire();
      expect(toast.value, isNull);
      expect(c.exitArmed, isFalse);
      expect(app.npOpen, isTrue);
      expect(find.byKey(const ValueKey('tv-np-exit-hint')), findsNothing);

      // Short OK still opens the controls; the page works as usual.
      // (Focus the page first: the back-controller test above did not mount
      // the shell's focus scope, so re-focus the Now Playing node.)
      Focus.of(t.element(find.byKey(const ValueKey('tv-np-heart'))))
          .requestFocus();
      await t.pump();
      await press(t, LogicalKeyboardKey.select);
      await settle(t);
      expect(tvControlsShown, isTrue, reason: 'focused=$tvFocusedControl');
      expect(c.handle(), TvBackAction.consumed); // first Back hides controls
      expect(app.npOpen, isTrue);
      expect(c.handle(), TvBackAction.closedNowPlaying);
      expect(app.npOpen, isFalse);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'exit hint (r8): Back hook (hideTvControls) ignores the exit toast; controls or a pick are consumed first',
    (t) async {
      await open(t);
      expect(hideTvControls(), isFalse); // at rest, nothing to consume
      // A lyric pick is consumed before the page could close.
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      expect(tvLyricSelection, isNotNull);
      expect(hideTvControls(), isTrue);
      await t.pump();
      expect(tvLyricSelection, isNull);
      expect(tvControlsShown, isFalse);
      expect(hideTvControls(), isFalse);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'auto-hide: the idle timer firing mid-press does not swallow the press',
    (t) async {
      await open(t);
      await press(t, LogicalKeyboardKey.select); // pause + controls
      await press(t, LogicalKeyboardKey.select); // focused play resumes
      expect(app.playing, isTrue);
      expect(tvControlsShown, isTrue);

      // Hold OK for 5.2 s while playing: the 5 s idle timer fires mid-press
      // but must not hide the controls or drop the held press.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await pumpFor(t, 5200, step: 50);
      expect(tvControlsShown, isTrue);
      expect(app.isLiked, isTrue); // the like gesture completed at 5.0 s
      expect(app.playing, isTrue); // long OK never toggles play
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(tvControlsShown, isTrue);
      // The release restarted the 5 s timer: hides 5 s later.
      await pumpFor(t, 3000, step: 100);
      expect(tvControlsShown, isTrue);
      await pumpFor(t, 2500, step: 100);
      expect(tvControlsShown, isFalse);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'auto-hide: deferred while a modal is above the page, restarts after it closes',
    (t) async {
      await open(t);
      await press(t, LogicalKeyboardKey.select); // pause + controls
      await press(t, LogicalKeyboardKey.select); // focused play resumes
      expect(app.playing, isTrue);
      expect(tvControlsShown, isTrue);

      appModalDepth.value++; // e.g. the queue sheet opens
      await t.pump();
      await pumpFor(t, 8000, step: 200);
      expect(tvControlsShown, isTrue); // never hides under the modal

      appModalDepth.value--;
      await t.pump();
      await pumpFor(t, 3000, step: 200);
      expect(tvControlsShown, isTrue);
      await pumpFor(t, 2500, step: 100);
      expect(tvControlsShown, isFalse);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'controls row: focus is kept by button id when 译 appears on a track change',
    (t) async {
      await open(
        t,
        child: TvNowPlaying(onShowQueue: () {}),
        translationById: {'tv-np-2': _enTrans},
      );
      await showControls(t);
      // Track 0 has no translation: mode · prev · play · next · queue.
      expect(find.byKey(const ValueKey('tv-np-trans')), findsNothing);
      for (var i = 0; i < 3; i++) {
        await press(t, LogicalKeyboardKey.arrowRight); // play→next→queue
      }
      expect(tvFocusedControl, 'tv-np-queue');

      // Long RIGHT skips to the next track, which has a translation: 译
      // appears before queue. The focus stays on the queue button by id
      // instead of sliding onto 译 by raw index.
      await hold(t, LogicalKeyboardKey.arrowRight, ms: 650);
      await waitLyrics(t);
      expect(app.index, 1);
      expect(find.byKey(const ValueKey('tv-np-trans')), findsOneWidget);
      expect(tvFocusedControl, 'tv-np-queue');
      app.pause();
      await t.pump();
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'lyrics: non-current rows are blurred stepwise by distance; at rest the sung line and while picking the picked line stay crisp',
    (t) async {
      await open(t);
      // Anchor = line 1 (sung): the historical line 0 above it is built too
      // (borderless waterfall) and blurred; rows 2 and 3 are blurred by
      // distance; the sung line has no blur wrapper.
      expect(find.byKey(const ValueKey('np-lyric-blur-1')), findsNothing);
      expect(find.byKey(const ValueKey('np-lyric-blur-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-lyric-blur-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-lyric-blur-3')), findsOneWidget);
      expect(find.byType(ImageFiltered), findsNWidgets(3));
      expect(find.byType(BackdropFilter), findsNothing);
      // Stepwise sigma: the nearest rows keep the base level (neighbour size
      // × tvLyricBlurFactor), further rows step ×1.7 / ×2.4 / ×3, capped at
      // 3 px.
      const h = 720.0;
      final n = NpLyricsView.activeMainSizeFor(h) * NpLyricsView.neighbourScale;
      final base = npLyricBlurSigma(1, n, factor: tvLyricBlurFactor);
      expect(base, closeTo(n * tvLyricBlurFactor, 0.0001));
      expect(base, greaterThanOrEqualTo(0.9)); // at least our old level
      expect(
        npLyricBlurSigma(2, n, factor: tvLyricBlurFactor),
        closeTo(base * 1.7, 0.0001),
      );
      // 2.4× the base (≈ 3.08 px at 720p with the 0.85 neighbour) hits the
      // 3 px cap, so distance 3 and further are all 3.0 px.
      expect(
        npLyricBlurSigma(3, n, factor: tvLyricBlurFactor),
        closeTo(3.0, 0.0001),
      );
      expect(
        npLyricBlurSigma(4, n, factor: tvLyricBlurFactor),
        closeTo(3.0, 0.0001),
      );
      expect(npLyricBlurSigma(5, n, factor: tvLyricBlurFactor), 3.0);
      expect(npLyricBlurSigma(4, 40, factor: tvLyricBlurFactor), 3.0); // cap
      expect(npLyricBlurSigma(0, n, factor: tvLyricBlurFactor), 0);
      expect(_lyricText('Line two'), findsOneWidget);

      // A picked line (DOWN → line 2) is the anchor: it stays crisp and gets
      // the marker + backdrop; the sung line (line 1) drops to a neighbour and
      // is blurred with the rest; line 0 (distance 2) and line 3 (distance 1)
      // are blurred too.
      await press(t, LogicalKeyboardKey.arrowDown);
      await t.pump(const Duration(milliseconds: 300));
      expect(tvLyricSelection, 2);
      expect(find.byKey(const ValueKey('np-lyric-blur-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-lyric-blur-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-lyric-blur-2')), findsNothing);
      expect(find.byKey(const ValueKey('np-lyric-blur-3')), findsOneWidget);
      expect(find.byKey(const ValueKey('tv-np-lyric-sel')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-lyrics-picked')), findsOneWidget);
      expect(_lyricText('Line three'), findsOneWidget);
      expect(_lyricText('Line one'), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'background: cover-sampled blurred backdrop (NpBackdrop) with a bottom vignette; no gradient wash, no live blur',
    (t) async {
      await open(t);
      final backdrop = find.byType(NpBackdrop);
      expect(backdrop, findsOneWidget);
      final bd = t.widget<NpBackdrop>(backdrop);
      expect(bd.coverId, app.track.cover);
      expect(bd.bottomVignette, isTrue);
      expect(find.byKey(const ValueKey('np-backdrop')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('np-backdrop-vignette')),
        findsOneWidget,
      );
      // Behind the whole page.
      final rect = t.getRect(find.byKey(const ValueKey('np-backdrop')));
      expect(rect.left, 0);
      expect(rect.top, 0);
      expect(rect.width, 1280);
      expect(rect.height, 720);
      // Tests have no cover image: the flat placeholder shows until a bitmap
      // resolves, and there is never a BackdropFilter or ambient gradient.
      expect(
        find.byKey(const ValueKey('np-backdrop-placeholder')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('np-backdrop-img')), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byKey(const ValueKey('tv-np-ambient-base')), findsNothing);
      expect(find.byKey(const ValueKey('tv-np-ambient-glow')), findsNothing);
      expect(npBackdropPlaceholder, const Color(0xFF5B596C));

      // The bitmap pipeline (npBlurBackdropRgba: 3× box blur r=10 then an
      // auto-levelled luma tone-map that re-injects chroma): pure red stays
      // vivid red and opaque.
      final px = Uint8List(4 * 4 * 4);
      for (var i = 0; i < 16; i++) {
        px[i * 4] = 255;
        px[i * 4 + 1] = 0;
        px[i * 4 + 2] = 0;
        px[i * 4 + 3] = 255;
      }
      final out = npBlurBackdropRgba(px, 4);
      expect(out.length, 4 * 4 * 4);
      expect(out[3], 255); // opaque
      expect(out[0], greaterThan(out[1])); // red stays dominant
      expect(out[0], 255); // vivid red, re-injected chroma
      expect(out[1], closeTo(28, 1)); // dark green/blue channels
      expect(out[1], greaterThanOrEqualTo(25)); // lifted floor
      for (var i = 0; i < 16; i++) {
        expect(out[i * 4 + 3], 255);
      }
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'artist line: the now-playing band indicator (NpBandIndicator) sits beside the artist and keeps cycling under reduceMotion',
    (t) async {
      await open(t);
      final band = find.byKey(const ValueKey('tv-np-band'));
      expect(band, findsOneWidget);
      expect(find.byType(NpBandIndicator), findsOneWidget);
      final artist = t.getRect(_text('测试歌手'));
      final bandRect = t.getRect(band);
      expect(bandRect.left, greaterThan(artist.right));
      expect(bandRect.center.dy, closeTo(artist.center.dy, 2.0));
      final w = t.widget<NpBandIndicator>(band);
      expect(w.playing, isTrue);
      // reduceMotion (TV default): no ticker, but the bars still move by
      // stepping through the three arrangements on a timer.
      expect(reduceMotion, isTrue);
      NpBandPainter painter() => t
          .widgetList<CustomPaint>(
            find.descendant(of: band, matching: find.byType(CustomPaint)),
          )
          .map((c) => c.painter)
          .whereType<NpBandPainter>()
          .first;
      expect(npBandArrangements.length, 3);
      expect(painter().levels, npBandArrangements[0]);
      final saw = <String>{painter().levels.join(',')};
      for (var i = 0; i < 15; i++) {
        await t.pump(const Duration(milliseconds: 100));
        saw.add(painter().levels.join(','));
      }
      expect(saw.length, 3);
      expect(t.binding.transientCallbackCount, 0);
      // Paused (external): the bars decay to the three rest dots.
      app.pause();
      await t.pump(const Duration(milliseconds: 300));
      expect(app.playing, isFalse);
      expect(t.widget<NpBandIndicator>(band).playing, isFalse);
      expect(painter().levels, npBandStaticLevels(playing: false));
      expect(painter().levels, [0.0, 0.0, 0.0]);
      // Resume: the cycle is back (starting from the first arrangement).
      app.play();
      await t.pump(const Duration(milliseconds: 300));
      expect(app.playing, isTrue);
      expect(painter().levels, npBandArrangements[0]);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'exit hint (r8): the like gesture at rest works as before and the page has no exit text to clear',
    (t) async {
      await open(t);
      expect(find.byKey(const ValueKey('tv-np-exit-hint')), findsNothing);

      // 650 ms at rest does nothing (long OK no longer toggles play/pause).
      await hold(t, LogicalKeyboardKey.select, ms: 650);
      expect(app.playing, isTrue);
      expect(tvControlsShown, isFalse);

      // Holding past the 800 ms gate starts the like gesture.
      await hold(t, LogicalKeyboardKey.select, ms: 900);
      expect(app.isLiked, isFalse);
      expect(app.playing, isTrue);
      expect(tvControlsShown, isFalse);
      expect(find.byKey(const ValueKey('tv-np-exit-hint')), findsNothing);
      await pumpFor(t, 400, step: 50); // like overlay fades out
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets('NowPlayingPage renders the TV layout on TV', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    tvLayout = true;
    app.playList([
      Track.of(
        const m.Track(
          id: 'tv-np-page',
          name: 'TV Page',
          source: 'nosrc',
          duration: 200000,
        ),
      ),
    ]);
    await t.pumpWidget(appFor(app, child: const NowPlayingPage()));
    app.openNowPlaying(NpTab.lyrics);
    await settle(t);
    expect(t.takeException(), isNull);

    expect(find.byType(NowPlayingPage), findsOneWidget);
    expect(find.byType(TvNowPlaying), findsOneWidget);
    expect(find.byType(Cover), findsOneWidget);
    expect(tvControlsShown, isFalse);
    await t.pump(const Duration(seconds: 3));
  });
  testWidgets(
    'TTML tag: shown as a small pill under the heart only when the lyrics have per-word timing',
    (t) async {
      await open(t);
      // Plain LRC: no word timing → no tag.
      expect(app.hasWordSyncLyrics, isFalse);
      expect(find.byKey(const ValueKey('tv-np-ttml')), findsNothing);
      expect(find.byType(NpTtmlTag), findsNothing);
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'TTML tag: white-grey rounded pill floating on the cover artwork bottom-right corner',
    (t) async {
      await open(t, wordSync: true);
      expect(app.hasWordSyncLyrics, isTrue);
      final tag = find.byKey(const ValueKey('tv-np-ttml'));
      expect(tag, findsOneWidget);
      expect(find.text('TTML'), findsOneWidget);
      final cover = t.getRect(find.byType(Cover));
      final r = t.getRect(tag);
      // No longer under the heart: it sits on the artwork's bottom-right
      // corner, inside the visible cover (cover rect is the scaled artwork).
      expect(r.center.dx, greaterThan(cover.center.dx));
      expect(r.right, lessThanOrEqualTo(cover.right + 0.5));
      expect(r.bottom, lessThanOrEqualTo(cover.bottom + 0.5));
      expect(r.left, greaterThan(cover.center.dx));
      expect(r.top, greaterThan(cover.center.dy));
      // Inset from the corner is a small fraction of the visible cover side.
      final inset = cover.right - r.right;
      expect(inset, closeTo(cover.width * NpTtmlTag.coverMarginFactor, 1.0));
      expect(cover.bottom - r.bottom, closeTo(inset, 1.0));
      // Pill: rounded, low-contrast glass fill + hairline border.
      final deco =
          t
                  .widget<Container>(
                    find
                        .descendant(of: tag, matching: find.byType(Container))
                        .first,
                  )
                  .decoration!
              as BoxDecoration;
      expect(deco.borderRadius, isNotNull);
      expect(deco.border, isNotNull);
      expect(r.height, closeTo(16, 0.5));
      expect(r.width, greaterThan(r.height * 1.6));
      final label = t.widget<Text>(find.text('TTML'));
      expect(label.style!.color!.a, greaterThan(0.8));
      expect(label.style!.fontWeight, w800);
      // Relative positioning under scale: with the controls shown the cover
      // shrinks to 0.95 about its centre and the tag follows its corner
      // (still on the visible artwork, inset proportionally smaller).
      await t.pump(const Duration(milliseconds: 400));
      final restTag = t.getRect(tag);
      final restCover = t.getRect(find.byType(Cover));
      await showControls(t);
      expect(tvControlsShown, isTrue);
      await t.pump(const Duration(milliseconds: 500));
      await t.pump(const Duration(milliseconds: 500));
      final shownCover = t.getRect(find.byType(Cover));
      final shownTag = t.getRect(tag);
      expect(shownCover.width, lessThan(restCover.width - 1));
      expect(shownCover.center.dx, closeTo(restCover.center.dx, 0.5));
      expect(shownCover.center.dy, closeTo(restCover.center.dy, 0.5));
      // Still on the artwork's bottom-right corner (not outside the smaller
      // cover, not stuck at the old rest position).
      expect(shownTag.right, lessThanOrEqualTo(shownCover.right + 0.5));
      expect(shownTag.bottom, lessThanOrEqualTo(shownCover.bottom + 0.5));
      final insetX = shownCover.right - shownTag.right;
      final insetY = shownCover.bottom - shownTag.bottom;
      expect(insetX, closeTo(insetY, 1.0));
      expect(
        insetX,
        closeTo(shownCover.width * NpTtmlTag.coverMarginFactor, 1.5),
      );
      expect(insetX, lessThan(restCover.right - restTag.right - 0.5));
      expect(shownTag.right, lessThan(restTag.right - 0.5));
      expect(shownTag.bottom, lessThan(restTag.bottom - 0.5));
      await t.pump(const Duration(seconds: 8));
    },
  );
  testWidgets(
    'karaoke fill clock: extrapolates between the 10 Hz position samples on every frame and stops when the cue is full',
    (t) async {
      await open(t);
      // Line two spans 10 s → 20 s; position 12 s = 20 %.
      double fill() => t
          .widget<NpLyricsKaraokeText>(
            find.byKey(const ValueKey('np-karaoke-active')),
          )
          .progress
          .value;
      final p0 = fill();
      expect(p0, greaterThan(0.18));
      // No new position sample: the fill still advances frame by frame.
      var prev = p0;
      final steps = <double>[];
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
        final p = fill();
        steps.add(p - prev);
        expect(p, greaterThan(prev), reason: 'frame $i must advance the fill');
        prev = p;
      }
      // Smooth: each 100 ms frame adds ≈ 0.01 of the 10 s cue (not one big
      // 0.1 jump when a sample lands).
      for (final d in steps) {
        expect(d, greaterThan(0.005));
        expect(d, lessThan(0.03));
      }
      // A new sample re-anchors the clock: at 21 s the cue is line three
      // (20 s → 30 s), so the fill restarts near 10 % and keeps moving.
      app.position = 21;
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(fill(), greaterThan(0.08));
      expect(fill(), lessThan(0.20));
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'karaoke fill across a blank-cue interlude: the previous line keeps the fill and finishes it at the blank cue',
    (t) async {
      await open(
        t,
        waitForLyrics: false,
        lrc:
            '[00:00.00]Line one\n'
            '[00:04.00]Line two\n'
            '[00:06.00]\n'
            '[00:10.00]Line three\n',
      );
      await waitLyrics(t);
      expect(app.lyricLines, hasLength(3));
      final active = find.byKey(const ValueKey('np-karaoke-active'));
      double fill() => t.widget<NpLyricsKaraokeText>(active).progress.value;
      // Line two (4 s → 6 s blank cue): at 5 s = 50 %.
      app.position = 5;
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(app.lyricIndex, 1);
      expect(fill(), greaterThan(0.45));
      expect(fill(), lessThan(0.75));
      // In the interlude (6 s..10 s) app.lyricIndex is −1, but the fill keeps
      // running on line two and reaches 100 % at the blank cue.
      app.position = 6.5;
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(app.lyricIndex, -1);
      expect(active, findsOneWidget);
      final k = t.widget<NpLyricsKaraokeText>(active);
      expect(k.text, 'Line two');
      expect(fill(), 1.0);
      // The fill's frame clock and scroll animation settle: nothing ticks.
      await t.pump(const Duration(milliseconds: 900));
      expect(fill(), 1.0);
      expect(t.binding.transientCallbackCount, 0);
      expect(t.binding.hasScheduledFrame, isFalse);
      await t.pump(const Duration(seconds: 8));
    },
  );
  testWidgets(
    'karaoke fill freezes the moment playback pauses (no frame clock while paused)',
    (t) async {
      await open(t);
      double fill() => t
          .widget<NpLyricsKaraokeText>(
            find.byKey(const ValueKey('np-karaoke-active')),
          )
          .progress
          .value;
      // Playing: the fill advances frame by frame.
      final a = fill();
      await t.pump(const Duration(milliseconds: 200));
      await t.pump(const Duration(milliseconds: 200));
      expect(fill(), greaterThan(a + 0.02));
      // Pause (same position sample): the fill must stop right there.
      app.pause();
      await t.pump();
      final frozen = fill();
      expect(frozen, lessThan(0.5)); // nowhere near 100 % of the cue
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 300));
        expect(fill(), closeTo(frozen, 1e-6), reason: 'frame $i');
      }
      expect(t.binding.transientCallbackCount, 0);
      // Resume: it continues from the frozen point.
      app.play();
      await t.pump();
      await t.pump(const Duration(milliseconds: 200));
      await t.pump(const Duration(milliseconds: 200));
      expect(fill(), greaterThan(frozen + 0.02));
      expect(fill(), lessThan(frozen + 0.5));
      await t.pump(const Duration(seconds: 8));
    },
  );
  // ───────────── r11: word timing, prelude, translation default ─────────────

  testWidgets(
    'word timing: the fill follows the words (each word fills over its own start..end) instead of a linear sweep',
    (t) async {
      // Line 2: two words at the START of a 10 s cue (0..1 s and 1..2 s),
      // then silence until 10 s. A linear sweep would put the front at
      // 20 % at t=2 s; the word-timed fill must be at 100 % by 2 s.
      m.LyricLine line(
        int i,
        String text,
        int start,
        List<List<Object>> words,
      ) => m.LyricLine(
        start: start,
        end: start + 10000,
        text: text,
        words: [
          for (final w in words)
            m.LyricWord(
              start: start + (w[0] as int),
              end: start + (w[1] as int),
              text: w[2] as String,
            ),
        ],
      );
      final lines = [
        line(0, 'Line one', 0, [
          [0, 8000, 'Line one'],
        ]),
        line(1, 'Hello world', 10000, [
          [0, 1000, 'Hello '],
          [1000, 2000, 'world'],
        ]),
        line(2, 'Line three', 20000, [
          [0, 100, 'Line '],
          [100, 200, 'three'],
        ]),
        line(3, 'Line four', 30000, [
          [0, 9000, 'Line four'],
        ]),
      ];
      await open(t, lrc: _lrc, lines: lines);
      expect(app.hasWordSyncLyrics, isTrue);
      final active = find.byKey(const ValueKey('np-karaoke-active'));
      double fill() => t.widget<NpLyricsKaraokeText>(active).progress.value;
      // t = 12 s (20 % of the 10 s cue): word 1 ("Hello ", 0..1 s) is done,
      // word 2 ("world", 1..2 s) is halfway → the sweep front is between
      // the two words, NOT just 20 % of the cue. Check the mapping through
      // the widget's word-sweep function by sampling: at 11 s the front is
      // past "Hello " (~45 % of the text width); linear would be 10 %.
      app.position = 11;
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      final k = t.widget<NpLyricsKaraokeText>(active);
      expect(k.words, isNotEmpty);
      expect(k.cueStartMs, 10000);
      expect(k.cueEndMs, 20000);
      final xAt11 = k.debugSweepAt(11000);
      final xAt12 = k.debugSweepAt(12000);
      final xAt15 = k.debugSweepAt(15000);
      expect(xAt11, greaterThan(0.3)); // after "Hello " (~40 % of the text)
      expect(xAt12, greaterThan(xAt11));
      // 12 s..20 s: the words are over; the front holds at 100 %.
      expect(xAt15, greaterThanOrEqualTo(xAt12));
      expect(xAt15, closeTo(1.0, 1e-6));
      // progress (the cue time fraction fed to the render box) is a plain
      // linear time fraction; the word mapping happens at paint time.
      expect(fill(), closeTo(0.12, 0.05)); // sample 11 s + 0.2 s clock
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'word timing falls back to the linear sweep when the word texts do not match the line text',
    (t) async {
      final lines = [
        for (var i = 0; i < 4; i++)
          m.LyricLine(
            start: i * 10000,
            end: (i + 1) * 10000,
            // The line text differs from the words (e.g. an edited line):
            text: 'Line ${['one', 'two', 'three', 'four'][i]} (remix)',
            words: [
              m.LyricWord(
                start: i * 10000,
                end: i * 10000 + 500,
                text: 'Line ',
              ),
              m.LyricWord(
                start: i * 10000 + 500,
                end: i * 10000 + 1000,
                text: ['one', 'two', 'three', 'four'][i],
              ),
            ],
          ),
      ];
      await open(t, lrc: _lrc, lines: lines);
      expect(app.hasWordSyncLyrics, isTrue);
      final active = find.byKey(const ValueKey('np-karaoke-active'));
      final k = t.widget<NpLyricsKaraokeText>(active);
      expect(k.words, isNotEmpty);
      // 15 s is the cue's midpoint → the linear sweep is at 50 % (the words
      // would have held it at 100 % since they end at 11 s).
      expect(k.debugSweepAt(15000), closeTo(0.5, 1e-6));
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'prelude: before the first line the "· · ·" row is the karaoke row and fills with the prelude progress',
    (t) async {
      await open(
        t,
        waitForLyrics: false,
        lrc:
            '[00:04.00]Line one\n'
            '[00:10.00]Line two\n'
            '[00:20.00]Line three\n'
            '[00:30.00]Line four\n',
      );
      await waitLyrics(t);
      expect(app.lyricLines, hasLength(4));
      final active = find.byKey(const ValueKey('np-karaoke-active'));
      // At 1 s (25 % of the 4 s prelude): the dots row is active and fills.
      app.position = 1;
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 200));
      expect(app.lyricAnchorIndex, -1);
      expect(find.byKey(const ValueKey('np-lyrics-prelude')), findsOneWidget);
      var k = t.widget<NpLyricsKaraokeText>(active);
      expect(k.text, NpLyricsView.preludeText);
      expect(k.progress.value, greaterThan(0.15));
      expect(k.progress.value, lessThan(0.45));
      // The first lyric line is no longer the karaoke row (it follows below).
      expect(find.byKey(const ValueKey('np-lyric-0')), findsOneWidget);
      // It sits below the prelude row and above the second line.
      final dots = t.getRect(find.byKey(const ValueKey('np-lyrics-prelude')));
      final l0 = t.getRect(find.byKey(const ValueKey('np-lyric-0')));
      final l1 = t.getRect(find.byKey(const ValueKey('np-lyric-1')));
      expect(l0.top, greaterThan(dots.bottom));
      expect(l1.top, greaterThan(l0.bottom));
      // Fill advances while playing.
      final p1 = k.progress.value;
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
      k = t.widget<NpLyricsKaraokeText>(active);
      expect(k.progress.value, greaterThan(p1));
      // At the first line (4 s) the prelude is gone; line one karaokes.
      app.position = 4.5;
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('np-lyrics-prelude')), findsNothing);
      k = t.widget<NpLyricsKaraokeText>(active);
      expect(k.text, 'Line one');
      expect(k.progress.value, greaterThan(0.0));
      expect(k.progress.value, lessThan(0.2));
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'prelude: not shown when the first line starts at 0 or while picking a lyric',
    (t) async {
      await open(
        t,
        waitForLyrics: false,
        lrc:
            '[00:00.00]Line zero\n'
            '[00:10.00]Line one\n'
            '[00:20.00]Line two\n'
            '[00:30.00]Line three\n',
      );
      await waitLyrics(t);
      app.position = 0;
      await t.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('np-lyrics-prelude')), findsNothing);
      expect(
        t
            .widget<NpLyricsKaraokeText>(
              find.byKey(const ValueKey('np-karaoke-active')),
            )
            .text,
        'Line zero',
      );
      await t.pump(const Duration(seconds: 3));
    },
  );
}

double mathMin(double a, double b) => a < b ? a : b;
double mathMax(double a, double b) => a > b ? a : b;

/// Manually fired timer for the 1 s exit-window test.
class _ExitClock {
  final timers = <_ExitTimer>[];
  Timer create(Duration duration, void Function() callback) {
    final t = _ExitTimer(duration, callback);
    timers.add(t);
    return t;
  }

  List<_ExitTimer> get active => timers.where((t) => t.isActive).toList();
}

class _ExitTimer implements Timer {
  _ExitTimer(this.duration, this.callback);
  final Duration duration;
  final void Function() callback;
  bool _active = true;

  @override
  void cancel() => _active = false;
  @override
  bool get isActive => _active;
  @override
  int get tick => 0;

  void fire() {
    if (!_active) return;
    _active = false;
    callback();
  }
}
