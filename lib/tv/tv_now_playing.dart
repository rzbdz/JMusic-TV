// Apple TV–style Now Playing for the 10-foot layout.
//
// Full-screen ambient gradient derived from the cover, large artwork with the
// track info on the left, large lyrics on the right, a thin persistent
// progress line at the bottom edge, and plain round controls that stay hidden
// until the remote asks for them. On the TV (reduceMotion) everything is
// static: no blur, no tickers, no per-frame animation — only the cover-colour
// crossfade runs when motion is enabled.
//
// Remote state machine (docs/tv-now-playing-state-machine.md is the source of
// truth; the page decodes the remote itself and the app-wide long-press
// handler in tv_input.dart steps aside while this page is open):
//
// Hidden (no controls — "listening mode")
// - short OK, no lyric pick: togglePlay(), then reveal the controls focused on
//   Play/Pause. Paused → they stay; playing → they auto-hide after 5 s.
// - short OK with a lyric pick: seek to the picked line, clear the pick
//   (controls stay hidden);
// - long OK: togglePlay() without pulling up the controls; drops a pick;
// - LEFT / RIGHT (short or long): previous / next track, once per press;
// - UP / DOWN: move a lyric pick through the lyrics without touching
//   playback (repeats walk);
// - Back: clears the pick, otherwise leaves the page (see main.dart).
//
// ControlsRow(i) (controls visible — "operating mode")
// Buttons left → right: shuffle · prev · play/pause · next · like · 译? ·
// queue?. Focus starts on play/pause; it never wraps.
// - LEFT / RIGHT short: move focus between buttons (never skips a track);
//   long (≥ [tvLongOk]): prev(restart:false) / next(), focus stays put;
// - UP: focus the persistent bottom progress line → ControlsScrubber;
//   DOWN: no-op;
// - short OK: activate the focused button;
// - long OK (anywhere while controls are shown): the like gesture — the ring
//   around the heart fills clockwise while the heart fills bottom-up over
//   [tvLikeHold]; releasing early cancels; reaching 1.0 toggles like (burst
//   when liking) and clears the hold. On a liked track the heart drains;
// - Back / Escape: hide the controls (stay on the page).
//
// ControlsScrubber (controls visible, progress line focused)
// - LEFT / RIGHT short: seek ∓ / ± 5 s (on key-up, so a hold never seeks
//   first); long: prev(restart:false) / next();
// - UP: no-op; DOWN: back to ControlsRow (remembers the focused button);
// - short OK: no-op; long OK: the same global like gesture;
// - Back / Escape: hide the controls.
//
// Auto-hide: armed only while playing and restarted by every key / pointer
// interaction; paused never auto-hides.
//
// Exit hint: the app can raise a small gray "press back again to exit" line
// under the artist via [showTvExitHint] (used when Back from the home page
// opens Now Playing). It is cleared as soon as the user does anything else:
// showing the controls, picking a lyric, skipping, changing track, hiding the
// controls or leaving the page.
//
// Visuals: the cover is a square (no rounding) with a soft drop shadow, and
// every piece of text carries a subtle drop shadow for legibility over the
// ambient gradient. Both are requested on TV, so they are applied directly
// rather than through motionShadows(). While paused the cover shrinks to 0.92
// (top-left anchored, animated ~300 ms; instant under reduceMotion). When the
// controls are shown the cover + lyrics shift up and shrink to ~0.93 to make
// room, the buttons are plain round discs (focused = filled white circle with
// a dark glyph, unfocused = translucent bare) with no tray or mask behind
// them, and the one persistent progress line at the bottom edge becomes
// focusable with elapsed / remaining labels above its ends.
//
// Translation: shown under the original lyric lines (smaller, dimmer) when
// on. Default: off for English lyrics, on for other languages, falling back
// to the UI language when the lyrics have no letters. The Translate button
// stores an explicit on/off choice in the app prefs (AppState.lyricTranslation).

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../cover_color.dart';
import '../data.dart';
import '../l10n/l10n.dart';
import '../motion.dart';
import '../state.dart';
import '../theme.dart';
import '../ui.dart';

// ───────────── Controls overlay hooks ─────────────

/// How long the controls stay up without a remote key or a click while
/// playing. While paused the controls never hide themselves.
const Duration tvControlsAutoHide = Duration(seconds: 5);

/// Hold time of a D-pad key that counts as a long press: long OK (play/pause
/// at rest, the like gesture with the controls shown) and long LEFT/RIGHT
/// (previous / next track). Matches the app-wide long-press duration in
/// tv_input.dart.
const Duration tvLongOk = Duration(milliseconds: 550);

/// Hold time of the like gesture: the ring fills from 0 to 1 over this
/// duration and toggles like / unlike when it completes.
const Duration tvLikeHold = Duration(milliseconds: 700);

/// Whether the TV Now Playing controls are visible.
///
/// Shared with the app-wide remote key handling:
/// - Back: `if (hideTvControls()) return true;` before closing Now Playing
///   (it hides the controls, or clears a lyric pick, whichever is present);
/// - the app-wide long-press handler in tv_input.dart bypasses itself while
///   [tvNowPlayingActive] is true, because this page decodes the remote
///   itself.
final ValueNotifier<bool> tvControlsVisible = ValueNotifier<bool>(false);

/// Whether the TV Now Playing controls are currently visible.
bool get tvControlsShown => tvControlsVisible.value;

_TvNowPlayingState? _active;

/// Whether TV Now Playing is on screen and open.
bool get tvNowPlayingActive => _active != null && _active!._open;

/// Lyric line picked with UP/DOWN while the controls are hidden, or null.
int? get tvLyricSelection => _active?._sel;

/// Whether the bottom persistent progress line holds the focus (scrubber).
bool get tvScrubberFocused =>
    _active != null && _active!._shown && _active!._zone == _Zone.scrubber;

/// Whether the Like button is the focused button of the row.
bool get tvLikeFocused => _active?._focusedControl == 'tv-np-like';

/// Whether the Translate button is the focused button of the row.
bool get tvTransFocused => _active?._focusedControl == 'tv-np-trans';

/// The focused control while the controls are shown: a button id such as
/// `tv-np-play` / `tv-np-like`, `scrubber` for the progress line, or null
/// when the controls are hidden.
String? get tvFocusedControl => _active?._focusedControl;

/// Shows the controls on the Play/Pause button. Returns false when TV Now
/// Playing is not on screen.
bool showTvControls() {
  final s = _active;
  if (s == null) return false;
  s._setShown(true);
  return true;
}

/// Hides the controls when they are visible, otherwise drops a lyric pick.
/// Returns true when it consumed something (so Back can stop before the page
/// closes), false otherwise.
///
/// A visible [tvExitHint] is cleared as a side effect but does not count as
/// consumed: the 3-second second-Back-to-exit rule should check
/// [tvExitHintShown] before calling this.
bool hideTvControls() {
  hideTvExitHint();
  final s = _active;
  if (s == null) return false;
  if (s._shown) {
    s._setShown(false);
    return true;
  }
  if (s._sel != null) {
    s._setSel(null);
    return true;
  }
  return false;
}

