// Apple TV Now Playing: artwork, title/artist and lyrics show at rest, the
// controls stay hidden until OK, and the remote drives it directly. The
// transition table in docs/tv-now-playing-state-machine.md is the source of
// truth:
//   Hidden            OK short = play/pause + controls (on a lyric pick:
//                     seek there), OK long = play/pause only,
//                     LEFT/RIGHT = prev/next, UP/DOWN = pick a lyric.
//   ControlsRow(i)    LEFT/RIGHT short = move focus, long = prev/next,
//                     UP = scrubber, DOWN = no-op, OK short = activate the
//                     focused button, OK long = like gesture.
//   ControlsScrubber  LEFT/RIGHT short = seek ±5 s, long = prev/next,
//                     DOWN = row (remembers the button), OK short = no-op.
//   Like gesture      hold OK (anywhere while controls are shown) — ring +
//                     heart fill bottom-up over 700 ms; early release or a
//                     focus change cancels; completion toggles like (burst
//                     when liking); on a liked track the heart drains.
//   Auto-hide         5 s without input while playing; paused never hides.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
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

import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

class _LyricsSource extends Source {
  _LyricsSource(this._lrc, {this._translation = ''});
  final String _lrc;
  final String _translation;

  @override
  m.SourceInfo get info => const m.SourceInfo(id: 'test', name: 'Test');

  @override
  Set<String> get ops => const {Op.lyrics, Op.stream};

