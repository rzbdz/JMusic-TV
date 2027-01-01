// Apple TV Now Playing: artwork, title/artist and lyrics show at rest, the
// controls stay hidden until OK, and the remote drives it directly. The
// transition table in docs/tv-now-playing-state-machine.md is the source of
// truth:
//   Hidden            OK short = play/pause + controls (on a lyric pick:
//                     seek there), OK long = play/pause only,
//                     LEFT/RIGHT = prev/next, UP/DOWN = pick a lyric.
//   ControlsRow(i)    mode · prev · play · next · 译? · queue (no like
//                     button — the heart sits under the artwork).
//                     LEFT/RIGHT short = move focus, long = prev/next,
//                     UP = scrubber, DOWN = no-op, OK short = activate the
//                     focused button.
//   ControlsScrubber  LEFT/RIGHT short = seek ±5 s, long = prev/next,
//                     DOWN = row (remembers the button), OK short = no-op.
//   Like gesture      controls shown, hold OK anywhere: 1 s gate (nothing
//                     visible) → the heart's outline traces from dim red to
//                     bright red along its edge over 2 s (3 s total) → toggle
//                     like (solid heart + burst when liking; trace drains when
//                     unliking). Release 550 ms–1 s or during the fill does
//                     nothing; focus change / track change / skip / Back
//                     cancels. Timer-driven, so it also works when the TV
//                     reports animations disabled. The heart under the artwork
//                     is the only like control: tap it to toggle immediately.
//   Visuals           Rounded-rect cover (small radius) centred in a fixed
//                     slot at the lyric baseline; three close scales: rest
//                     1.0, controls shown + playing 0.95, controls shown +
//                     paused 0.91 — title/heart scale and shift with it, the
//                     boxes are shared by playing/paused. Lyrics fixed with
//                     golden-ratio typography and a slight blur on non-current
//                     rows. Buttons are rounded squares (radius tighter than
//                     the cover's) spanning the scaled column in a fixed slot
//                     under the text; labels flush with the screen edges; no
//                     tray/mask.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/cover_color.dart';
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/music/eq.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/music/player.dart';
import 'package:yesplaymusic/music/source.dart';
import 'package:yesplaymusic/pages/now_playing.dart';
import 'package:yesplaymusic/state.dart';
import 'package:yesplaymusic/theme.dart';
import 'package:yesplaymusic/tv.dart';
import 'package:yesplaymusic/tv/tv_now_playing.dart';
import 'package:yesplaymusic/tv_input.dart';
import 'package:yesplaymusic/ui.dart' show Cover, Ico;
import 'package:yesplaymusic/ui/modal_depth.dart' show appModalDepth;

import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

class _LyricsSource extends Source {
  _LyricsSource(this._lrc, {this._translation = '', this.byId = const {}});
  final String _lrc;
  final String _translation;

  /// Per-track translations (overrides [_translation] for that track id).
  final Map<String, String> byId;

  @override
  m.SourceInfo get info => const m.SourceInfo(id: 'test', name: 'Test');

  @override
  Set<String> get ops => const {Op.lyrics, Op.stream};