/// Toggles the controls. Returns false when TV Now Playing is not on screen.
bool toggleTvControls() {
  final s = _active;
  if (s == null) return false;
  s._setShown(!s._shown);
  return true;
}

/// Whether the global "press back again to exit" hint under the cover is on.
///
/// The app raises it with [showTvExitHint] when Back from the home page opens
/// Now Playing, and uses [tvExitHintShown] for its 3-second second-Back exit
/// rule. The page drops the hint by itself as soon as the user does anything
/// else (controls shown, lyric pick, skip, track change, leaving).
final ValueNotifier<bool> tvExitHint = ValueNotifier<bool>(false);

/// Whether the exit hint is currently requested.
bool get tvExitHintShown => tvExitHint.value;

/// Shows the exit hint under the artist line. Works whether or not the page
/// is mounted yet (call it around opening Now Playing); visible controls or
/// a lyric pick are dismissed so the page is at rest.
void showTvExitHint() {
  final s = _active;
  if (s != null) {
    if (s._shown) s._setShown(false);
    if (s._sel != null) s._setSel(null);
  }
  tvExitHint.value = true;
}

/// Clears the exit hint. Works even when the page is not mounted.
void hideTvExitHint() {
  if (tvExitHint.value) tvExitHint.value = false;
}
// ───────────── Page ─────────────

class TvNowPlaying extends StatefulWidget {
  const TvNowPlaying({super.key, this.onShowQueue});

  /// Opens the queue (the existing D-pad navigable queue sheet); the queue
  /// button is omitted when null.
  final VoidCallback? onShowQueue;

  @override
  State<TvNowPlaying> createState() => _TvNowPlayingState();
}

/// Focus of the shown controls (see docs/tv-now-playing-state-machine.md).
enum _Zone { row, scrubber }

/// Index of Play/Pause in the button row: shuffle · prev · **play** · next ·
/// like · 译? · queue?.
const int _playButtonIndex = 2;