  @override
  Future<m.Lyrics> lyrics(String id) async =>
      m.Lyrics(lrc: _lrc, translation: _translation);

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
    Locale locale = const Locale('zh'),
  }) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);

    app.sources.add(_LyricsSource(lrc ?? _lrc, translation: translation ?? ''));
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

  /// Background colour of a control button's disc.
  Color? buttonColor(WidgetTester t, String id) {
    final f = find.descendant(
      of: find.byKey(ValueKey(id)),
      matching: find.byType(AnimatedContainer),
    );
    final ac = t.widget<AnimatedContainer>(f.first);
    return (ac.decoration as BoxDecoration?)?.color;
  }

  testWidgets(
    'at rest: cover, title/artist and lyrics show; controls stay hidden',
    (t) async {
      await open(t);
      expect(t.takeException(), isNull);

      expect(find.byType(Cover), findsOneWidget);
      expect(_text('测试歌曲'), findsOneWidget);
      expect(_text('测试歌手'), findsOneWidget);
      // The sung line and its neighbours are drawn.
      expect(_text('Line one'), findsOneWidget);
      expect(_text('Line two'), findsOneWidget);
      expect(_text('Line three'), findsOneWidget);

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
    'layout: cover has a generous left inset and its top aligns with the lyric window top',
    (t) async {
      await open(t);
      const w = 1280.0, h = 720.0;
      const edgeX = w * 0.072; // 92.16
      const slot = h * 0.118; // 84.96
      const lyricsTop = (h - slot * 5) / 2; // 147.6

      final cover = t.getRect(find.byType(Cover));
      expect(cover.left, closeTo(edgeX, 0.5));
      expect(cover.left, greaterThan(80)); // wider than the old 57.6 inset
      expect(cover.top, closeTo(lyricsTop, 0.5));
      const edgeY = h * 0.075;
      const maxCover = h - lyricsTop - edgeY - 150;
      expect(
        cover.width,
        closeTo(mathMin(h * 0.52, mathMin(w * 0.30, maxCover)), 0.5),
      );

      // The cover is square (no rounded corners) with a soft drop shadow.
      final coverWidget = t.widget<Cover>(find.byType(Cover));
      expect(coverWidget.r, 0);
      final coverBox = t.widget<Container>(
        find
            .ancestor(of: find.byType(Cover), matching: find.byType(Container))
            .first,
      );
      final boxShadow =
          (coverBox.decoration as BoxDecoration).boxShadow?.single;
      expect(boxShadow, isNotNull);
      expect(boxShadow!.blurRadius, greaterThanOrEqualTo(16));
      expect(boxShadow.offset.dy, greaterThan(0));

      // Every text carries a subtle drop shadow (title, artist, lyrics).
      for (final label in ['测试歌曲', '测试歌手', 'Line one', 'Line two']) {
        final w = t.widget<CjkText>(_text(label));
        expect(w.style?.shadows, isNotEmpty, reason: label);
        expect(w.style!.shadows!.first.blurRadius, greaterThan(0));
      }

      // Title and artist sit under the cover.
      final title = t.getRect(_text('测试歌曲'));
      final artist = t.getRect(_text('测试歌手'));
      expect(title.top, greaterThan(cover.bottom));
      expect(artist.top, greaterThanOrEqualTo(title.bottom));

      // The lyric window hangs from the same top baseline: with the sung line
      // at index 1 the window shows the placeholder row then line one, so
      // line one starts one slot below the shared top.
      final lineOne = t.getRect(_text('Line one'));
      expect(lineOne.top, greaterThanOrEqualTo(lyricsTop + slot - 0.5));
      expect(lineOne.bottom, lessThanOrEqualTo(lyricsTop + slot * 2 + 0.5));
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'visual states: paused cover shrinks to 0.92; the controls lift and shrink cover + lyrics together',
    (t) async {
      await open(t);
      const w = 1280.0, h = 720.0;
      const edgeX = w * 0.072;
      const edgeY = h * 0.075;
      const baseSlot = h * 0.118;
      const baseTop = (h - baseSlot * 5) / 2;
      final baseCover = mathMin(
        h * 0.52,
        mathMin(w * 0.30, h - baseTop - edgeY - 150),
      );

      final rest = t.getRect(find.byType(Cover));
      expect(rest.width, closeTo(baseCover, 0.5));
      expect(rest.top, closeTo(baseTop, 0.5));

      // Controls shown (entered from a pause): content lifts and shrinks to
      // 0.93; the paused cover is another 0.92 smaller, top-left anchored, so
      // the cover top still sits on the lyric window top.
      await showControls(t);
      final shown = t.getRect(find.byType(Cover));
      expect(shown.top, lessThan(rest.top - 30)); // lifted up
      expect(shown.left, closeTo(edgeX, 0.5)); // top-left anchored
      expect(shown.width, closeTo(baseCover * 0.93 * 0.92, 1.0));

      const slotShown = baseSlot * 0.93;
      // The sung line (index 1) starts two rows plus the row padding below
      // the shared top baseline — the same baseline as the cover top.
      final sung = t.getRect(_text('Line two'));
      expect(sung.top, closeTo(shown.top + slotShown * 2.08, 1.5));

      // One progress line with elapsed / remaining labels above its ends.
      // No second scrubber widget.
      expect(find.byKey(const ValueKey('tv-np-scrub-thumb')), findsNothing);
      final elapsed = t.getRect(find.byKey(const ValueKey('tv-np-elapsed')));
      final remaining = t.getRect(
        find.byKey(const ValueKey('tv-np-remaining')),
      );
      expect(elapsed.left, closeTo(edgeX, 0.5));
      expect(remaining.right, closeTo(w - edgeX, 0.5));
      expect(elapsed.bottom, lessThanOrEqualTo(h - 18 + 0.5)); // above line
      expect(_text('0:12'), findsOneWidget);
      expect(_text('-3:08'), findsOneWidget); // 200 s − 12 s remaining

      // Back to rest: no labels, cover back at the base size.
      await press(t, LogicalKeyboardKey.escape);
      expect(tvControlsShown, isFalse);
      expect(find.byKey(const ValueKey('tv-np-elapsed')), findsNothing);
      final back = t.getRect(find.byType(Cover));
      expect(back.width, closeTo(baseCover * 0.92, 1.0));
      expect(back.top, closeTo(baseTop, 0.5));
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'visual states: playing cover is full size again; controls are plain round discs with no tray',
    (t) async {
      await open(t);
      final rest = t.getRect(find.byType(Cover));

      // Pause at rest with a long OK (no controls): the cover shrinks in place.
      await hold(t, LogicalKeyboardKey.select, ms: 650);
      expect(app.playing, isFalse);
      expect(tvControlsShown, isFalse);
      final paused = t.getRect(find.byType(Cover));
      expect(paused.width, closeTo(rest.width * 0.92, 1.0));
      expect(paused.left, closeTo(rest.left, 0.5));
      expect(paused.top, closeTo(rest.top, 0.5));

      // Resume with a long OK: full size again.
      await hold(t, LogicalKeyboardKey.select, ms: 650);
      expect(app.playing, isTrue);
      expect(tvControlsShown, isFalse);
      final playing = t.getRect(find.byType(Cover));
      expect(playing.width, closeTo(rest.width, 1.0));
      await t.pump(const Duration(seconds: 3));

      // Raise the controls by pausing (playing → short OK).
      await press(t, LogicalKeyboardKey.select);
      expect(app.playing, isFalse);
      expect(tvControlsShown, isTrue);
      final row = find.byKey(const ValueKey('tv-np-controls'));
      expect(row, findsOneWidget);
      // No tray / mask behind the buttons: no DecoratedBox in the row's
      // ancestor chain and no blur anywhere on the page.
      expect(
        find.ancestor(of: row, matching: find.byType(DecoratedBox)),
        findsNothing,
      );
      expect(find.byType(BackdropFilter), findsNothing);

      // Focused = filled white disc with a dark glyph.
      expect(buttonColor(t, 'tv-np-play'), white);
      final playGlyph = t.widget<Ico>(
        find.descendant(
          of: find.byKey(const ValueKey('tv-np-play')),
          matching: find.byType(Ico),
        ),
      );
      expect(playGlyph.color, darkInk);
      // Unfocused = translucent bare disc with a light glyph.
      final nextColor = buttonColor(t, 'tv-np-next');
      expect(nextColor, isNot(white));
      expect(nextColor!.a, lessThan(1.0));
      final nextGlyph = t.widget<Ico>(
        find.descendant(
          of: find.byKey(const ValueKey('tv-np-next')),
          matching: find.byType(Ico),
        ),
      );
      expect(nextGlyph.color, white);

      // Moving the focus moves the filled disc.
      await press(t, LogicalKeyboardKey.arrowRight);
      expect(tvFocusedControl, 'tv-np-next');
      expect(buttonColor(t, 'tv-np-next'), white);
      expect(buttonColor(t, 'tv-np-play'), isNot(white));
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

      // No translations, no queue: mode · prev · play · next · like.
      await press(t, LogicalKeyboardKey.arrowRight);
      expect(tvFocusedControl, 'tv-np-next');
      await press(t, LogicalKeyboardKey.arrowRight);
      expect(tvFocusedControl, 'tv-np-like');
      // RIGHT at the last button stays.
      await press(t, LogicalKeyboardKey.arrowRight);
      expect(tvFocusedControl, 'tv-np-like');

      await press(t, LogicalKeyboardKey.arrowLeft);
      expect(tvFocusedControl, 'tv-np-next');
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
    'like gesture: holding OK anywhere with controls shown fills the ring; completing likes with a burst; holding again unlikes',
    (t) async {
      await open(t);
      await showControls(t);
      expect(app.playing, isFalse);
      expect(app.isLiked, isFalse);
      expect(tvFocusedControl, 'tv-np-play');

      // OK down on Play/Pause starts filling the ring immediately.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('tv-np-like-ring')), findsOneWidget);
      expect(app.isLiked, isFalse);

      // Release between the long-press threshold and the like duration
      // (600 ms): a long OK that did not complete → cancels, nothing happens.
      await t.pump(const Duration(milliseconds: 300));
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.isLiked, isFalse);
      expect(app.playing, isFalse); // Play/Pause was not activated
      expect(find.byKey(const ValueKey('tv-np-like-burst')), findsNothing);
      expect(find.byKey(const ValueKey('tv-np-like-ring')), findsNothing);

      // A short OK (< 550 ms) is still a normal activation of the focused
      // Play/Pause button, and the half-filled ring is cancelled.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('tv-np-like-ring')), findsOneWidget);
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.playing, isTrue);
      expect(app.isLiked, isFalse);
      expect(find.byKey(const ValueKey('tv-np-like-burst')), findsNothing);
      app.pause();
      await t.pump();

      // Hold OK for 700+ ms on the Play/Pause focus: likes, never toggles
      // playback, and fires the burst.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      expect(app.isLiked, isFalse);
      expect(find.byKey(const ValueKey('tv-np-like-ring')), findsOneWidget);
      await t.pump(const Duration(milliseconds: 400)); // 750 ms total
      expect(app.isLiked, isTrue);
      expect(app.playing, isFalse);
      await t.pump(const Duration(milliseconds: 60));
      expect(find.byKey(const ValueKey('tv-np-like-burst')), findsOneWidget);
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const ValueKey('tv-np-like-burst')), findsNothing);
      expect(tvControlsShown, isTrue);
      expect(app.isLiked, isTrue);

      // Hold again on the liked track: the heart drains, then unlikes with no
      // burst.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      expect(find.byKey(const ValueKey('tv-np-like-ring')), findsOneWidget);
      expect(app.isLiked, isTrue);
      await t.pump(const Duration(milliseconds: 450));
      expect(app.isLiked, isFalse);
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

      // On the scrubber: hold OK → likes, focus stays on the line.
      await press(t, LogicalKeyboardKey.arrowUp);
      expect(tvScrubberFocused, isTrue);
      await hold(t, LogicalKeyboardKey.select, ms: 750);
      expect(app.isLiked, isTrue);
      expect(tvScrubberFocused, isTrue);
      expect(app.playing, isFalse);
      // Unlike again.
      await hold(t, LogicalKeyboardKey.select, ms: 750);
      expect(app.isLiked, isFalse);
      expect(tvScrubberFocused, isTrue);
      expect(app.playing, isFalse);

      // Moving focus mid-hold cancels the gesture and the pending press.
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(tvFocusedControl, 'tv-np-play');
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await t.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const ValueKey('tv-np-like-ring')), findsOneWidget);
      await press(t, LogicalKeyboardKey.arrowRight); // play → next
      expect(tvFocusedControl, 'tv-np-next');
      expect(find.byKey(const ValueKey('tv-np-like-ring')), findsNothing);
      await t.pump(const Duration(milliseconds: 700));
      expect(app.isLiked, isFalse);
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      // The release did not activate the newly focused Next button either.
      expect(app.index, 0);
      expect(app.playing, isFalse);

      // Back mid-hold hides the controls and cancels the like.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await t.pump(const Duration(milliseconds: 250));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(tvControlsShown, isFalse);
      await t.pump(const Duration(milliseconds: 700));
      expect(app.isLiked, isFalse);
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.isLiked, isFalse);
      expect(tvControlsShown, isFalse);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'short OK activates the focused button: mode, prev, next, play, like',
    (t) async {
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

      // like button toggles immediately with a burst.
      await press(t, LogicalKeyboardKey.arrowRight); // prev → play
      await press(t, LogicalKeyboardKey.arrowRight); // play → next
      await press(t, LogicalKeyboardKey.arrowRight); // next → like
      expect(tvFocusedControl, 'tv-np-like');
      await press(t, LogicalKeyboardKey.select);
      expect(app.isLiked, isTrue);
      await t.pump(const Duration(milliseconds: 60));
      expect(find.byKey(const ValueKey('tv-np-like-burst')), findsOneWidget);
      await t.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const ValueKey('tv-np-like-burst')), findsNothing);
      expect(app.playing, isFalse);
      await t.pump(const Duration(seconds: 8));
    },
  );

  testWidgets('queue button opens the queue sheet via the host callback', (
    t,
  ) async {
    var queue = 0;
    await open(t, child: TvNowPlaying(onShowQueue: () => queue++));
    await showControls(t);
    expect(find.byKey(const ValueKey('tv-np-trans')), findsNothing);
    // mode · prev · play · next · like · queue.
    await press(t, LogicalKeyboardKey.arrowLeft); // play → prev
    await press(t, LogicalKeyboardKey.arrowLeft); // prev → mode
    for (var i = 0; i < 5; i++) {
      await press(t, LogicalKeyboardKey.arrowRight);
    }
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

    // Like: immediate toggle with a burst; tap again unlikes without one.
    expect(app.isLiked, isFalse);
    await t.tap(find.byKey(const ValueKey('tv-np-like')));
    await t.pump();
    expect(app.isLiked, isTrue);
    await t.pump(const Duration(milliseconds: 80));
    expect(find.byKey(const ValueKey('tv-np-like-burst')), findsOneWidget);
    await t.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const ValueKey('tv-np-like-burst')), findsNothing);
    await t.tap(find.byKey(const ValueKey('tv-np-like')));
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
    expect(_text('Line one translated'), findsOneWidget);
    expect(_text('Line three translated'), findsOneWidget);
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
      // mode · prev · play · next · like · 译.
      expect(find.byKey(const ValueKey('tv-np-trans')), findsOneWidget);
      await press(t, LogicalKeyboardKey.arrowRight); // play → next
      await press(t, LogicalKeyboardKey.arrowRight); // next → like
      await press(t, LogicalKeyboardKey.arrowRight); // like → 译
      expect(tvFocusedControl, 'tv-np-trans');
      expect(tvTransFocused, isTrue);

      // OK toggles translation on; the lines appear under the originals.
      await press(t, LogicalKeyboardKey.select);
      expect(app.lyricTranslation, isTrue);
      expect(_text('第二行译文'), findsOneWidget);
      expect(_text('第一行译文'), findsOneWidget);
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
    // Row ends at Like: RIGHT clamps there and never reaches a Translate
    // control.
    for (var i = 0; i < 6; i++) {
      await press(t, LogicalKeyboardKey.arrowRight);
    }
    expect(tvFocusedControl, 'tv-np-like');
    expect(tvTransFocused, isFalse);
    expect(tvLikeFocused, isTrue);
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