  @override
  Future<m.Lyrics> lyrics(String id) async =>
      m.Lyrics(lrc: _lrc, translation: byId[id] ?? _translation);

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

bool _focused(String debugLabel) =>
    FocusManager.instance.primaryFocus?.debugLabel == debugLabel;

void main() {
  late AppState app;

  setUpAll(prepareEnv);

  setUp(() {
    AppState.engineFactory = _FakeEngine.new;
    app = AppState();
    app.clearQueue();
    // The explicit translation pref lives in the per-process temp prefs file;
    // start every test from the default.
    app.setLyricTranslation(null);
    hideTvExitHint();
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
      ),
    );
    if (lrc != null || translation != null) {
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
      expect(app.lyricLines, hasLength(4));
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

  /// Box decoration of a control button (fill colour, rounded-square radius).
  BoxDecoration buttonDecoration(WidgetTester t, String id) {
    final f = find.descendant(
      of: find.byKey(ValueKey(id)),
      matching: find.byType(AnimatedContainer),
    );
    final ac = t.widget<AnimatedContainer>(f.first);
    return ac.decoration! as BoxDecoration;
  }

  /// Background colour of the nearest AnimatedContainer inside [finder], or
  /// null when the widget has no filled container of its own.
  Color? buttonBgIn(WidgetTester t, Finder finder) {
    final f = find.descendant(
      of: finder,
      matching: find.byType(AnimatedContainer),
    );
    if (f.evaluate().isEmpty) return null;
    final ac = t.widget<AnimatedContainer>(f.first);
    return (ac.decoration as BoxDecoration?)?.color;
  }

  /// The heart's current state: 'heart' (outline), 'heart-filled' (solid) or
  /// 'trace' (the long-OK gesture tracing the outline).
  String heartState(WidgetTester t) {
    final heart = find.byKey(const ValueKey('tv-np-heart'));
    bool has(String key) => find
        .descendant(of: heart, matching: find.byKey(ValueKey(key)))
        .evaluate()
        .isNotEmpty;
    if (has('tv-np-heart-trace')) return 'trace';
    if (has('tv-np-heart-outline')) return 'heart';
    final icons = find.descendant(of: heart, matching: find.byType(Ico));
    if (icons.evaluate().isNotEmpty) {
      return t.widget<Ico>(icons.first).name;
    }
    return 'none';
  }

  testWidgets(
    'at rest: cover, title/artist and lyrics show; controls stay hidden',
    (t) async {
      await open(t);
      expect(t.takeException(), isNull);

      expect(find.byType(Cover), findsOneWidget);
      expect(_text('测试歌曲'), findsOneWidget);
      expect(_text('测试歌手'), findsOneWidget);
      // Top-aligned window: the sung line (index 1, "Line two") is first;
      // the following lines render below it; the past line is not built.
      expect(_text('Line two'), findsOneWidget);
      expect(_text('Line three'), findsOneWidget);
      expect(_text('Line four'), findsOneWidget);
      expect(_text('Line one'), findsNothing);

      expect(find.byKey(const ValueKey('tv-np-controls')), findsNothing);
      expect(find.byKey(const ValueKey('tv-np-scrub-thumb')), findsNothing);
      expect(tvControlsShown, isFalse);
      expect(tvScrubberFocused, isFalse);
      expect(tvFocusedControl, isNull);
      expect(tvLyricSelection, isNull);
      expect(tvNowPlayingActive, isTrue);
      expect(_focused('tv-np-page'), isTrue);
      // The one persistent progress line is there, with no time labels yet.
      expect(find.byKey(const ValueKey('tv-np-progress')), findsOneWidget);
      expect(find.byKey(const ValueKey('tv-np-elapsed')), findsNothing);
      expect(find.byKey(const ValueKey('tv-np-remaining')), findsNothing);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'layout: cover inset ≥ 2/3 of the top margin, top aligned with the lyric window, small rounded corners, heart flush right',
    (t) async {
      await open(t);
      const w = 1280.0, h = 720.0;
      const big = h * 0.072; // 51.84
      const small = big / 1.5;
      const sub = small / 1.5;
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

      // Rounded rectangle with a small radius + soft drop shadow.
      final coverWidget = t.widget<Cover>(find.byType(Cover));
      expect(coverWidget.r, closeTo(columnW * 0.04, 0.01));
      expect(coverWidget.r, inInclusiveRange(10, 16));
      final coverBox = t.widget<Container>(
        find
            .ancestor(of: find.byType(Cover), matching: find.byType(Container))
            .first,
      );
      final deco = coverBox.decoration as BoxDecoration;
      expect(deco.borderRadius, isNotNull);
      final boxShadow = deco.boxShadow?.single;
      expect(boxShadow, isNotNull);
      expect(boxShadow!.blurRadius, greaterThanOrEqualTo(16));
      expect(boxShadow.offset.dy, greaterThan(0));

      // Every text carries a subtle drop shadow (title, artist, lyrics).
      for (final label in ['测试歌曲', '测试歌手', 'Line two', 'Line three']) {
        final st = t.widget<CjkText>(_text(label));
        expect(st.style?.shadows, isNotEmpty, reason: label);
        expect(st.style!.shadows!.first.blurRadius, greaterThan(0));
      }

      // Golden-ratio lyric typography, larger than before, with generous
      // line height and letter spacing (more vertical than horizontal).
      final sung = t.widget<CjkText>(_text('Line two'));
      final neighbour = t.widget<CjkText>(_text('Line three'));
      expect(sung.style!.fontSize, closeTo(big, 0.01));
      expect(neighbour.style!.fontSize, closeTo(small, 0.01));
      expect(big / small, closeTo(1.5, 0.01));
      expect(small / sub, closeTo(1.5, 0.01));
      expect(sung.style!.height, closeTo(1.25, 0.01));
      expect(neighbour.style!.height, closeTo(1.22, 0.01));
      expect(sung.style!.letterSpacing, closeTo(0.3, 0.01));
      expect(neighbour.style!.letterSpacing, closeTo(0.15, 0.01));
      expect(sung.style!.letterSpacing!, lessThan(sung.style!.height!));

      // Title and artist sit under the cover; the heart sits right of the
      // title block, flush with the artwork's right edge, centred on the
      // title line, and at least as tall as the title's text.
      final title = t.getRect(_text('测试歌曲'));
      final artist = t.getRect(_text('测试歌手'));
      final heart = t.getRect(find.byKey(const ValueKey('tv-np-heart')));
      expect(title.top, greaterThan(cover.bottom));
      expect(artist.top, greaterThanOrEqualTo(title.bottom));
      expect(heart.top, greaterThan(cover.bottom));
      expect(heart.left, greaterThanOrEqualTo(title.right - 0.5));
      expect(heart.right, closeTo(edgeX + columnW, 0.5));
      expect(heart.center.dy, closeTo(title.center.dy, 2.0));
      final titleSize = t.widget<CjkText>(_text('测试歌曲')).style!.fontSize!;
      expect(titleSize, closeTo(columnW * 0.074, 0.05));
      expect(heart.height, greaterThanOrEqualTo(titleSize));
      expect(heart.height, closeTo(titleSize * 1.15, 0.5));
      expect(find.byKey(const ValueKey('tv-np-controls')), findsNothing);

      // Top-aligned: the sung line is the first row, its top on the lyric
      // baseline (the cover top, plus the current row's small inner pad);
      // the following lines follow below it, and the rows fit between the
      // baseline and the progress-line labels.
      final sungRect = t.getRect(_text('Line two'));
      expect(sungRect.top, closeTo(lyricsTop + slot * 0.08, 1.0));
      expect(sungRect.top, lessThan(cover.top + 16));
      final lineThree = t.getRect(_text('Line three'));
      final lineFour = t.getRect(_text('Line four'));
      expect(lineThree.top, greaterThanOrEqualTo(lyricsTop + slot - 0.5));
      expect(lineFour.top, greaterThanOrEqualTo(lyricsTop + slot * 2 - 0.5));
      expect(lyricsTop + slot * 5, lessThan(h - 42.75 - 40));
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

      Rect lyricRect(String s) => t.getRect(_text(s));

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
      // The heart is flush with the (scaled) column's right edge.
      expect(heartPaused.right, closeTo(colLeft + colW, 0.5));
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

      // Progress labels hug the screen edges (16 px), just above the line;
      // the button slot keeps a clear band before them.
      final elapsed = t.getRect(find.byKey(const ValueKey('tv-np-elapsed')));
      final remaining = t.getRect(
        find.byKey(const ValueKey('tv-np-remaining')),
      );
      expect(elapsed.left, closeTo(16, 0.5));
      expect(remaining.right, closeTo(w - 16, 0.5));
      expect(elapsed.bottom, lessThanOrEqualTo(h - 18 + 0.5));
      expect(elapsed.top - row.bottom, greaterThanOrEqualTo(28));
      expect(_text('0:12'), findsOneWidget);
      expect(_text('−3:08'), findsOneWidget); // U+2212 minus
      expect(_text('-3:08'), findsNothing);

      // Rounded-square buttons (corners tighter than the artwork's), focused
      // = solid white + dark glyph, unfocused = translucent white; no tray.
      final playDeco = buttonDecoration(t, 'tv-np-play');
      final nextDeco = buttonDecoration(t, 'tv-np-next');
      final playR = (playDeco.borderRadius as BorderRadius).topLeft.x;
      final nextR = (nextDeco.borderRadius as BorderRadius).topLeft.x;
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
      expect(playDeco.color, white);
      expect(nextDeco.color, isNot(white));
      expect(nextDeco.color!.a, lessThan(1.0));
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
      // Boxes are shared: the title's top/left and the heart's top/right are
      // the same for (2) and (3); only the sizes change.
      expect(titlePlaying.top, closeTo(titlePaused.top, 0.01));
      expect(titlePlaying.left, closeTo(titlePaused.left, 0.01));
      expect(heartPlaying.right, closeTo(heartPaused.right, 0.01));
      expect(heartPlaying.top, closeTo(heartPaused.top, 0.01));
      expect(titlePlaying.left, greaterThan(titleRest.left));
      expect(
        t.getRect(find.byKey(const ValueKey('tv-np-controls'))),
        rowPaused,
      );
      expect(t.getRect(find.byKey(const ValueKey('tv-np-elapsed'))), elapsed);
      expect(
        t.getRect(find.byKey(const ValueKey('tv-np-remaining'))),
        remaining,
      );
      for (final e in lyricRects.entries) {
        expect(lyricRect(e.key), e.value, reason: e.key);
      }

      // Scrubber focus: the thumb is fully on screen (not clipped at the
      // bottom edge).
      await press(t, LogicalKeyboardKey.arrowUp);
      expect(tvScrubberFocused, isTrue);
      final thumb = t.getRect(find.byKey(const ValueKey('tv-np-scrub-thumb')));
      expect(thumb.bottom, lessThanOrEqualTo(h + 0.01));
      expect(thumb.top, greaterThanOrEqualTo(h - 26 - 0.01));
      await press(t, LogicalKeyboardKey.arrowDown);

      // Back hides the controls → back to (1) rest: full-size cover, title
      // and heart at their rest geometry.
      await press(t, LogicalKeyboardKey.escape);
      expect(tvControlsShown, isFalse);
      expect(find.byKey(const ValueKey('tv-np-elapsed')), findsNothing);
      expect(find.byKey(const ValueKey('tv-np-controls')), findsNothing);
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
    'visual states: paused at rest keeps the cover at 1.0 (no controls); focused button is a solid white rounded square with a dark glyph',
    (t) async {
      await open(t);
      final rest = t.getRect(find.byType(Cover));
      final center = rest.center;

      // Pause at rest with a long OK (no controls): the cover stays full
      // size — rest is always 1.0, the scale follows the controls, not
      // playback; no controls appear.
      await hold(t, LogicalKeyboardKey.select, ms: 650);
      expect(app.playing, isFalse);
      expect(tvControlsShown, isFalse);
      final paused = t.getRect(find.byType(Cover));
      expect(paused, rest);
      expect(paused.center.dx, closeTo(center.dx, 0.01));
      expect(paused.center.dy, closeTo(center.dy, 0.01));

      // Resume with a long OK: still full size at rest.
      await hold(t, LogicalKeyboardKey.select, ms: 650);
      expect(app.playing, isTrue);
      expect(tvControlsShown, isFalse);
      final playing = t.getRect(find.byType(Cover));
      expect(playing, rest);
      await t.pump(const Duration(seconds: 3));

      // Raise the controls by pausing (playing → short OK): now the cover
      // shows the smallest scale (0.91) from the same centre and the
      // controls are shown, focused on Play/Pause.
      await press(t, LogicalKeyboardKey.select);
      expect(app.playing, isFalse);
      expect(tvControlsShown, isTrue);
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

      // Focused = solid white rounded square with a dark glyph.
      expect(buttonDecoration(t, 'tv-np-play').color, white);
      final playGlyph = t.widget<Ico>(
        find.descendant(
          of: find.byKey(const ValueKey('tv-np-play')),
          matching: find.byType(Ico),
        ),
      );
      expect(playGlyph.color, darkInk);
      // Unfocused = translucent white rounded square with a light glyph.
      final nextDeco = buttonDecoration(t, 'tv-np-next');
      expect(nextDeco.color, isNot(white));
      expect(nextDeco.color!.a, lessThan(1.0));
      final nextGlyph = t.widget<Ico>(
        find.descendant(
          of: find.byKey(const ValueKey('tv-np-next')),
          matching: find.byType(Ico),
        ),
      );
      expect(nextGlyph.color, white);

      // Moving the focus moves the solid fill.
      await press(t, LogicalKeyboardKey.arrowRight);
      expect(tvFocusedControl, 'tv-np-next');
      expect(buttonDecoration(t, 'tv-np-next').color, white);
      expect(buttonDecoration(t, 'tv-np-play').color, isNot(white));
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
      final nextDeco = buttonDecoration(t, 'tv-np-next');
      final playDeco = buttonDecoration(t, 'tv-np-play');
      final nextR = (nextDeco.borderRadius as BorderRadius).topLeft.x;
      final playR = (playDeco.borderRadius as BorderRadius).topLeft.x;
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
        final sung = t.getRect(_text('Line two'));
        expect(sung.left, greaterThan(row.right)); // clear of the lyrics
        final elapsed = t.getRect(find.byKey(const ValueKey('tv-np-elapsed')));
        final remaining = t.getRect(
          find.byKey(const ValueKey('tv-np-remaining')),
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
      // No disc / tray behind it.
      expect(buttonBgIn(t, heart), isNull);
      // Not liked: outline heart (stroke only, no fill).
      expect(heartState(t), 'heart');

      // Pointer tap likes immediately with the burst, never touching playback.
      expect(app.isLiked, isFalse);
      await t.tap(heart);
      await t.pump();
      expect(app.isLiked, isTrue);
      expect(app.playing, isTrue);
      await t.pump(const Duration(milliseconds: 60));
      expect(find.byKey(const ValueKey('tv-np-like-burst')), findsOneWidget);
      expect(heartState(t), 'heart-filled'); // solid when liked
      final filled = t.widget<Ico>(
        find.descendant(of: heart, matching: find.byType(Ico)).first,
      );
      expect(filled.color!.r, greaterThan(0.9)); // red (heart)
      expect(filled.color!.g, lessThan(0.5));
      await t.pump(const Duration(milliseconds: 700));
      expect(find.byKey(const ValueKey('tv-np-like-burst')), findsNothing);

      // With controls shown the heart stays under the title on the right,
      // scaling with the artwork and its right edge flush with the scaled
      // column (0.91 while paused).
      await showControls(t);
      final heartShown = t.getRect(heart);
      final titleShown = t.getRect(_text('测试歌曲'));
      final coverShown = t.getRect(find.byType(Cover));
      final colLeft = 128 + 374.4 * (1 - tvControlsShownScale) / 2;
      final colW = 374.4 * tvControlsShownScale;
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
      expect(find.byKey(const ValueKey('tv-np-like-burst')), findsNothing);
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
      expect(find.byKey(const ValueKey('tv-np-controls')), findsNothing);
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
    'lyrics window: top-aligned following playback (singing line on the cover top), centred while picking, back to top-aligned after the 3 s timeout',
    (t) async {
      await open(t);
      const h = 720.0;
      const slot = h * 0.072 * 1.87;
      const lyricsTop = (h - slot * 5) / 2;
      final coverTop = t.getRect(find.byType(Cover)).top;
      expect(coverTop, closeTo(lyricsTop, 0.5));

      // Rest: singing line 1 is the first row, on the lyric baseline; the
      // following lines below it; past line 0 not built.
      final sungTop = t.getRect(_text('Line two')).top;
      expect(sungTop, closeTo(lyricsTop + slot * 0.08, 1.0));
      expect(sungTop, lessThan(coverTop + 16));
      expect(_text('Line one'), findsNothing);
      expect(_text('Line three'), findsOneWidget);
      expect(t.getRect(_text('Line three')).top, greaterThan(sungTop + slot));

      // Pick (DOWN from the anchor line 1 → line 2): the window centres on
      // the pick — line 0 (past) appears above, the marker sits on the pick.
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(tvLyricSelection, 2);
      expect(_text('Line one'), findsOneWidget);
      expect(_text('Line three'), findsOneWidget);
      expect(find.byKey(const ValueKey('tv-np-lyric-sel')), findsOneWidget);
      final pickedTop = t.getRect(_text('Line three')).top;
      // Rows 0..3 around the pick: row 1 (sung, big) sits above the pick,
      // which lands one slot lower than at rest.
      expect(pickedTop, greaterThan(sungTop + slot * 0.5));
      expect(t.getRect(_text('Line one')).top, greaterThan(lyricsTop - 0.5));

      // Timeout (3 s without input): the pick clears and the window snaps
      // back to top-aligned following.
      await pumpFor(t, 3100, step: 100);
      expect(tvLyricSelection, isNull);
      expect(_text('Line one'), findsNothing);
      expect(t.getRect(_text('Line two')).top, closeTo(sungTop, 0.01));
      expect(find.byKey(const ValueKey('tv-np-lyric-sel')), findsNothing);
      expect(app.playing, isTrue);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'lyrics window: before the first timestamp line 0 is the top line in the current style',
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
      // Line 0 is at the top, rendered with the current (big) style; line 1
      // follows below.
      final first = t.widget<CjkText>(_text('First later'));
      expect(first.style!.fontSize, closeTo(720 * 0.072, 0.01));
      final slot = 720 * 0.072 * 1.87;
      final lyricsTop = (720 - slot * 5) / 2;
      expect(
        t.getRect(_text('First later')).top,
        closeTo(lyricsTop + slot * 0.08, 1.0),
      );
      expect(_text('Second later'), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'at rest: long OK toggles play/pause, drops a pick and does not raise the controls',
    (t) async {
      await open(t);
      expect(app.playing, isTrue);

      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump();
      expect(tvLyricSelection, 0);

      await hold(t, LogicalKeyboardKey.select, ms: 650);
      expect(t.takeException(), isNull);
      expect(app.playing, isFalse);
      expect(tvLyricSelection, isNull);
      expect(tvControlsShown, isFalse);
      expect(find.byKey(const ValueKey('tv-np-controls')), findsNothing);
      expect(app.position, 12);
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
    'controls row ↔ scrubber: UP focuses the progress line; DOWN returns to the last focused button',
    (t) async {
      await open(t);
      await showControls(t);
      await press(t, LogicalKeyboardKey.arrowRight);
      expect(tvFocusedControl, 'tv-np-next');

      // DOWN on the row is a no-op.
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(tvFocusedControl, 'tv-np-next');
      expect(tvScrubberFocused, isFalse);

      // UP → the persistent bottom progress line is focused.
      await press(t, LogicalKeyboardKey.arrowUp);
      expect(tvScrubberFocused, isTrue);
      expect(tvFocusedControl, 'scrubber');
      expect(find.byKey(const ValueKey('tv-np-scrub-thumb')), findsOneWidget);
      // The line stays visible with its time labels while focused.
      expect(find.byKey(const ValueKey('tv-np-progress')), findsOneWidget);
      expect(find.byKey(const ValueKey('tv-np-elapsed')), findsOneWidget);

      // UP at the top edge stays on the line.
      await press(t, LogicalKeyboardKey.arrowUp);
      expect(tvScrubberFocused, isTrue);

      // DOWN returns to the remembered button.
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(tvScrubberFocused, isFalse);
      expect(tvFocusedControl, 'tv-np-next');
      expect(find.byKey(const ValueKey('tv-np-scrub-thumb')), findsNothing);
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'scrubber: short LEFT/RIGHT seek ±5 s on release; long press skips; short OK is a no-op',
    (t) async {
      await open(t);
      await showControls(t);
      await press(t, LogicalKeyboardKey.arrowUp);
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
      // duration. The like gate is timer-driven, so a short press can never
      // like.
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
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.playing, isTrue);
      expect(app.isLiked, isFalse);
      expect(find.byKey(const ValueKey('tv-np-like-burst')), findsNothing);
      expect(tvControlsShown, isTrue);
      app.pause();
      await t.pump();

      // There is no like button in the row: play · next is the end.
      expect(find.byKey(const ValueKey('tv-np-like')), findsNothing);
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'like gesture: 1 s gate — releasing between 0.55 s and 1 s does nothing; 1.1 s shows the heart trace and cancels on release',
    (t) async {
      await open(t);
      await showControls(t);
      expect(app.playing, isFalse);

      // 0.8 s hold: past the long-press threshold, before the 1 s gate.
      await hold(t, LogicalKeyboardKey.select, ms: 800, steps: 8);
      expect(app.isLiked, isFalse);
      expect(app.playing, isFalse); // focused Play/Pause not activated
      expect(tvLikeProgress, 0);
      expect(heartState(t), 'heart');

      // 0.98 s hold: still inside the gate (nothing visible, no like).
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await pumpFor(t, 950, step: 50);
      expect(tvLikeProgress, 0);
      expect(heartState(t), 'heart');
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.isLiked, isFalse);
      expect(app.playing, isFalse);

      // 1.1 s hold: the gate passes at 1.0 s (nothing visible during it) and
      // the heart outline starts tracing bright red over the next 2 s.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await pumpFor(t, 950, step: 50);
      expect(tvLikeProgress, 0);
      expect(heartState(t), 'heart');
      await pumpFor(t, 150, step: 50); // 1.1 s
      expect(tvLikeProgress, greaterThan(0));
      expect(tvLikeProgress, lessThan(0.15));
      expect(heartState(t), 'trace');
      expect(tvLikeFocused, isTrue); // the like fill is running
      expect(app.isLiked, isFalse);
      // No outer ring / frame around the heart: only the heart trace.
      expect(find.byKey(const ValueKey('tv-np-like-ring')), findsNothing);
      // Released during the trace: cancelled, no like, no activation.
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(tvLikeProgress, 0);
      expect(app.isLiked, isFalse);
      expect(app.playing, isFalse);
      expect(heartState(t), 'heart');
      expect(tvLikeFocused, isFalse);
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'like gesture: holding 3.2 s (1 s gate + 2 s trace) likes once with a burst and no button activation; holding again unlikes',
    (t) async {
      await open(t);
      await showControls(t);
      expect(app.playing, isFalse);
      expect(app.isLiked, isFalse);

      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await pumpFor(t, 1600, step: 50); // gate passed at 1 s, tracing
      expect(tvLikeProgress, greaterThan(0.05));
      expect(tvLikeProgress, lessThan(0.4));
      expect(heartState(t), 'trace');
      expect(app.isLiked, isFalse);
      await pumpFor(t, 1600, step: 50); // 3.2 s → completed at 3.0 s
      expect(app.isLiked, isTrue);
      expect(app.playing, isFalse); // long OK never toggles play
      expect(tvLikeProgress, 0);
      expect(heartState(t), 'heart-filled'); // solid heart
      expect(find.byKey(const ValueKey('tv-np-like-burst')), findsOneWidget);
      // Releasing afterwards does not activate the focused button either.
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.isLiked, isTrue);
      expect(app.playing, isFalse);
      await t.pump(const Duration(milliseconds: 700));
      expect(find.byKey(const ValueKey('tv-np-like-burst')), findsNothing);
      expect(tvControlsShown, isTrue);
      expect(app.isLiked, isTrue);

      // Liked track: hold again → the bright trace drains, then unlikes, no
      // burst.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await pumpFor(t, 1700, step: 50);
      expect(tvLikeProgress, greaterThan(0.05));
      expect(heartState(t), 'trace'); // draining
      expect(app.isLiked, isTrue); // not yet toggled
      await pumpFor(t, 1600, step: 50);
      expect(app.isLiked, isFalse);
      expect(tvLikeProgress, 0);
      expect(heartState(t), 'heart'); // back to the outline
      await t.pump(const Duration(milliseconds: 60));
      expect(find.byKey(const ValueKey('tv-np-like-burst')), findsNothing);
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(tvControlsShown, isTrue);
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'like gesture: also works on the scrubber; cancels on focus change and on Back',
    (t) async {
      await open(t);
      await showControls(t);

      // On the scrubber: hold OK 3.2 s → likes, focus stays on the line.
      await press(t, LogicalKeyboardKey.arrowUp);
      expect(tvScrubberFocused, isTrue);
      await hold(t, LogicalKeyboardKey.select, ms: 3200, steps: 32);
      expect(app.isLiked, isTrue);
      expect(tvScrubberFocused, isTrue);
      expect(app.playing, isFalse);
      expect(heartState(t), 'heart-filled');
      // Unlike again.
      await hold(t, LogicalKeyboardKey.select, ms: 3200, steps: 32);
      expect(app.isLiked, isFalse);
      expect(heartState(t), 'heart');
      expect(tvScrubberFocused, isTrue);
      expect(app.playing, isFalse);

      // Moving focus mid-hold cancels the gesture and the pending press.
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(tvFocusedControl, 'tv-np-play');
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await pumpFor(t, 250, step: 50);
      expect(heartState(t), 'heart');
      await press(t, LogicalKeyboardKey.arrowRight); // play → next
      expect(tvFocusedControl, 'tv-np-next');
      await pumpFor(t, 1400, step: 100);
      expect(tvLikeProgress, 0);
      expect(app.isLiked, isFalse);
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      // The release did not activate the newly focused Next button either.
      expect(app.index, 0);
      expect(app.playing, isFalse);

      // Back mid-hold (in the trace) hides the controls and cancels the like.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await pumpFor(t, 1300, step: 100);
      expect(tvLikeProgress, greaterThan(0));
      expect(heartState(t), 'trace');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(tvControlsShown, isFalse);
      await pumpFor(t, 2500, step: 100);
      expect(app.isLiked, isFalse);
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.isLiked, isFalse);
      expect(tvControlsShown, isFalse);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'like gesture: a track change mid-hold cancels (no like on the next track)',
    (t) async {
      await open(t);
      await showControls(t);
      // Into the trace (past the 1 s gate), then switch tracks externally.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await pumpFor(t, 1300, step: 100);
      expect(tvLikeProgress, greaterThan(0));
      app.next();
      await waitLyrics(t);
      expect(app.index, 1);
      app.pause();
      await t.pump();
      expect(tvLikeProgress, 0);
      expect(tvControlsShown, isTrue);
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
    expect(find.byKey(const ValueKey('tv-np-like-burst')), findsOneWidget);
    await t.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const ValueKey('tv-np-like-burst')), findsNothing);
    await t.tap(find.byKey(const ValueKey('tv-np-heart')));
    await t.pump();
    expect(app.isLiked, isFalse);
    await t.pump(const Duration(milliseconds: 80));
    expect(find.byKey(const ValueKey('tv-np-like-burst')), findsNothing);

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

      // Long OK: play/pause once (by the page), the global handler is bypassed.
      final before = app.playing;
      await hold(t, LogicalKeyboardKey.select, ms: 650);
      expect(app.playing, !before);
      expect(toggles, 0);
      expect(tvControlsShown, isFalse);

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
      expect(_text('Line two'), findsOneWidget);
      expect(_text('第二行译文'), findsNothing);
      expect(_text('第一行译文'), findsNothing);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets('translation: non-English lyrics show translations by default', (
    t,
  ) async {
    await open(t, lrc: _zhLrc, translation: _zhTrans);
    expect(_text('第二行歌词'), findsOneWidget);
    expect(_text('Line two translated'), findsOneWidget);
    expect(_text('Line three translated'), findsOneWidget);
    // Top-aligned: row 1 is the sung line; rows 2/3 follow; row 0 is not.
    expect(_text('Line one translated'), findsNothing);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets(
    'translation: no letters in the lyrics falls back to the UI language',
    (t) async {
      // English UI → off by default.
      await open(
        t,
        lrc: _symbolLrc,
        translation: _zhTrans,
        locale: const Locale('en'),
      );
      expect(_text('Line two translated'), findsNothing);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'translation: non-English UI with letterless lyrics defaults to on',
    (t) async {
      await open(
        t,
        lrc: _symbolLrc,
        translation: _zhTrans,
        locale: const Locale('ja'),
      );
      expect(_text('Line two translated'), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'translation: the Translate button is focused with LEFT/RIGHT, toggles and remembers the choice',
    (t) async {
      await open(t, translation: _enTrans);
      expect(_text('第二行译文'), findsNothing);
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
      expect(_text('第二行译文'), findsOneWidget);
      expect(_text('第三行译文'), findsOneWidget); // following line below
      expect(_text('Line two'), findsOneWidget); // original stays
      expect(tvTransFocused, isTrue);
      expect(tvControlsShown, isTrue);

      // OK again turns them off.
      await press(t, LogicalKeyboardKey.select);
      expect(app.lyricTranslation, isFalse);
      expect(_text('第二行译文'), findsNothing);

      // RIGHT at the last button stays on 译.
      await press(t, LogicalKeyboardKey.arrowRight);
      expect(tvTransFocused, isTrue);

      // The explicit choice persists for this song and others.
      app.setLyricTranslation(false);
      await t.pump();
      expect(_text('第二行译文'), findsNothing);
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets(
    'translation: explicit choice applies to a Chinese song too (on by default, can be turned off)',
    (t) async {
      await open(t, lrc: _zhLrc, translation: _zhTrans);
      expect(_text('Line two translated'), findsOneWidget);
      await showControls(t);
      // Pointer tap on the Translate button turns it off.
      await t.tap(find.byKey(const ValueKey('tv-np-trans')));
      await t.pump();
      expect(app.lyricTranslation, isFalse);
      expect(_text('Line two translated'), findsNothing);
      expect(_text('第二行歌词'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('tv-np-trans')));
      await t.pump();
      expect(app.lyricTranslation, isTrue);
      expect(_text('Line two translated'), findsOneWidget);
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

  testWidgets(
    'exit hint: shows under the artist, hides when controls open, a lyric is picked, the track changes or the page closes',
    (t) async {
      await open(t);
      final hint = find.byKey(const ValueKey('tv-np-exit-hint'));
      expect(hint, findsNothing);
      expect(tvExitHintShown, isFalse);

      showTvExitHint();
      await t.pump();
      expect(t.takeException(), isNull);
      expect(tvExitHintShown, isTrue);
      expect(hint, findsOneWidget);
      expect(_text('再按下返回退出'), findsOneWidget); // zh UI
      // Readable contrast: ~16–17 px, w600, 78 % white.
      final hintStyle = t.widget<CjkText>(_text('再按下返回退出')).style!;
      expect(hintStyle.fontSize, greaterThanOrEqualTo(16));
      expect(hintStyle.fontWeight, w600);
      expect(hintStyle.color!.a, closeTo(0.78, 0.01));
      // Under the artist line, aligned with the artist text (which is
      // indented past the now-playing badge next to the cover).
      final artist = t.getRect(_text('测试歌手'));
      final hintRect = t.getRect(hint);
      expect(hintRect.top, greaterThanOrEqualTo(artist.bottom));
      expect(hintRect.left, closeTo(artist.left, 0.5));
      expect(hintRect.left, greaterThan(t.getRect(find.byType(Cover)).left));

      // Short OK raises the controls and drops the hint.
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await settle(t);
      expect(tvControlsShown, isTrue);
      expect(tvExitHintShown, isFalse);
      expect(hint, findsNothing);

      // Asking for the hint again dismisses the controls and brings it back.
      showTvExitHint();
      await t.pump();
      expect(tvControlsShown, isFalse);
      expect(tvExitHintShown, isTrue);
      expect(hint, findsOneWidget);

      // hideTvExitHint clears it without touching the page state.
      hideTvExitHint();
      await t.pump();
      expect(tvExitHintShown, isFalse);
      expect(hint, findsNothing);

      // Picking a lyric drops the hint.
      showTvExitHint();
      await t.pump();
      expect(hint, findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      expect(tvLyricSelection, isNotNull);
      expect(tvExitHintShown, isFalse);
      expect(hint, findsNothing);
      expect(hideTvControls(), isTrue); // drops the pick
      await t.pump();

      // Skipping to the next track drops the hint.
      showTvExitHint();
      await t.pump();
      expect(hint, findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await waitLyrics(t);
      expect(app.index, 1);
      expect(tvExitHintShown, isFalse);
      expect(hint, findsNothing);

      // Leaving the page drops the hint.
      showTvExitHint();
      await t.pump();
      expect(hint, findsOneWidget);
      app.closeNowPlaying();
      await settle(t);
      expect(tvExitHintShown, isFalse);
      expect(hint, findsNothing);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets('exit hint text follows the UI language', (t) async {
    await open(t, locale: const Locale('en'));
    showTvExitHint();
    await t.pump();
    expect(_text('Press back again to exit'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets(
    'exit hint: Back hook clears the hint but is not counted as consumed',
    (t) async {
      await open(t);
      showTvExitHint();
      await t.pump();
      expect(tvExitHintShown, isTrue);
      expect(hideTvControls(), isFalse); // nothing else to consume
      await t.pump();
      expect(tvExitHintShown, isFalse);
      expect(tvControlsShown, isFalse);
      expect(tvLyricSelection, isNull);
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
    'lyrics: non-current rows carry a slight blur; the sung line stays crisp',
    (t) async {
      await open(t);
      // Top-aligned: rows 1 (sung, current, no blur), 2 and 3 (blurred);
      // row 0 is past and not built.
      expect(find.byKey(const ValueKey('tv-np-blur-0')), findsNothing);
      expect(find.byKey(const ValueKey('tv-np-blur-1')), findsNothing);
      expect(find.byKey(const ValueKey('tv-np-blur-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('tv-np-blur-3')), findsOneWidget);
      // Lightweight per-row ImageFiltered (not a BackdropFilter), still small.
      expect(find.byType(ImageFiltered), findsNWidgets(2));
      expect(find.byType(BackdropFilter), findsNothing);
      expect(_text('Line one'), findsNothing);
      expect(_text('Line two'), findsOneWidget);

      // A picked line switches to the centred 5-row window around the pick
      // (lines 0..3 here): the picked line keeps a blurred wrapper (half
      // sigma), stays readable and marked; the sung line stays crisp.
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(tvLyricSelection, 2);
      expect(find.byKey(const ValueKey('tv-np-blur-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('tv-np-blur-1')), findsNothing); // sung
      expect(
        find.byKey(const ValueKey('tv-np-blur-2')),
        findsOneWidget,
      ); // picked
      expect(find.byKey(const ValueKey('tv-np-blur-3')), findsOneWidget);
      expect(find.byKey(const ValueKey('tv-np-lyric-sel')), findsOneWidget);
      expect(_text('Line three'), findsOneWidget);
      expect(_text('Line one'), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'background: bright chromatic wash (vertical base + radial glow to alpha 0), neutral dark for B&W, no diagonal seam',
    (t) async {
      double lum(Color c) => HSLColor.fromColor(c).lightness;

      // Colour covers: bright, saturated top → deeper bottom, never pure
      // white, no clipping.
      final color = tvAmbientLayers(
        const CoverPalette(
          dominant: Color(0xFFE04A2F), // vivid orange-red
          deep: Color(0xFF7A1F12),
          card: Color(0xFF7A1F12),
          onCard: Color(0xFFFFFFFF),
        ),
      );
      expect(color.base.begin, Alignment.topCenter);
      expect(color.base.end, Alignment.bottomCenter);
      for (final c in color.base.colors) {
        expect(c.a, 1.0); // opaque base layers: nothing double-darkens
        expect(lum(c), lessThanOrEqualTo(tvAmbientMaxLightness));
        expect(lum(c), lessThan(0.9)); // never pure white
        expect(HSLColor.fromColor(c).saturation, greaterThan(0.4));
        expect(HSLColor.fromColor(c).saturation, lessThan(0.9));
      }
      expect(lum(color.base.colors.first), inInclusiveRange(0.4, 0.55));
      expect(lum(color.base.colors[1]), inInclusiveRange(0.26, 0.38));
      expect(lum(color.base.colors.last), inInclusiveRange(0.15, 0.25));
      final rg = color.glow;
      expect(rg, isA<RadialGradient>());
      final glow = rg;
      expect(lum(glow.colors.first), inInclusiveRange(0.55, 0.72));
      expect(glow.colors.first.a, greaterThan(0.5));
      expect(glow.colors.last.a, 0.0); // glow fades to fully transparent
      expect(glow.colors[1].a, lessThan(glow.colors.first.a));
      expect(glow.colors[1].a, greaterThan(0.0));

      // A cool cover gets a bright blue-ish wash too (hue kept, slight drift).
      final blue = tvAmbientLayers(
        const CoverPalette(
          dominant: Color(0xFF2F6FE0),
          deep: Color(0xFF122A7A),
          card: Color(0xFF122A7A),
          onCard: Color(0xFFFFFFFF),
        ),
      );
      final h0 = HSLColor.fromColor(blue.base.colors.first).hue;
      final h2 = HSLColor.fromColor(blue.base.colors.last).hue;
      expect(h0, inInclusiveRange(190, 250));
      expect((h2 - h0).abs(), greaterThan(5)); // slight hue drift
      expect(lum(blue.base.colors.first), greaterThanOrEqualTo(0.4));

      // Black & white cover: neutral dark, slightly lighter than before.
      final mono = tvAmbientLayers(CoverPalette.fallback);
      expect(lum(mono.base.colors.first), inInclusiveRange(0.15, 0.24));
      expect(lum(mono.base.colors.last), lessThanOrEqualTo(0.1));
      for (final c in mono.base.colors) {
        expect(HSLColor.fromColor(c).saturation, lessThan(0.1));
      }

      // On the page: only vertical gradients (base + vignette) and a radial
      // glow — no diagonal gradient anywhere, no BackdropFilter.
      await open(t);
      final grads = <Gradient>[];
      for (final w in t.widgetList<DecoratedBox>(
        find.descendant(
          of: find.byType(TvNowPlaying),
          matching: find.byType(DecoratedBox),
        ),
      )) {
        final d = w.decoration;
        if (d is BoxDecoration && d.gradient != null) grads.add(d.gradient!);
      }
      expect(grads, isNotEmpty);
      for (final g in grads) {
        if (g is LinearGradient) {
          expect(g.begin, Alignment.topCenter, reason: '$g');
          expect(g.end, Alignment.bottomCenter, reason: '$g');
        } else if (g is RadialGradient) {
          expect(g.colors.last.a, 0.0);
        }
      }
      expect(find.byType(BackdropFilter), findsNothing);
      final base = t.widget<DecoratedBox>(
        find.byKey(const ValueKey('tv-np-ambient-base')),
      );
      final glowBox = t.widget<DecoratedBox>(
        find.byKey(const ValueKey('tv-np-ambient-glow')),
      );
      final bg = (base.decoration as BoxDecoration).gradient as LinearGradient;
      expect(bg.begin, Alignment.topCenter);
      expect(bg.end, Alignment.bottomCenter);
      for (final c in bg.colors) {
        expect(c.a, 1.0);
      }
      final pageGlow =
          (glowBox.decoration as BoxDecoration).gradient as RadialGradient;
      expect(pageGlow.colors.first.a, greaterThan(0.5));
      expect(pageGlow.colors.last.a, 0.0);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'exit hint: long OK at rest clears it; the page hides it as soon as tvExitHint is cleared',
    (t) async {
      await open(t);
      showTvExitHint();
      await t.pump();
      expect(tvExitHintShown, isTrue);
      expect(find.byKey(const ValueKey('tv-np-exit-hint')), findsOneWidget);

      // Long OK at rest = quick play/pause: any other action dismisses the hint.
      await hold(t, LogicalKeyboardKey.select, ms: 650);
      expect(app.playing, isFalse);
      expect(tvControlsShown, isFalse);
      expect(tvExitHintShown, isFalse);
      expect(find.byKey(const ValueKey('tv-np-exit-hint')), findsNothing);

      // The page only renders tvExitHint: main clearing it (3 s window
      // expired) removes the hint immediately.
      showTvExitHint();
      await t.pump();
      expect(find.byKey(const ValueKey('tv-np-exit-hint')), findsOneWidget);
      hideTvExitHint();
      await t.pump();
      expect(find.byKey(const ValueKey('tv-np-exit-hint')), findsNothing);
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
}

double mathMin(double a, double b) => a < b ? a : b;
double mathMax(double a, double b) => a > b ? a : b;