class _TvNowPlayingState extends State<TvNowPlaying>
    with TickerProviderStateMixin {
  /// Holds the focus for the whole page. The buttons and the progress line
  /// are drawn, not focused: the remote's keys are decoded here so the same
  /// arrow keys can mean prev/next (or lyric walking) at rest, move the focus
  /// between buttons while the controls are shown, or seek on the scrubber.
  final FocusNode _pageNode = FocusNode(debugLabel: 'tv-np-page');

  /// Whether the controls are shown (ControlsRow / ControlsScrubber).
  bool _shown = false;

  /// Whether the page was open on the last build.
  bool _open = false;

  /// [AppState.playing] as last seen, to re-arm the idle timer when playback
  /// resumes or to keep the controls up when it pauses.
  bool _wasPlaying = false;

  /// Controls focus: the button row or the persistent progress line.
  _Zone _zone = _Zone.row;

  /// Focused button inside the row (index into [_rowIds]). Kept while the
  /// scrubber holds the focus so DOWN returns to the last focused button.
  int _rowIndex = _playButtonIndex;

  /// Lyric line picked with UP/DOWN while the controls are hidden; OK seeks
  /// to it. Null while the lyrics follow playback.
  int? _sel;

  String? _trackKey;

  // Short vs long OK. At rest the long press toggles play/pause. While the
  // controls are shown, long OK is the like gesture: the fill runs from the
  // moment OK goes down (it only toggles like if held for [tvLikeHold]).
  Timer? _okTimer;
  bool _okHeld = false;
  bool _okLong = false;

  Timer? _hideTimer;

  // LEFT/RIGHT while the controls are shown: a short press moves the focus
  // (button row) or seeks ±5 s (scrubber) on key-up; holding past [tvLongOk]
  // steps to the previous / next track instead.
  Timer? _arrowTimer;
  bool _arrowHeld = false;
  bool _arrowLong = false;

  // Like gesture: holding OK anywhere while the controls are shown fills the
  // ring (0 → 1 over [tvLikeHold]) and the heart bottom-up; completing
  // toggles like, releasing early (or changing focus / backing out) cancels.
  late final AnimationController _likeFill = AnimationController(
    vsync: this,
    duration: tvLikeHold,
  )..addStatusListener(_onLikeFillStatus);

  // Short heart burst played when a like lands.
  late final AnimationController _burst = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );

  // mpv ticks the position ~10 times a second, but the lyrics only change
  // with the sung line: listen to [AppState.pos] and rebuild only then.
  AppState? _posApp;
  int _singing = -2;
  int _anchor = -2;
  List<LyricLine>? _lines;

  @override
  void initState() {
    super.initState();
    _active = this;
    tvControlsVisible.value = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _pageNode.requestFocus();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = context.app;
    if (identical(app, _posApp)) return;
    _posApp?.pos.removeListener(_onPos);
    _posApp = app;
    app.pos.addListener(_onPos);
    _singing = app.lyricIndex;
    _anchor = app.lyricAnchorIndex;
    _lines = app.lyricLines;
    _trackKey = app.track.key;
  }

  void _onPos() {
    final app = _posApp;
    if (app == null || !mounted) return;
    final singing = app.lyricIndex;
    final anchor = app.lyricAnchorIndex;
    final lines = app.lyricLines;
    if (singing == _singing && anchor == _anchor && identical(lines, _lines)) {
      return;
    }
    setState(() {
      _singing = singing;
      _anchor = anchor;
      if (!identical(lines, _lines)) {
        _lines = lines;
        _sel = null;
      }
    });
  }

  @override
  void dispose() {
    _posApp?.pos.removeListener(_onPos);
    _okTimer?.cancel();
    _hideTimer?.cancel();
    _arrowTimer?.cancel();
    _likeFill.dispose();
    _burst.dispose();
    _pageNode.dispose();
    if (identical(_active, this)) {
      _active = null;
      tvControlsVisible.value = false;
      hideTvExitHint();
    }
    super.dispose();
  }

  /// Button row for the current state, left → right:
  /// shuffle · prev · play/pause · next · like · 译? · queue?.
  List<String> _rowIds(AppState app) {
    final hasTrans = app.lyricLines.any((l) => l.trans.isNotEmpty);
    return [
      'tv-np-mode',
      'tv-np-prev',
      'tv-np-play',
      'tv-np-next',
      'tv-np-like',
      if (hasTrans) 'tv-np-trans',
      if (widget.onShowQueue != null) 'tv-np-queue',
    ];
  }

  /// Id of the focused button, `scrubber` for the progress line, or null
  /// while the controls are hidden.
  String? get _focusedControl {
    if (!_shown) return null;
    if (_zone == _Zone.scrubber) return 'scrubber';
    final app = _posApp;
    if (app == null) return null;
    final ids = _rowIds(app);
    return ids[_rowIndex.clamp(0, ids.length - 1)];
  }

  void _setShown(bool v) {
    if (!mounted || _shown == v) return;
    _cancelOkHold();
    _clearArrow();
    setState(() {
      _shown = v;
      if (v) {
        _zone = _Zone.row;
        _rowIndex = _playButtonIndex;
        _sel = null;
      }
    });
    tvControlsVisible.value = v;
    if (v) hideTvExitHint();
    _wasPlaying = _posApp?.playing ?? false;
    if (v) {
      _pokeIdle();
    } else {
      _hideTimer?.cancel();
      _hideTimer = null;
    }
  }

  void _clearArrow() {
    _arrowTimer?.cancel();
    _arrowTimer = null;
    _arrowHeld = false;
    _arrowLong = false;
  }

  void _setZone(_Zone z) {
    if (_zone == z || !mounted) return;
    _clearArrow();
    _cancelOkHold();
    setState(() => _zone = z);
  }

  /// Drops an OK press in progress (early release, focus change, Back, skip):
  /// the pending short-press action is forgotten and the like ring resets.
  void _cancelOkHold() {
    _okTimer?.cancel();
    _okTimer = null;
    _okHeld = false;
    _okLong = false;
    _cancelLikeFill();
  }

  void _cancelLikeFill() {
    _likeFill.stop();
    if (_likeFill.value != 0) _likeFill.value = 0;
  }

  /// The like ring reached 1.0 while OK is still held with the controls
  /// shown: toggle like (firing the burst when liking) and clear the ring.
  void _onLikeFillStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    final app = _posApp;
    if (app == null || !_okHeld || !_shown) return;
    final wasLiked = app.isLiked;
    app.toggleLike();
    _likeFill.value = 0;
    if (!wasLiked) _burst.forward(from: 0);
    _pokeIdle();
  }

  void _toggleLike(AppState app) {
    final wasLiked = app.isLiked;
    app.toggleLike();
    if (!wasLiked) _burst.forward(from: 0);
  }

  void _setSel(int? i) {
    if (_sel == i || !mounted) return;
    if (i != null) hideTvExitHint();
    setState(() => _sel = i);
  }

  /// Restarts the controls' idle timer (any remote key or click). They only
  /// hide themselves while playing: paused they stay up until OK resumes
  /// playback or Back hides them.
  void _pokeIdle() {
    if (!_shown) return;
    _hideTimer?.cancel();
    _hideTimer = null;
    if (!(_posApp?.playing ?? false)) return;
    _hideTimer = Timer(tvControlsAutoHide, () {
      _hideTimer = null;
      if (mounted && _shown) _setShown(false);
    });
  }

  static bool _isOk(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.gameButtonA;

  KeyEventResult _onPageKey(FocusNode node, KeyEvent e) {
    final app = _posApp;
    if (app == null || !mounted || !_open || !app.npOpen) {
      return KeyEventResult.ignored;
    }
    final key = e.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      if (e is! KeyDownEvent) {
        return _shown || _sel != null
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      }
      if (_shown) {
        _setShown(false);
        return KeyEventResult.handled;
      }
      if (_sel != null) {
        _setSel(null);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      return _onHorizontal(app, key, e);
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      return _onVertical(app, key, e);
    }
    if (_isOk(key)) return _onOk(app, e);
    return KeyEventResult.ignored;
  }

  /// LEFT/RIGHT.
  /// Hidden: prev/next track, once per press.
  /// Controls shown: short = move button focus (row) / seek ±5 s (scrubber)
  /// on key-up; long = prev/next track, focus stays put.
  KeyEventResult _onHorizontal(
    AppState app,
    LogicalKeyboardKey key,
    KeyEvent e,
  ) {
    final left = key == LogicalKeyboardKey.arrowLeft;
    if (!_shown) {
      if (e is KeyDownEvent) _skip(app, left);
      return KeyEventResult.handled;
    }
    if (e is KeyUpEvent) {
      _arrowTimer?.cancel();
      _arrowTimer = null;
      final held = _arrowHeld;
      final long = _arrowLong;
      _arrowHeld = false;
      _arrowLong = false;
      if (!held || long) return KeyEventResult.handled;
      if (_zone == _Zone.scrubber) {
        app.seekBy(left ? -5 : 5);
      } else {
        _moveFocus(app, left ? -1 : 1);
      }
      _pokeIdle();
      return KeyEventResult.handled;
    }
    if (e is KeyRepeatEvent) return KeyEventResult.handled;
    if (e is KeyDownEvent) {
      if (!_arrowHeld) {
        _arrowHeld = true;
        _arrowLong = false;
        _arrowTimer?.cancel();
        _arrowTimer = Timer(tvLongOk, () {
          _arrowTimer = null;
          if (!_arrowHeld || _arrowLong || !_shown) return;
          _arrowLong = true;
          _skip(app, left);
          _pokeIdle();
        });
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.handled;
  }

  void _moveFocus(AppState app, int delta) {
    final ids = _rowIds(app);
    final next = (_rowIndex + delta).clamp(0, ids.length - 1);
    if (next == _rowIndex) return;
    _cancelOkHold();
    setState(() => _rowIndex = next);
  }

  void _skip(AppState app, bool left) {
    hideTvExitHint();
    if (_sel != null) _setSel(null);
    _cancelOkHold();
    _clearArrow();
    if (left) {
      app.prev(restart: false);
    } else {
      app.next();
    }
  }

  /// UP/DOWN.
  /// Hidden: walk the lyric pick (repeats allowed).
  /// Controls shown: UP from the row focuses the progress line; DOWN from
  /// the line returns to the last focused button; the other edges are no-ops.
  KeyEventResult _onVertical(AppState app, LogicalKeyboardKey key, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.handled;
    if (_shown) {
      if (e is KeyDownEvent) {
        if (_zone == _Zone.row && key == LogicalKeyboardKey.arrowUp) {
          _setZone(_Zone.scrubber);
        } else if (_zone == _Zone.scrubber &&
            key == LogicalKeyboardKey.arrowDown) {
          _setZone(_Zone.row);
        }
        _pokeIdle();
      }
      return KeyEventResult.handled;
    }
    final lines = app.lyricLines;
    if (lines.isEmpty) return KeyEventResult.handled;
    final delta = key == LogicalKeyboardKey.arrowUp ? -1 : 1;
    final cur = _sel;
    final int next;
    if (cur == null) {
      final anchor = app.lyricAnchorIndex;
      next = anchor < 0 ? 0 : (anchor + delta).clamp(0, lines.length - 1);
    } else {
      next = (cur + delta).clamp(0, lines.length - 1);
    }
    _setSel(next);
    return KeyEventResult.handled;
  }

  /// OK.
  /// Hidden: short on a lyric pick seeks there; short otherwise toggles
  /// play/pause and reveals the controls; long toggles play/pause only.
  /// Shown: short activates the focused button (no-op on the scrubber); long
  /// (anywhere) is the like gesture (see [_onLikeFillStatus]).
  KeyEventResult _onOk(AppState app, KeyEvent e) {
    if (e is KeyDownEvent) {
      if (!_okHeld) {
        _okHeld = true;
        _okLong = false;
        _okTimer?.cancel();
        if (_shown) _likeFill.forward(from: 0);
        _okTimer = Timer(tvLongOk, () {
          _okTimer = null;
          if (!_okHeld || _okLong) return;
          _okLong = true;
          if (_shown) return; // like gesture: completes at [tvLikeHold]
          // Quick pause/play without pulling up the controls.
          if (_sel != null) _setSel(null);
          app.togglePlay();
        });
      }
      return KeyEventResult.handled;
    }
    if (e is KeyRepeatEvent) return KeyEventResult.handled;
    if (e is KeyUpEvent) {
      _okTimer?.cancel();
      _okTimer = null;
      final held = _okHeld;
      final long = _okLong;
      _okHeld = false;
      _okLong = false;
      if (!held) return KeyEventResult.handled;
      if (!_shown) {
        if (long) return KeyEventResult.handled;
        final sel = _sel;
        final lines = app.lyricLines;
        if (sel != null && sel >= 0 && sel < lines.length) {
          // OK on a picked lyric: jump there, lyrics resume following.
          app.seekTo(lines[sel].start / 1000);
          _setSel(null);
        } else {
          // At rest OK toggles playback and raises the controls.
          app.togglePlay();
          _setShown(true);
        }
        return KeyEventResult.handled;
      }
      _cancelLikeFill();
      if (!long && _zone == _Zone.row) _activateFocused(app);
      _pokeIdle();
      return KeyEventResult.handled;
    }
    return KeyEventResult.handled;
  }

  /// Activates the focused button of the row (short OK while shown).
  void _activateFocused(AppState app) {
    final id = _focusedControl;
    if (id == null || id == 'scrubber') return;
    switch (id) {
      case 'tv-np-mode':
        _cycleMode(app);
        showToast(_playMode(app, context.l10n).tip);
      case 'tv-np-prev':
        app.prev(restart: false);
      case 'tv-np-play':
        app.togglePlay();
      case 'tv-np-next':
        app.next();
      case 'tv-np-like':
        _toggleLike(app);
      case 'tv-np-trans':
        _toggleTranslation(app);
      case 'tv-np-queue':
        widget.onShowQueue?.call();
    }
  }

  /// Flips translation on/off for the current song and remembers the choice.
  void _toggleTranslation(AppState app) {
    final on = _translationOn(
      app,
      app.lyricLines,
      Localizations.maybeLocaleOf(context)?.languageCode ?? 'en',
    );
    app.setLyricTranslation(!on);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final t = app.track;
    final uiLang = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
    final wasOpen = _open;
    _open = app.npOpen;
    if (_open && !wasOpen) {
      _sel = null;
      _zone = _Zone.row;
      _rowIndex = _playButtonIndex;
    }
    if (!_open) _sel = null;
    if (_trackKey != t.key) {
      _trackKey = t.key;
      _sel = null;
      _singing = app.lyricIndex;
      _anchor = app.lyricAnchorIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) hideTvExitHint();
      });
    }
    if (!_open && tvExitHint.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_open) hideTvExitHint();
      });
    }
    final lines = app.lyricLines;
    if (!identical(lines, _lines)) {
      _lines = lines;
      _sel = null;
    }
    // Keep the row focus inside the current button list (译 / queue can come
    // and go with the lyrics and the host).
    final ids = _rowIds(app);
    if (_rowIndex >= ids.length) _rowIndex = ids.length - 1;
    if (!_open && (_shown || tvControlsVisible.value)) {
      // The host keeps the page mounted while it slides away; drop the
      // controls so the next open starts hidden again.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _setShown(false);
      });
    }
    final playing = app.playing;
    if (_shown && playing != _wasPlaying) {
      // Playback resumed → arm the idle hide; paused → keep the controls up.
      _wasPlaying = playing;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _pokeIdle();
      });
    }
    final shown = _shown && _open;
    return CoverTone(
      coverId: t.cover,
      // CoverTone itself switches instantly when motion is reduced.
      duration: const Duration(milliseconds: 900),
      curve: Curves.easeInOut,
      builder: (context, pal) => Focus(
        focusNode: _pageNode,
        autofocus: true,
        onKeyEvent: _onPageKey,
        child: LayoutBuilder(
          builder: (context, box) {
            final w = box.maxWidth;
            final h = box.maxHeight;
            return Stack(
              fit: StackFit.expand,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(gradient: _ambient(pal)),
                ),
                // A static vignette toward the bottom edge keeps the progress
                // line and the lyrics legible over bright covers.
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0, 0.52, 1],
                      colors: [
                        Color(0x00000000),
                        Color(0x00000000),
                        Color(0x55000000),
                      ],
                    ),
                  ),
                ),
                // Rest (k = 0) ↔ controls shown (k = 1): the cover and lyrics
                // shift up and shrink a little to free the bottom area. Instant
                // under reduceMotion, ~300 ms otherwise.
                TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 0, end: shown ? 1 : 0),
                  duration: motionMs(300),
                  curve: Curves.easeOutCubic,
                  builder: (context, k, _) =>
                      _body(context, app, t, w, h, uiLang, k),
                ),
                _progressLine(
                  app,
                  w,
                  shown: shown,
                  focused: shown && _zone == _Zone.scrubber,
                ),
                if (shown) _controlsRow(context, app, w, h),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    AppState app,
    Track t,
    double w,
    double h,
    String uiLang,
    double k,
  ) {
    final l = _layoutFor(w, h, k);
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          left: l.edgeX,
          top: l.lyricsTop,
          bottom: l.edgeY,
          width: l.cover,
          child: _leftColumn(t, l, app.playing),
        ),
        Positioned(
          left: l.edgeX + l.cover + l.gap,
          right: l.edgeX,
          top: app.hasLyrics ? l.lyricsTop : l.edgeY,
          bottom: l.edgeY,
          child: _rightColumn(context, app, t, l, uiLang),
        ),
      ],
    );
  }

  /// Small gray line under the artist asking for a second Back to exit.
  /// Only laid out while [tvExitHint] is on (see [showTvExitHint]).
  Widget _exitHint(double artistSize) {
    return ValueListenableBuilder<bool>(
      valueListenable: tvExitHint,
      builder: (context, show, _) {
        if (!show) return const SizedBox.shrink();
        final lang = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
        return Padding(
          padding: const EdgeInsets.only(top: 6),
          child: _tx(
            _exitHintText(lang),
            (artistSize * 0.85).clamp(12.0, 16.0).toDouble(),
            w: w500,
            c: wa(0.45),
            lines: 1,
            h: 1.25,
            key: const ValueKey('tv-np-exit-hint'),
          ),
        );
      },
    );
  }

  /// Artwork with the now-playing indicator, title and artist beneath it.
  /// The artwork shrinks to 0.92 while paused (top-left anchored, so its top
  /// stays on the lyric baseline), animated ~300 ms unless reduceMotion.
  Widget _leftColumn(Track t, _NpLayout l, bool playing) {
    final cover = l.cover;
    final titleSize = (cover * 0.074).clamp(22.0, 34.0).toDouble();
    final artistSize = (cover * 0.048).clamp(15.0, 22.0).toDouble();
    return Column(
      mainAxisAlignment: MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: cover,
          height: cover,
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 1.0, end: playing ? 1.0 : 0.92),
            duration: motionMs(300),
            curve: Curves.easeOutCubic,
            builder: (context, s, child) => Transform.scale(
              scale: s,
              alignment: Alignment.topLeft,
              child: child,
            ),
            child: Container(
              // Square artwork with a soft drop shadow over the ambient
              // gradient. Applied directly on TV (not through motionShadows).
              decoration: BoxDecoration(
                boxShadow: [
                  BoxShadow(
                    color: ba(0.35),
                    blurRadius: 28,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: Cover(t.cover, w: cover, h: cover, r: 0),
            ),
          ),
        ),
        SizedBox(height: cover * 0.06),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.only(top: titleSize * 0.38),
              child: _NowPlayingBadge(playing: playing),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _tx(
                    t.title,
                    titleSize,
                    w: w800,
                    f: F.wide,
                    c: white,
                    lines: 2,
                    h: 1.14,
                  ),
                  if (t.artist.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    _tx(t.artist, artistSize, w: w600, c: wa(0.72), lines: 1),
                  ],
                  _exitHint(artistSize),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Lyrics column: the sung line large and bright in the middle, the lines
  /// before and after it smaller and dimmer. Shows a quiet mark when the song
  /// has no lyrics (instrumental / MV).
  Widget _rightColumn(
    BuildContext context,
    AppState app,
    Track t,
    _NpLayout l,
    String uiLang,
  ) {
    if (app.hasLyrics) return _lyrics(app, l, uiLang);
    if (app.lyricsLoading) return const Center(child: Spinner(size: 32));
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Ico('music', size: 56, color: wa(0.22)),
          if (t.album.isNotEmpty) ...[
            const SizedBox(height: 18),
            _tx(
              t.album,
              22,
              w: w600,
              c: wa(0.4),
              lines: 1,
              align: TextAlign.center,
            ),
          ],
        ],
      ),
    );
  }

  Widget _lyrics(AppState app, _NpLayout l, String uiLang) {
    final lines = app.lyricLines;
    // Translation on → original lines with the translation beneath; off →
    // the original lines only.
    final mode = _translationOn(app, lines, uiLang)
        ? LyricMode.both
        : LyricMode.original;
    final singing = app.lyricIndex;
    final anchor = app.lyricAnchorIndex;
    final picked = _sel;
    final center = picked ?? (anchor < 0 ? 0 : anchor);
    final big = l.big;
    final small = l.small;
    final sub = l.sub;
    final slot = l.slot;
    const markerKey = ValueKey('tv-np-lyric-sel');

    Widget marker(double height) => Container(
      key: markerKey,
      width: 5,
      height: height,
      margin: const EdgeInsets.only(right: 14),
      decoration: squircle(2.5, color: accent),
    );

    return ClipRect(
      child: OverflowBox(
        // Top aligned: the page positions the right column at the shared
        // cover/lyrics top baseline (_body), so the five rows hang from it.
        alignment: Alignment.topCenter,
        minHeight: 0,
        maxHeight: double.infinity,
        child: LayoutBuilder(
          builder: (context, box) {
            final maxW = box.maxWidth;
            Widget row(int i, int offset, {required bool current}) {
              if (i < 0 || i >= lines.length) return SizedBox(height: slot);
              final line = lines[i];
              final main = _mainText(line, mode);
              final tr = _subText(line, mode);
              final isPicked = i == picked;
              if (current) {
                final content = Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CjkText(
                      main,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: _ts(big, w: w900, f: F.wide, c: white, h: 1.16),
                    ),
                    if (tr != null) ...[
                      SizedBox(height: big * 0.18),
                      CjkText(
                        tr,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: _ts(sub, w: w600, c: wa(0.82), h: 1.3),
                      ),
                    ],
                  ],
                );
                return Padding(
                  padding: EdgeInsets.symmetric(vertical: slot * 0.08),
                  child: SizedBox(
                    width: maxW,
                    child: isPicked
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: EdgeInsets.only(top: big * 0.06),
                                child: marker(big * 1.1),
                              ),
                              Expanded(child: content),
                            ],
                          )
                        : content,
                  ),
                );
              }
              // Past lines sit above and stay a little brighter than the ones
              // still to come. A lyric picked with UP/DOWN is lit up and
              // marked, distinct from the big sung line.
              final double opacity = isPicked
                  ? 0.96
                  : switch (offset) {
                      0 => 0.55, // interlude: the line just sung has faded out
                      -1 => 0.5,
                      -2 => 0.34,
                      1 => 0.42,
                      _ => 0.28,
                    };
              final size = isPicked ? small * 1.1 : small;
              final content = Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CjkText(
                    main,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: _ts(
                      size,
                      w: isPicked ? w800 : w700,
                      f: F.wide,
                      c: wa(opacity),
                      h: 1.14,
                    ),
                  ),
                  if (tr != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: CjkText(
                        tr,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _ts(
                          sub * 0.86,
                          w: w600,
                          c: wa(isPicked ? 0.82 : opacity * 0.86),
                          h: 1.2,
                        ),
                      ),
                    ),
                ],
              );
              return SizedBox(
                height: slot,
                child: ClipRect(
                  child: OverflowBox(
                    alignment: Alignment.centerLeft,
                    minWidth: 0,
                    maxWidth: maxW,
                    minHeight: 0,
                    maxHeight: double.infinity,
                    child: isPicked
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              marker(small * 1.14),
                              Expanded(child: content),
                            ],
                          )
                        : content,
                  ),
                ),
              );
            }

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = center - 2; i <= center + 2; i++)
                  row(i, i - center, current: i == singing && i >= 0),
              ],
            );
          },
        ),
      ),
    );
  }

  void _seekAt(AppState app, double dx, double width) {
    if (width <= 0) return;
    _pokeIdle();
    app.seek((dx / width).clamp(0.0, 1.0));
  }

  /// The one persistent progress line at the bottom edge (no separate overlay
  /// scrubber). At rest it is a thin 3 px line. With the controls shown it
  /// gains elapsed / remaining labels above its ends, accepts pointer
  /// seek/drag, and while focused (ControlsScrubber) grows taller, turns
  /// white with a thumb at the playhead.
  Widget _progressLine(
    AppState app,
    double w, {
    required bool shown,
    required bool focused,
  }) {
    final edgeX = (w * 0.072).clamp(64.0, 140.0).toDouble();
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: RepaintBoundary(
        key: const ValueKey('tv-np-progress'),
        child: ValueListenableBuilder<double>(
          valueListenable: app.pos,
          builder: (context, _, _) {
            final total = app.playbackDuration;
            final elapsed = app.position.clamp(0.0, total);
            final remaining = math.max(0.0, total - elapsed);
            final f = app.progress.clamp(0.0, 1.0).toDouble();
            final lineH = focused ? 6.0 : 3.0;
            final line = SizedBox(
              height: shown ? 18 : lineH,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: lineH,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(color: wa(focused ? 0.30 : 0.15)),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: f,
                            heightFactor: 1,
                            child: ColoredBox(
                              color: focused ? white : const Color(0xE6FFFFFF),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (focused)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: lineH,
                      child: Align(
                        alignment: Alignment(f * 2 - 1, 0),
                        child: Container(
                          key: const ValueKey('tv-np-scrub-thumb'),
                          width: 14,
                          height: 14,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
            if (!shown) return line;
            final timeStyle = focused ? white : wa(0.62);
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(edgeX, 0, edgeX, 6),
                  child: Row(
                    children: [
                      _tx(
                        _fmtTime(elapsed),
                        15,
                        w: w700,
                        c: timeStyle,
                        tnum: true,
                        key: const ValueKey('tv-np-elapsed'),
                      ),
                      const Spacer(),
                      _tx(
                        '-${_fmtTime(remaining)}',
                        15,
                        w: w700,
                        c: timeStyle,
                        tnum: true,
                        align: TextAlign.right,
                        key: const ValueKey('tv-np-remaining'),
                      ),
                    ],
                  ),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => _seekAt(app, d.localPosition.dx, w),
                  onHorizontalDragUpdate: (d) =>
                      _seekAt(app, d.localPosition.dx, w),
                  child: line,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Plain round button row in the bottom free area — no tray, no mask, no
  /// overlay progress bar. Focused = filled white disc with a dark glyph;
  /// unfocused = translucent bare disc.
  Widget _controlsRow(BuildContext context, AppState app, double w, double h) {
    final l = context.l10n;
    final size = (h * 0.082).clamp(48.0, 62.0).toDouble();
    final playSize = size * 1.26;
    final bottom = (h * 0.07).clamp(30.0, 56.0).toDouble();
    final gap = SizedBox(width: size * 0.30);
    final mode = _playMode(app, l);
    final ids = _rowIds(app);
    final focusedId = _zone == _Zone.row ? ids[_rowIndex] : null;
    final lines = app.lyricLines;
    final hasTrans = lines.any((e) => e.trans.isNotEmpty);
    final transOn =
        hasTrans &&
        _translationOn(
          app,
          lines,
          Localizations.maybeLocaleOf(context)?.languageCode ?? 'en',
        );

    void tap(VoidCallback fn) {
      fn();
      _pokeIdle();
    }

    final likeButton = AnimatedBuilder(
      animation: Listenable.merge([_likeFill, _burst]),
      builder: (context, _) {
        final burst = _burst.value;
        return _TvLikeButton(
          liked: app.isLiked,
          active: focusedId == 'tv-np-like',
          fill: app.isLiked ? 1.0 - _likeFill.value : _likeFill.value,
          burst: burst >= 1.0 ? 0.0 : burst,
          size: size,
          iconSize: 22,
          onTap: () => tap(() => _toggleLike(app)),
        );
      },
    );

    Widget buttonFor(String id) => switch (id) {
      'tv-np-mode' => _TvControlButton(
        id: id,
        icon: mode.icon,
        onTap: () => tap(() {
          _cycleMode(app);
          showToast(_playMode(app, l).tip);
        }),
        size: size,
        iconSize: 22,
        color: app.shuffle ? accent : null,
        active: focusedId == id,
      ),
      'tv-np-prev' => _TvControlButton(
        id: id,
        icon: 'previous',
        onTap: () => tap(() => app.prev(restart: false)),
        size: size,
        iconSize: 24,
        active: focusedId == id,
      ),
      'tv-np-play' => _TvControlButton(
        id: id,
        icon: app.playing ? 'pause' : 'play',
        onTap: () => tap(app.togglePlay),
        size: playSize,
        iconSize: 32,
        active: focusedId == id,
      ),
      'tv-np-next' => _TvControlButton(
        id: id,
        icon: 'next',
        onTap: () => tap(app.next),
        size: size,
        iconSize: 24,
        active: focusedId == id,
      ),
      'tv-np-like' => likeButton,
      'tv-np-trans' => _TvControlButton(
        id: id,
        icon: '',
        label: '译',
        onTap: () => tap(() => _toggleTranslation(app)),
        size: size,
        iconSize: 20,
        color: transOn ? white : wa(0.5),
        active: focusedId == id,
      ),
      'tv-np-queue' => _TvControlButton(
        id: id,
        icon: 'queue',
        onTap: () => tap(() => widget.onShowQueue?.call()),
        size: size,
        iconSize: 22,
        active: focusedId == id,
      ),
      _ => const SizedBox.shrink(),
    };

    return Positioned(
      left: 0,
      right: 0,
      bottom: bottom,
      child: Center(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.0, end: 1.0),
          duration: motionMs(180),
          curve: Curves.easeOut,
          builder: (context, t, child) => Opacity(opacity: t, child: child),
          child: Row(
            key: const ValueKey('tv-np-controls'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              for (var i = 0; i < ids.length; i++) ...[
                if (i > 0) gap,
                buttonFor(ids[i]),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Layout of the cover + lyrics composition for a given controls blend
/// [k] ∈ [0, 1]: 0 = at rest, 1 = controls shown (content lifted and 0.93×).
class _NpLayout {
  const _NpLayout({
    required this.edgeX,
    required this.edgeY,
    required this.lyricsTop,
    required this.cover,
    required this.gap,
    required this.big,
    required this.small,
    required this.sub,
    required this.slot,
  });

  final double edgeX;
  final double edgeY;
  final double lyricsTop;
  final double cover;
  final double gap;
  final double big;
  final double small;
  final double sub;
  final double slot;
}

/// Height the controls need at the bottom (button row + breathing room), on
/// top of the progress line and its time labels that hug the bottom edge.
double _controlsReserve(double h) {
  final size = (h * 0.082).clamp(48.0, 62.0).toDouble();
  final playSize = size * 1.26;
  final bottom = (h * 0.07).clamp(30.0, 56.0).toDouble();
  return bottom + playSize + (h * 0.03).clamp(14.0, 28.0);
}

_NpLayout _layoutFor(double w, double h, double k) {
  final edgeX = (w * 0.072).clamp(64.0, 140.0).toDouble();
  final edgeY = (h * 0.075).clamp(40.0, 72.0).toDouble();
  final base = _lyricMetrics(h);
  final baseTop = math.max(edgeY, (h - base.slot * 5) / 2);
  final baseCover = math
      .min(h * 0.52, math.min(w * 0.30, h - baseTop - edgeY - 150))
      .clamp(180.0, 420.0)
      .toDouble();
  final gap = (w * 0.045).clamp(36.0, 96.0).toDouble();
  final scale = 1.0 - 0.07 * k;
  final big = base.big * scale;
  final small = base.small * scale;
  final sub = base.sub * scale;
  final slot = base.slot * scale;
  final reserve = _controlsReserve(h) * k;
  final lyricsTop = math.max(edgeY, (h - reserve - slot * 5) / 2);
  return _NpLayout(
    edgeX: edgeX,
    edgeY: edgeY,
    lyricsTop: lyricsTop,
    cover: baseCover * scale,
    gap: gap,
    big: big,
    small: small,
    sub: sub,
    slot: slot,
  );
}

// ───────────── Pieces ─────────────

/// Two-hue ambient gradient on a dark base, derived from the cover palette:
/// the cover's hue glows from the top-left and a rotated companion from the
/// bottom-right, over a dark middle. Colourless covers stay neutral.
Gradient _ambient(CoverPalette pal) {
  final dom = HSLColor.fromColor(pal.dominant);
  final deep = HSLColor.fromColor(pal.deep);
  final chromatic = dom.saturation > 0.12;
  final hue = chromatic ? dom.hue : deep.hue;
  final sat = chromatic ? dom.saturation.clamp(0.32, 0.82).toDouble() : 0.0;
  Color tone(double shift, double satScale, double light) => HSLColor.fromAHSL(
    1,
    (hue + shift) % 360,
    (sat * satScale).clamp(0.0, 1.0),
    light.clamp(0.0, 1.0),
  ).toColor();
  return LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      tone(-14, 0.9, chromatic ? 0.36 : 0.22),
      tone(0, 1.0, chromatic ? 0.25 : 0.15),
      tone(20, 0.9, chromatic ? 0.15 : 0.10),
      tone(46, 0.85, chromatic ? 0.22 : 0.14),
    ],
    stops: const [0.0, 0.34, 0.66, 1.0],
  );
}

/// Type and row metrics of the lyric window, shared by the page layout (to
/// align the cover top with the window top) and the lyric column.
({double big, double small, double sub, double slot}) _lyricMetrics(double h) {
  final big = (h * 0.064).clamp(34.0, 56.0).toDouble();
  return (
    big: big,
    small: big * 0.62,
    sub: big * 0.48,
    slot: (h * 0.118).clamp(56.0, 96.0).toDouble(),
  );
}

/// The exit hint text in the UI language (inline so the l10n tables stay
/// untouched; Chinese, Japanese, English).
String _exitHintText(String lang) => switch (lang) {
  'zh' => '再按下返回退出',
  'ja' => 'もう一度戻るで終了',
  _ => 'Press back again to exit',
};

/// Subtle shadow under every piece of text on the page, so the lyrics and
/// labels stay crisp over the coloured ambient gradient.
const List<Shadow> _softTextShadow = [
  Shadow(color: Color(0x59000000), blurRadius: 8, offset: Offset(0, 2)),
];

/// [ts] with the page's soft text shadow.
TextStyle _ts(
  double size, {
  FontWeight w = w600,
  Color? c,
  F f = F.body,
  double? h,
  bool tnum = false,
  double? ls,
}) => ts(
  size,
  w: w,
  c: c,
  f: f,
  h: h,
  tnum: tnum,
  ls: ls,
).copyWith(shadows: _softTextShadow);

/// [tx] with the page's soft text shadow.
Widget _tx(
  String s,
  double size, {
  FontWeight w = w600,
  Color? c,
  F f = F.body,
  bool tnum = false,
  int? lines = 1,
  double? h,
  TextAlign? align,
  Key? key,
}) => CjkText(
  s,
  key: key,
  maxLines: lines,
  overflow: lines == null ? null : TextOverflow.ellipsis,
  softWrap: lines != 1,
  textAlign: align,
  style: _ts(size, w: w, c: c, f: f, tnum: tnum, h: h),
);

/// Whether translations are shown for the current lyrics: the explicit
/// choice stored by the Translate button wins; otherwise the default.
bool _translationOn(AppState app, List<LyricLine> lines, String uiLang) =>
    app.lyricTranslation ?? _defaultTranslationOn(lines, uiLang);

/// Default: off for English lyrics, on for other languages; when the lyrics
/// have no letters to judge by, the UI language decides (English → off).
bool _defaultTranslationOn(List<LyricLine> lines, String uiLang) {
  final english = _lyricsLookEnglish(lines);
  if (english != null) return !english;
  return uiLang != 'en';
}

/// True when the original lyric text reads as English (predominantly Latin
/// letters); false for CJK, Hangul, Kana, Cyrillic and other scripts; null
/// when there are no letters at all.
bool? _lyricsLookEnglish(List<LyricLine> lines) {
  var latin = 0, other = 0;
  for (final l in lines) {
    for (final r in l.text.runes) {
      if ((r >= 0x41 && r <= 0x5A) ||
          (r >= 0x61 && r <= 0x7A) ||
          (r >= 0xC0 && r <= 0x24F)) {
        latin++;
      } else if (r > 0x7F && _isOtherScriptLetter(r)) {
        other++;
      }
    }
  }
  if (latin + other == 0) return null;
  if (other == 0) return true;
  if (latin == 0) return false;
  // Mixed text (e.g. a Chinese song with an English hook): a third or more
  // non-Latin letters reads as the song's language.
  return latin >= other * 3;
}

bool _isOtherScriptLetter(int r) =>
    (r >= 0x0370 && r <= 0x052F) || // Greek, Cyrillic
    (r >= 0x0590 && r <= 0x06FF) || // Hebrew, Arabic
    (r >= 0x0900 && r <= 0x0E7F) || // Indic scripts, Thai
    (r >= 0x3040 && r <= 0x30FF) || // Hiragana, Katakana
    (r >= 0x31F0 && r <= 0x31FF) || // Katakana phonetic extensions
    (r >= 0x3400 && r <= 0x4DBF) || // CJK Extension A
    (r >= 0x4E00 && r <= 0x9FFF) || // CJK Unified Ideographs
    (r >= 0xAC00 && r <= 0xD7AF) || // Hangul syllables
    (r >= 0x1100 && r <= 0x11FF) || // Hangul Jamo
    (r >= 0x3130 && r <= 0x318F) || // Hangul compatibility Jamo
    (r >= 0xFF66 && r <= 0xFF9F); // Halfwidth Katakana

String _mainText(LyricLine l, LyricMode mode) =>
    mode == LyricMode.trans && l.trans.isNotEmpty ? l.trans : l.text;

String? _subText(LyricLine l, LyricMode mode) =>
    mode == LyricMode.both && l.trans.isNotEmpty ? l.trans : null;

({String icon, String tip}) _playMode(AppState app, AppLocalizations l) =>
    app.shuffle
    ? (icon: 'shuffle', tip: l.miniShuffleOn)
    : switch (app.repeatMode) {
        LoopMode.off => (icon: 'repeat', tip: l.miniRepeatOff),
        LoopMode.all => (icon: 'repeat', tip: l.miniRepeatOn),
        LoopMode.one => (icon: 'repeat-one', tip: l.miniRepeatOne),
      };

/// No loop → repeat all → repeat one → shuffle, then back to no loop.
void _cycleMode(AppState app) {
  if (app.shuffle) {
    app
      ..toggleShuffle()
      ..setLoopMode(LoopMode.off);
    return;
  }
  switch (app.repeatMode) {
    case LoopMode.off:
      app.setLoopMode(LoopMode.all);
    case LoopMode.all:
      app.setLoopMode(LoopMode.one);
    case LoopMode.one:
      app
        ..setLoopMode(LoopMode.off)
        ..toggleShuffle();
  }
}

/// A small static three-bar mark next to the title: bright while playing,
/// collapsed to dots when paused. No ticker.
class _NowPlayingBadge extends StatelessWidget {
  const _NowPlayingBadge({required this.playing});
  final bool playing;

  @override
  Widget build(BuildContext context) {
    const bars = [7.0, 13.0, 9.0];
    return SizedBox(
      width: 16,
      height: 14,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final b in bars)
            Container(
              width: 3,
              height: playing ? b : 3,
              decoration: squircle(1.5, color: playing ? white : wa(0.45)),
            ),
        ],
      ),
    );
  }
}

String _fmtTime(double s) {
  final t = s.isFinite && s > 0 ? s.round() : 0;
  final m = t ~/ 60;
  final sec = (t % 60).toString().padLeft(2, '0');
  return '$m:$sec';
}

/// Plain round button on the Now Playing page (no tray behind the row).
/// Focused ([active]) = filled white disc with a dark glyph; unfocused =
/// translucent bare disc. Pointer hover lifts the translucency a little and
/// press scales it down.
class _TvControlButton extends StatefulWidget {
  const _TvControlButton({
    required this.id,
    required this.icon,
    required this.onTap,
    required this.size,
    required this.iconSize,
    this.label,
    this.color,
    this.active = false,
  });

  final String id, icon;
  final VoidCallback onTap;
  final double size, iconSize;

  /// Glyph shown instead of [icon] (e.g. the Translate button's 译).
  final String? label;

  /// Unfocused glyph colour (defaults to white).
  final Color? color;

  /// Whether this button currently holds the row focus.
  final bool active;

  @override
  State<_TvControlButton> createState() => _TvControlButtonState();
}

class _TvControlButtonState extends State<_TvControlButton> {
  bool _hover = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.active;
    final iconColor = active ? darkInk : (widget.color ?? white);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        key: ValueKey(widget.id),
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed ? 0.94 : 1.0,
          duration: motionMs(160),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: motionMs(140),
            curve: Curves.easeOut,
            width: widget.size,
            height: widget.size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: active ? white : wa(_hover ? 0.22 : 0.12),
            ),
            child: widget.label != null
                ? CjkText(
                    widget.label!,
                    style: _ts(widget.iconSize, w: w800, c: iconColor, h: 1.0),
                  )
                : Ico(widget.icon, size: widget.iconSize, color: iconColor),
          ),
        ),
      ),
    );
  }
}

/// The Like button. Focused = filled white disc with a dark heart; unfocused
/// = translucent bare disc (red heart once liked). [fill] (0–1) fills the
/// heart from the bottom up in red together with a clockwise ring around it
/// while OK is held anywhere with the controls shown (on a liked track it
/// drains); [burst] (0–1) plays the short heart pop and particle burst after
/// a like lands.
class _TvLikeButton extends StatefulWidget {
  const _TvLikeButton({
    required this.liked,
    required this.active,
    required this.fill,
    required this.burst,
    required this.size,
    required this.iconSize,
    required this.onTap,
  });

  final bool liked;
  final bool active;
  final double fill;
  final double burst;
  final double size;
  final double iconSize;
  final VoidCallback onTap;

  @override
  State<_TvLikeButton> createState() => _TvLikeButtonState();
}

class _TvLikeButtonState extends State<_TvLikeButton> {
  bool _hover = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final fill = widget.fill.clamp(0.0, 1.0).toDouble();
    final burst = widget.burst.clamp(0.0, 1.0).toDouble();
    final active = widget.active;
    final liked = widget.liked;
    final iconColor = active
        ? (liked ? heart : darkInk)
        : (liked ? heart : white);
    final pop = burst > 0 && burst < 1
        ? 1.0 + 0.4 * math.sin(math.pi * burst)
        : 1.0;
    final ring = active || fill > 0;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        key: const ValueKey('tv-np-like'),
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              AnimatedScale(
                scale: _pressed ? 0.94 : 1.0,
                duration: motionMs(160),
                curve: Curves.easeOutCubic,
                child: AnimatedContainer(
                  duration: motionMs(140),
                  curve: Curves.easeOut,
                  width: widget.size,
                  height: widget.size,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: active ? white : wa(_hover ? 0.22 : 0.12),
                  ),
                  child: Transform.scale(
                    scale: pop,
                    child: SizedBox(
                      width: widget.iconSize,
                      height: widget.iconSize,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Ico(
                            'heart',
                            size: widget.iconSize,
                            color: fill >= 0.999 ? heart : iconColor,
                          ),
                          if (fill > 0)
                            ClipRect(
                              clipper: _BottomClip(fill),
                              child: Ico(
                                'heart-filled',
                                size: widget.iconSize,
                                color: heart,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (ring)
                Positioned(
                  left: -8,
                  top: -8,
                  width: widget.size + 16,
                  height: widget.size + 16,
                  child: IgnorePointer(
                    child: CustomPaint(
                      key: const ValueKey('tv-np-like-ring'),
                      painter: _LikeRingPainter(fill: fill, active: active),
                    ),
                  ),
                ),
              if (burst > 0 && burst < 1)
                Positioned(
                  left: -widget.size * 0.6,
                  top: -widget.size * 0.6,
                  width: widget.size * 2.2,
                  height: widget.size * 2.2,
                  child: IgnorePointer(
                    child: CustomPaint(
                      key: const ValueKey('tv-np-like-burst'),
                      painter: _LikeBurstPainter(t: burst, button: widget.size),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomClip extends CustomClipper<Rect> {
  const _BottomClip(this.fraction);
  final double fraction;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(
    0,
    size.height * (1 - fraction.clamp(0.0, 1.0)),
    size.width,
    size.height,
  );

  @override
  bool shouldReclip(_BottomClip old) => old.fraction != fraction;
}

/// Ring around the Like button: a faint track while the Like zone is
/// focused, and a clockwise red arc filling with the hold progress.
class _LikeRingPainter extends CustomPainter {
  const _LikeRingPainter({required this.fill, required this.active});

  final double fill;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 2;
    if (active || fill > 0) {
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = wa(active ? 0.28 : 0.14),
      );
    }
    if (fill > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r),
        -math.pi / 2,
        2 * math.pi * fill.clamp(0.0, 1.0),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.5
          ..strokeCap = StrokeCap.round
          ..color = heart,
      );
    }
  }

  @override
  bool shouldRepaint(_LikeRingPainter old) =>
      old.fill != fill || old.active != active;
}

/// Short heart burst when a like lands: an expanding ring and eight petals
/// flying outward while fading. [t] runs 0 → 1.
class _LikeBurstPainter extends CustomPainter {
  const _LikeBurstPainter({required this.t, required this.button});

  final double t;
  final double button;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final k = Curves.easeOutCubic.transform(t.clamp(0.0, 1.0));
    final fade = (1.0 - t).clamp(0.0, 1.0);
    final unit = button;
    // Expanding ring.
    final ringR = unit * (0.52 + 0.55 * k);
    canvas.drawCircle(
      c,
      ringR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0 * fade + 0.5
        ..color = heart.withValues(alpha: 0.75 * fade),
    );
    // Petals radiating outward.
    for (var i = 0; i < 8; i++) {
      final a = -math.pi / 2 + i * math.pi / 4;
      final d = unit * (0.45 + 0.62 * k);
      final p = c + Offset(math.cos(a), math.sin(a)) * d;
      final pr = unit * 0.055 * (1.0 - 0.5 * k);
      canvas.drawCircle(
        p,
        pr,
        Paint()..color = (i.isEven ? heart : white).withValues(alpha: fade),
      );
    }
  }

  @override
  bool shouldRepaint(_LikeBurstPainter old) =>
      old.t != t || old.button != button;
}
