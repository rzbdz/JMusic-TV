// Apple TV Now Playing: artwork, title/artist and lyrics show at rest, the
// controls stay hidden until OK, and the remote drives it directly:
//   at rest       OK = play/pause + overlay (on a lyric pick: seek there),
//                 LEFT/RIGHT = prev/next, UP/DOWN = pick a lyric,
//                 long OK = play/pause without the overlay
//   overlay up    LEFT/RIGHT = prev/next (±5 s on the scrubber, long press
//                 steps tracks), UP/DOWN cycles the focus zone:
//                 Play/Pause → scrubber → Like → Translate → Play/Pause,
//                 OK = Play/Pause (nothing on the scrubber), idle 5 s hides
//                 it while playing, paused keeps it up.
//   translation   default off for English lyrics, on for other languages;
//                 the Translate zone/button flips and remembers the choice.
//   like          Like zone: hold OK — ring + heart fill bottom-up over
//                 700 ms; early release cancels; completion toggles like and
//                 fires a short heart burst.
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
import 'package:yesplaymusic/ui.dart' show Cover;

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
    ref: m.Track(
      id: 'tv-np-1',
      name: '测试歌曲',
      source: 'test',
      duration: 200000,
    ),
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

  /// Raises the overlay (pause or play from rest) and leaves it there.
  Future<void> showOverlay(WidgetTester t) async {
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await settle(t);
    expect(tvControlsShown, isTrue);
  }

  testWidgets(
    'at rest: cover, title/artist and lyrics show; controls and focus ring stay hidden',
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
      expect(find.byKey(const ValueKey('tv-np-scrubber')), findsNothing);
      expect(tvControlsShown, isFalse);
      expect(tvScrubberFocused, isFalse);
      expect(tvLyricSelection, isNull);
      expect(tvNowPlayingActive, isTrue);
      expect(_focused('tv-np-page'), isTrue);
      expect(find.byKey(const ValueKey('tv-np-progress')), findsOneWidget);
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
        find.ancestor(of: find.byType(Cover), matching: find.byType(Container)).first,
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
    'at rest: short OK toggles play/pause and raises the overlay; paused keeps it, playing hides it after 5 s',
    (t) async {
      await open(t);
      expect(app.playing, isTrue);

      // Playing → pause: the overlay comes up and stays while paused.
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await settle(t);
      expect(t.takeException(), isNull);
      expect(app.playing, isFalse);
      expect(tvControlsShown, isTrue);
      expect(tvScrubberFocused, isFalse);
      expect(find.byKey(const ValueKey('tv-np-controls')), findsOneWidget);
      expect(find.byKey(const ValueKey('tv-np-scrubber')), findsOneWidget);
      expect(_focused('tv-np-page'), isTrue);
      await t.pump(const Duration(seconds: 10));
      expect(tvControlsShown, isTrue);

      // OK again → playing: the overlay stays for now, then hides after 5 s
      // without input.
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await settle(t);
      expect(app.playing, isTrue);
      expect(tvControlsShown, isTrue);
      await t.pump(const Duration(seconds: 3));
      expect(tvControlsShown, isTrue);
      await t.pump(const Duration(seconds: 3));
      expect(tvControlsShown, isFalse);
      expect(find.byKey(const ValueKey('tv-np-controls')), findsNothing);

      // Paused at rest → OK plays and shows the overlay, which then hides
      // itself after 5 s.
      await t.sendKeyEvent(LogicalKeyboardKey.select); // pause + overlay
      await settle(t);
      expect(app.playing, isFalse);
      expect(tvControlsShown, isTrue);
      await t.sendKeyEvent(LogicalKeyboardKey.select); // play, overlay stays
      await settle(t);
      expect(app.playing, isTrue);
      expect(tvControlsShown, isTrue);
      await t.pump(const Duration(seconds: 4));
      expect(tvControlsShown, isTrue);
      await t.pump(const Duration(seconds: 2));
      expect(tvControlsShown, isFalse);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets('at rest: LEFT/RIGHT skip tracks directly', (t) async {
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

    // Skipping never raises the overlay.
    expect(tvControlsShown, isFalse);
    await t.pump(const Duration(seconds: 3));
  });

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
      // pick and leaves playback running without showing the overlay.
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
    'at rest: long OK toggles play/pause, drops a pick and does not raise the overlay',
    (t) async {
      await open(t);
      expect(app.playing, isTrue);

      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump();
      expect(tvLyricSelection, 0);

      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump(const Duration(milliseconds: 650));
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await settle(t);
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
    'overlay: row skips tracks, UP/DOWN switch row <-> scrubber, scrubber seeks ±5 s, long press skips',
    (t) async {
      await open(t);
      await t.sendKeyEvent(LogicalKeyboardKey.select); // short OK: pause + overlay
      await settle(t);
      expect(tvControlsShown, isTrue);
      expect(app.playing, isFalse);
      expect(tvScrubberFocused, isFalse);
      expect(find.byKey(const ValueKey('tv-np-scrub-thumb')), findsNothing);

      // On the button row LEFT/RIGHT still skip tracks (not focus movement).
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await waitLyrics(t);
      expect(app.index, 1);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await waitLyrics(t);
      expect(app.index, 0);
      expect(app.position, 0);
      expect(tvControlsShown, isTrue);
      // Skipping started playback again; pause so the overlay stays up.
      app.pause();
      await t.pump();

      // UP moves the focus zone to the scrubber.
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump();
      expect(tvScrubberFocused, isTrue);
      expect(find.byKey(const ValueKey('tv-np-scrub-thumb')), findsOneWidget);

      // Short LEFT/RIGHT on the scrubber seek ±5 s instead of skipping.
      app.position = 20;
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.pump();
      expect(app.position, 15);
      expect(app.index, 0);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      expect(app.position, 20);
      expect(app.index, 0);

      // OK on the scrubber does nothing.
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await settle(t);
      expect(app.playing, isFalse);
      expect(tvScrubberFocused, isTrue);

      // Holding RIGHT on the scrubber steps to the next track instead of
      // seeking, and leaves playback to the normal next-track behaviour.
      await t.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await t.pump(const Duration(milliseconds: 650));
      await t.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await waitLyrics(t);
      expect(app.index, 1);
      expect(app.position, 0);
      expect(tvScrubberFocused, isTrue);
      app.pause();
      await t.pump();

      // DOWN returns to the button row; OK there toggles Play/Pause.
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      expect(tvScrubberFocused, isFalse);
      expect(find.byKey(const ValueKey('tv-np-scrub-thumb')), findsNothing);
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await settle(t);
      expect(app.playing, isTrue);
      expect(tvControlsShown, isTrue);

      // Long OK toggles play/pause once and never activates anything extra.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump(const Duration(milliseconds: 650));
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await settle(t);
      expect(app.playing, isFalse);
      expect(tvControlsShown, isTrue); // paused: stays up
      await t.pump(const Duration(seconds: 8));
      expect(tvControlsShown, isTrue);

      // Long OK again → playing, timer restarts, hides 5 s after the key.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump(const Duration(milliseconds: 650));
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      expect(app.playing, isTrue);
      await t.pump(const Duration(seconds: 3));
      expect(tvControlsShown, isTrue);
      await t.pump(const Duration(seconds: 3));
      expect(tvControlsShown, isFalse);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets('Back hook: hides the overlay, else drops a lyric pick', (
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

    // Visible overlay is hidden by Back and by Escape.
    expect(showTvControls(), isTrue);
    await t.pump();
    expect(tvControlsShown, isTrue);
    expect(hideTvControls(), isTrue);
    await t.pump();
    expect(tvControlsShown, isFalse);
    expect(tvScrubberFocused, isFalse);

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

  testWidgets('overlay buttons respond to pointer taps', (t) async {
    var queue = 0;
    await open(t, child: TvNowPlaying(onShowQueue: () => queue++));
    await t.sendKeyEvent(LogicalKeyboardKey.select); // overlay up (paused)
    await settle(t);
    expect(tvControlsShown, isTrue);
    expect(app.playing, isFalse);

    await t.tap(find.byKey(const ValueKey('tv-np-queue')));
    await t.pump();
    expect(queue, 1);
    expect(tvControlsShown, isTrue);

    expect(app.isLiked, isFalse);
    await t.tap(find.byKey(const ValueKey('tv-np-like')));
    await t.pump();
    expect(app.isLiked, isTrue);

    await t.tap(find.byKey(const ValueKey('tv-np-play')));
    await settle(t);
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
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump(const Duration(milliseconds: 650));
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await settle(t);
      expect(app.playing, !before);
      expect(toggles, 0);
      expect(tvControlsShown, isFalse);

      // Long right: still one next, no global long-press next.
      await t.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await t.pump(const Duration(milliseconds: 700));
      await t.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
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
    'translation: the Translate zone toggles translations and remembers the choice',
    (t) async {
      await open(t, translation: _enTrans);
      expect(_text('第二行译文'), findsNothing);
      await showOverlay(t);

      // The Translate button is in the pill when the song has translations.
      expect(find.byKey(const ValueKey('tv-np-trans')), findsOneWidget);

      // row → scrubber → like → trans.
      for (var i = 0; i < 3; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await t.pump();
      }
      expect(tvTransFocused, isTrue);

      // OK toggles translation on; the lines appear under the originals.
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.lyricTranslation, isTrue);
      expect(_text('第二行译文'), findsOneWidget);
      expect(_text('第一行译文'), findsOneWidget);
      expect(_text('Line two'), findsOneWidget); // original stays
      expect(tvTransFocused, isTrue);
      expect(tvControlsShown, isTrue);

      // OK again turns them off.
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.lyricTranslation, isFalse);
      expect(_text('第二行译文'), findsNothing);

      // UP wraps back to the Play/Pause row from Translate.
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump();
      expect(tvTransFocused, isFalse);

      // The explicit choice survives a rebuild (new page instance, same app):
      // force off persists for this song and others.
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
      await showOverlay(t);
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

  testWidgets('translation: no Translate button or zone without translations', (
    t,
  ) async {
    await open(t); // English lyrics without a translation
    await showOverlay(t);
    expect(find.byKey(const ValueKey('tv-np-trans')), findsNothing);
    // Zones: row → scrubber → like → row.
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pump();
    expect(tvScrubberFocused, isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pump();
    expect(tvLikeFocused, isTrue);
    expect(tvTransFocused, isFalse);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pump();
    expect(tvLikeFocused, isFalse);
    expect(tvScrubberFocused, isFalse);
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets(
    'like zone: holding OK fills the ring, early release cancels, completing likes with a burst; holding again unlikes',
    (t) async {
      await open(t);
      await showOverlay(t);
      expect(app.playing, isFalse);
      expect(app.isLiked, isFalse);

      // row → scrubber → like.
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.pump();
      expect(tvLikeFocused, isTrue);
      expect(find.byKey(const ValueKey('tv-np-like-ring')), findsOneWidget);

      // Early release (300 ms < 700 ms): cancelled, no like, no burst.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump(); // first frame starts the fill ticker
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('tv-np-like-ring')), findsOneWidget);
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();
      expect(app.isLiked, isFalse);
      expect(find.byKey(const ValueKey('tv-np-like-burst')), findsNothing);
      expect(tvLikeFocused, isTrue);

      // Moving zones mid-hold cancels too.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown); // like → scrubber
      await t.pump();
      expect(tvScrubberFocused, isTrue);
      await t.pump(const Duration(milliseconds: 600));
      expect(app.isLiked, isFalse);
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump();

      // Back to the Like zone: hold past 700 ms → liked + burst.
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp); // scrubber → like
      await t.pump();
      expect(tvLikeFocused, isTrue);
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      expect(app.isLiked, isFalse);
      await t.pump(const Duration(milliseconds: 400)); // 750 ms total
      expect(app.isLiked, isTrue);
      expect(app.playing, isFalse); // the like hold never toggles playback
      await t.pump(const Duration(milliseconds: 60));
      expect(find.byKey(const ValueKey('tv-np-like-burst')), findsOneWidget);
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump(const Duration(milliseconds: 600)); // burst done
      expect(find.byKey(const ValueKey('tv-np-like-burst')), findsNothing);
      expect(tvControlsShown, isTrue);
      expect(app.isLiked, isTrue);

      // Hold again on the liked track: unlikes, no burst.
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      await t.pump();
      await t.pump(const Duration(milliseconds: 750));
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
    'like zone: DOWN cycles back to the scrubber and then the row; OK on the row still plays',
    (t) async {
      await open(t);
      await showOverlay(t);
      // row → like (backward), like → scrubber, scrubber → row.
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      expect(tvLikeFocused, isTrue);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      expect(tvScrubberFocused, isTrue);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      expect(tvScrubberFocused, isFalse);
      expect(tvLikeFocused, isFalse);
      // Short OK on the row resumes playback.
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await settle(t);
      expect(app.playing, isTrue);
      expect(tvControlsShown, isTrue);
      await t.pump(const Duration(seconds: 8));
      expect(tvControlsShown, isFalse);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets('pointer tap on the like button toggles immediately with a burst', (
    t,
  ) async {
    await open(t);
    await showOverlay(t);
    expect(app.isLiked, isFalse);
    await t.tap(find.byKey(const ValueKey('tv-np-like')));
    await t.pump();
    expect(app.isLiked, isTrue);
    await t.pump(const Duration(milliseconds: 80));
    expect(find.byKey(const ValueKey('tv-np-like-burst')), findsOneWidget);
    await t.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const ValueKey('tv-np-like-burst')), findsNothing);
    // Tapping again unlikes without a burst.
    await t.tap(find.byKey(const ValueKey('tv-np-like')));
    await t.pump();
    expect(app.isLiked, isFalse);
    await t.pump(const Duration(milliseconds: 80));
    expect(find.byKey(const ValueKey('tv-np-like-burst')), findsNothing);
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

      // Asking for the hint again dismisses the overlay and brings it back.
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

  testWidgets('exit hint: Back hook clears the hint but is not counted as consumed', (
    t,
  ) async {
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
  });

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
