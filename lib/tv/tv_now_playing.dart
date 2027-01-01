// Apple TV–style Now Playing for the 10-foot layout.
//
// Full-screen ambient background derived from the cover: for colour covers a
// bright vertical colour wash (top → mid → deeper bottom, slight hue drift)
// with a lighter radial glow behind the top-left artwork; neutral dark for
// black & white covers. No diagonal gradients, so no seams.
// rounded-rectangle artwork with the track info on the left, large lyrics on
// the right, a thin persistent progress line at the bottom edge, and Apple
// Music–style rounded-square controls that fade into a permanent slot under
// the track info when the remote asks for them. The left column scales
// between three close levels, centred on the artwork: 1.0 at rest, 0.95
// while controls are shown and playing, 0.91 while controls are shown and
// paused. Under reduceMotion (TV default) the page is static: no blur of the
// background, no tickers, transitions instant; only the cover-colour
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
// Buttons left → right, spanning the artwork column: mode (repeat off /
// repeat all / repeat one / shuffle) · prev · play/pause · next · 译? ·
// queue (always on TV). There is no like button: the heart lives under the
// artwork next to the title. Focus starts on play/pause; it never wraps, and
// is remembered by button id so 译 coming and going never jumps the focus.
// - LEFT / RIGHT short: move focus between buttons (never skips a track);
//   long (≥ [tvLongOk]): prev(restart:false) / next(), focus stays put;
// - UP: focus the persistent bottom progress line → ControlsScrubber;
//   DOWN: no-op;
// - short OK (< [tvLongOk]): activate the focused button;
// - holding OK ≥ [tvLongOk] does nothing on release. Only a hold that lasts
//   the full [tvLikeGate] (1 s) starts the like fill — the heart under the
//   artwork is the indicator: its outline traces from dim red to bright red
//   along the heart's edge from the bottom tip up over [tvLikeHold] (2 s,
//   3 s total); completing while still held toggles like (solid heart + burst
//   when liking; draining the trace then back to the outline when unliking).
//   Releasing during the fill cancels without any action; the release after a
//   completed fill or a long hold never activates the focused button.
//   Timer-driven (never tied to AnimationController status, which runs at 5 %
//   speed when the TV reports animations disabled).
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
// interaction; never while a key is held down or a modal (queue sheet etc.)
// is above the page — the timer restarts when the modal closes. Paused never
// auto-hides.
//
// Exit hint: the app can raise a small gray "press back again to exit" line
// under the artist via [showTvExitHint] (used when Back from the home page
// opens Now Playing). It is cleared as soon as the user does anything else:
// showing the controls, picking a lyric, skipping, changing track, hiding the
// controls or leaving the page.
//
// Visuals: the artwork is a rounded rectangle with a small radius
// (cover × 0.04, 10–16 px) and a soft drop shadow, and every piece of text
// carries a subtle drop shadow for legibility over the ambient background.
// The artwork is drawn centred in a fixed slot anchored at the lyric
// baseline, so its centre never moves; it scales between 1.0 (rest), 0.95
// (controls shown + playing) and 0.91 (controls shown + paused) over ~300 ms
// easeOutCubic, and the title row scales and shifts with it (calibrated on
// 0.95). The like heart is flush with the column's right edge, centred on
// the title line, 1.15× the title size. The lyrics never move or scale: rows
// hang from the lyric baseline with golden-ratio sizing
// (big : small : sub ≈ 1 : 1/1.5 : 1/2.25), generous line height and letter
// spacing, and a slight gaussian blur on the non-current rows (Apple Music
// feel). The button row fades into a permanent slot under the title/artist
// and spans the scaled column; the buttons are rounded squares (radius
// 0.22 × size, tighter than the cover's, focused = solid white with a dark
// glyph and a slight scale-up, unfocused = translucent white) with no tray or
// mask behind them. The one persistent progress line at the bottom edge gains
// elapsed / remaining labels flush with the screen edges (16 px) when the
// controls are shown and becomes focusable (thumb + white line) while the
// scrubber holds the focus.
//
// Translation: shown under the original lyric lines (smaller, dimmer) when
// on. Default: off for English lyrics, on for other languages, falling back
// to the UI language when the lyrics have no letters. The Translate button
// stores an explicit on/off choice in the app prefs (AppState.lyricTranslation).

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../cover_color.dart';
import '../data.dart';
import '../l10n/l10n.dart';
import '../motion.dart';
import '../state.dart';
import '../theme.dart';
import '../ui.dart';
import '../ui/modal_depth.dart' show appModalDepth;

// ───────────── Controls overlay hooks ─────────────

/// How long the controls stay up without a remote key or a click while
/// playing. While paused the controls never hide themselves.
const Duration tvControlsAutoHide = Duration(seconds: 5);

/// Hold time of a D-pad key that counts as a long press: long OK (play/pause
/// at rest; with the controls shown it is the start of the like gesture) and
/// long LEFT/RIGHT (previous / next track). Matches the app-wide long-press
/// duration in tv_input.dart.
const Duration tvLongOk = Duration(milliseconds: 550);

/// How long OK must stay held with the controls shown before the like
/// gesture starts filling. A shorter release is either a normal short OK
/// (< [tvLongOk]) or does nothing.
const Duration tvLikeGate = Duration(seconds: 1);

/// Duration of the like fill once the gate has passed: the heart's outline
/// traces from dim to bright red over this duration and toggles like /
/// unlike when it completes while still held (gate + fill = 3 s total).
const Duration tvLikeHold = Duration(seconds: 2);

/// How long a lyric pick (UP/DOWN while the controls are hidden) stays
/// armed without another UP/DOWN or OK before it clears itself and the lyrics
/// return to following playback.
const Duration tvLyricPickTimeout = Duration(seconds: 3);

/// Blur sigma of the non-current lyric rows, as a fraction of their font size
/// (picked line: half of it; the sung line stays crisp).
const double tvLyricBlurFactor = 0.03;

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

/// Whether the like gesture is filling right now (long OK held past the gate
/// with the controls shown). There is no like button in the row: the heart
/// sits under the artwork and is liked by tapping it or by the long-OK hold.
bool get tvLikeFocused => _active?._likeFilling ?? false;

/// Whether the Translate button is the focused button of the row.
bool get tvTransFocused => _active?._focusedControl == 'tv-np-trans';

/// The focused control while the controls are shown: a button id such as
/// `tv-np-play` / `tv-np-like`, `scrubber` for the progress line, or null
/// when the controls are hidden.
String? get tvFocusedControl => _active?._focusedControl;

/// Progress of the like fill (0 → 1), 0 while the gate has not passed.
double get tvLikeProgress => _active?._likeFill.value ?? 0;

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

  /// Focused button inside the row, kept by button id so a button appearing
  /// or disappearing (译 with the lyrics, queue with the host) never moves
  /// the focus to another control. [_focusFallback] is its last index, used
  /// only when the id is gone.
  String _focusId = 'tv-np-play';
  int _focusFallback = _playButtonIndex;

  /// Lyric line picked with UP/DOWN while the controls are hidden; OK seeks
  /// to it. Null while the lyrics follow playback. A pick that is not
  /// confirmed or moved within [tvLyricPickTimeout] clears itself.
  int? _sel;
  Timer? _pickTimer;

  String? _trackKey;

  // OK press. At rest the long press toggles play/pause. While the controls
  // are shown, a release before [tvLongOk] activates the focused button;
  // holding for the full [tvLikeGate] starts the like fill, which completes
  // after [tvLikeHold] more. All timer-driven: AnimationController status is
  // not reliable when the TV reports animations disabled.
  Timer? _okTimer; // tvLongOk threshold
  Timer? _gateTimer; // tvLikeGate (controls shown)
  Timer? _fillTimer; // tvLikeHold after the gate
  bool _okHeld = false;
  bool _okLong = false;
  bool _likeGatePassed = false;
  bool _likeDone = false;
  String? _okTrackKey;

  Timer? _hideTimer;

  // LEFT/RIGHT while the controls are shown: a short press moves the focus
  // (button row) or seeks ±5 s (scrubber) on key-up; holding past [tvLongOk]
  // steps to the previous / next track instead.
  Timer? _arrowTimer;
  bool _arrowHeld = false;
  bool _arrowLong = false;

  // Like fill animation (painted only — the toggle is timer-driven). Runs at
  // full speed even when the system reports animations disabled.
  late final AnimationController _likeFill = AnimationController(
    vsync: this,
    duration: tvLikeHold,
    animationBehavior: AnimationBehavior.preserve,
  );

  // Short heart burst played when a like lands (also preserved with
  // animations disabled so it plays its full 520 ms).
  late final AnimationController _burst = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
    animationBehavior: AnimationBehavior.preserve,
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
    appModalDepth.addListener(_onModalDepth);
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
    appModalDepth.removeListener(_onModalDepth);
    _posApp?.pos.removeListener(_onPos);
    _okTimer?.cancel();
    _gateTimer?.cancel();
    _fillTimer?.cancel();
    _hideTimer?.cancel();
    _arrowTimer?.cancel();
    _pickTimer?.cancel();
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
      if (hasTrans) 'tv-np-trans',
      if (widget.onShowQueue != null) 'tv-np-queue',
    ];
  }

  /// Index of the focused button in [_rowIds].
  int _rowIndexOf(AppState app) {
    final ids = _rowIds(app);
    final i = ids.indexOf(_focusId);
    if (i >= 0) return i;
    return _focusFallback.clamp(0, ids.length - 1);
  }

  /// Keeps [_focusId] valid against the current button list: keeps the id if
  /// it still exists, otherwise falls back to the clamped last index.
  void _syncFocus(AppState app) {
    final ids = _rowIds(app);
    final i = ids.indexOf(_focusId);
    if (i >= 0) {
      _focusFallback = i;
      return;
    }
    final c = _focusFallback.clamp(0, ids.length - 1);
    _focusId = ids[c];
    _focusFallback = c;
  }

  /// Id of the focused button, `scrubber` for the progress line, or null
  /// while the controls are hidden.
  String? get _focusedControl {
    if (!_shown) return null;
    if (_zone == _Zone.scrubber) return 'scrubber';
    final app = _posApp;
    if (app == null) return null;
    final ids = _rowIds(app);
    final i = ids.indexOf(_focusId);
    if (i >= 0) return _focusId;
    return ids[_focusFallback.clamp(0, ids.length - 1)];
  }

  void _setShown(bool v) {
    if (!mounted || _shown == v) return;
    _cancelOkHold();
    _clearArrow();
    if (v) _cancelPickTimer();
    setState(() {
      _shown = v;
      if (v) {
        _zone = _Zone.row;
        _focusId = 'tv-np-play';
        _focusFallback = _playButtonIndex;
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

  /// Drops an OK press in progress (release, focus change, Back, skip, track
  /// change): pending timers are cancelled, no button is activated and the
  /// like ring resets.
  void _cancelOkHold() {
    _okTimer?.cancel();
    _okTimer = null;
    _gateTimer?.cancel();
    _gateTimer = null;
    _fillTimer?.cancel();
    _fillTimer = null;
    _okHeld = false;
    _okLong = false;
    _likeGatePassed = false;
    _likeDone = false;
    _okTrackKey = null;
    _cancelLikeFill();
  }

  void _cancelLikeFill() {
    _likeFill.stop();
    if (_likeFill.value != 0) _likeFill.value = 0;
  }

  /// True while the long-OK like fill is running on the heart.
  bool get _likeFilling =>
      _shown && _okHeld && (_likeGatePassed || _likeFill.value > 0);

  void _toggleLike(AppState app) {
    final wasLiked = app.isLiked;
    app.toggleLike();
    if (!wasLiked) _burst.forward(from: 0);
  }

  void _cancelPickTimer() {
    _pickTimer?.cancel();
    _pickTimer = null;
  }

  void _setSel(int? i) {
    if (_sel == i || !mounted) return;
    if (i != null) hideTvExitHint();
    _cancelPickTimer();
    if (i != null) {
      // Auto-cancel: an unpressed pick returns the lyrics to following
      // playback after [tvLyricPickTimeout]. Every UP/DOWN restarts it.
      _pickTimer = Timer(tvLyricPickTimeout, () {
        _pickTimer = null;
        if (mounted && _sel != null) _setSel(null);
      });
    }
    setState(() => _sel = i);
  }

  /// Restarts the controls' idle timer (any remote key or click). They only
  /// hide themselves while playing: paused they stay up until OK resumes
  /// playback or Back hides them. While a modal (queue sheet etc.) is above
  /// the page the timer is not armed; [_onModalDepth] restarts it when the
  /// modal closes.
  void _pokeIdle() {
    if (!_shown) return;
    _hideTimer?.cancel();
    _hideTimer = null;
    if (!(_posApp?.playing ?? false)) return;
    if (appModalDepth.value > 0) return;
    _hideTimer = Timer(tvControlsAutoHide, _onIdle);
  }

  void _onIdle() {
    _hideTimer = null;
    if (!mounted || !_shown) return;
    if (appModalDepth.value > 0) return;
    if (_okHeld || _arrowHeld) {
      // A key is held down (long press / like gesture): never drop the press
      // mid-hold; keep the controls up and re-arm.
      _pokeIdle();
      return;
    }
    _setShown(false);
  }

  void _onModalDepth() {
    if (!_shown) return;
    if (appModalDepth.value > 0) {
      _hideTimer?.cancel();
      _hideTimer = null;
    } else {
      _pokeIdle();
    }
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
        _pokeIdle();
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
    final cur = _rowIndexOf(app);
    final next = (cur + delta).clamp(0, ids.length - 1);
    if (next == cur) return;
    _cancelOkHold();
    setState(() {
      _focusId = ids[next];
      _focusFallback = next;
    });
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
  /// Shown: short (< [tvLongOk]) activates the focused button (no-op on the
  /// scrubber); holding the full [tvLikeGate] starts the like fill, which
  /// toggles like after [tvLikeHold] more (see [_completeLike]); any other
  /// release does nothing.
  KeyEventResult _onOk(AppState app, KeyEvent e) {
    if (e is KeyDownEvent) {
      if (!_okHeld) {
        _okHeld = true;
        _okLong = false;
        _likeGatePassed = false;
        _likeDone = false;
        _okTrackKey = app.track.key;
        _okTimer?.cancel();
        _gateTimer?.cancel();
        _fillTimer?.cancel();
        _okTimer = Timer(tvLongOk, () {
          _okTimer = null;
          if (!_okHeld || _okLong) return;
          _okLong = true;
          if (_shown) return; // like gesture: decided by the gate timer
          // Quick pause/play without pulling up the controls.
          hideTvExitHint();
          if (_sel != null) _setSel(null);
          app.togglePlay();
        });
        if (_shown) {
          _pokeIdle();
          final trackKey = _okTrackKey;
          _gateTimer = Timer(tvLikeGate, () {
            _gateTimer = null;
            if (!_okHeld || !_shown || _likeDone) return;
            if (trackKey != app.track.key) {
              _cancelOkHold();
              return;
            }
            _likeGatePassed = true;
            _likeFill.forward(from: 0);
            _fillTimer = Timer(tvLikeHold, () {
              _fillTimer = null;
              if (!_okHeld || !_likeGatePassed || _likeDone) return;
              if (trackKey != app.track.key) {
                _cancelOkHold();
                return;
              }
              _completeLike(app);
            });
          });
        }
      }
      return KeyEventResult.handled;
    }
    if (e is KeyRepeatEvent) return KeyEventResult.handled;
    if (e is KeyUpEvent) {
      _okTimer?.cancel();
      _okTimer = null;
      _gateTimer?.cancel();
      _gateTimer = null;
      _fillTimer?.cancel();
      _fillTimer = null;
      final held = _okHeld;
      final long = _okLong;
      final gatePassed = _likeGatePassed;
      final done = _likeDone;
      _okHeld = false;
      _okLong = false;
      _likeGatePassed = false;
      _likeDone = false;
      _okTrackKey = null;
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
      // Only a genuinely short press activates the focused button.
      if (!long && !gatePassed && !done && _zone == _Zone.row) {
        _activateFocused(app);
      }
      _pokeIdle();
      return KeyEventResult.handled;
    }
    return KeyEventResult.handled;
  }

  /// Gate passed and the ring filled to 1.0 with OK still held: toggle like
  /// (burst when liking) and clear the ring. The following key-up does not
  /// activate the focused button ([_okLong] / [_likeDone] gate it).
  void _completeLike(AppState app) {
    _likeDone = true;
    final wasLiked = app.isLiked;
    app.toggleLike();
    _likeFill.stop();
    _likeFill.value = 0;
    if (!wasLiked) _burst.forward(from: 0);
    _pokeIdle();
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
      _focusId = 'tv-np-play';
      _focusFallback = _playButtonIndex;
    }
    if (!_open) _sel = null;
    if (_trackKey != t.key) {
      _trackKey = t.key;
      _sel = null;
      _cancelPickTimer();
      _singing = app.lyricIndex;
      _anchor = app.lyricAnchorIndex;
      // A track change mid-hold cancels the like gesture (never like the
      // next track).
      if (_okHeld && _okTrackKey != null && _okTrackKey != t.key) {
        _cancelOkHold();
      }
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
      _cancelPickTimer();
    }
    // Keep the row focus on a button that exists (译 appears with
    // translations); the id is kept across list changes.
    _syncFocus(app);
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
                _ambientBackground(pal),
                // A static vertical vignette toward the bottom edge keeps the
                // progress line and the lyrics legible over bright covers; it
                // stays subtle so the bright wash does not turn muddy.
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0, 0.6, 1],
                      colors: [
                        Color(0x00000000),
                        Color(0x00000000),
                        Color(0x40000000),
                      ],
                    ),
                  ),
                ),
                // Composition: the cover is centred in its fixed slot and
                // the whole left column scales smoothly between three close
                // levels — 1.0 at rest, 0.95 controls shown + playing, 0.91
                // controls shown + paused (see [_body]).
                _body(context, app, t, w, h, uiLang, shown),
                _progressLine(
                  app,
                  w,
                  h,
                  shown: shown,
                  focused: shown && _zone == _Zone.scrubber,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Number of lines the title takes in the left column (1 or 2), measured
  /// at the controls-shown geometry (the playing blend, the widest text box
  /// of the two) so the button slot always stays clear of the progress-line
  /// labels. Shrinking the slot for a two-line title only narrows the text
  /// box, so the loop converges.
  int _titleLines(BuildContext context, String title, double w, double h) {
    int measure(_NpLayout l) {
      final textW =
          l.columnW - (26.0 + 10.0) - l.heartSize - l.titleSize * 0.35;
      if (textW <= 0) return 1;
      final tp = TextPainter(
        text: TextSpan(
          text: title,
          style: _ts(l.titleSize, w: w800, f: F.wide, h: 1.14),
        ),
        maxLines: 2,
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: textW);
      final n = tp.computeLineMetrics().length;
      tp.dispose();
      return n.clamp(1, 2);
    }

    var lines = 1;
    for (var i = 0; i < 4; i++) {
      final l = _layoutFor(
        w,
        h,
        sBox: tvControlsShownScale,
        sContent: tvControlsShownScale,
        titleLines: lines,
      );
      final n = measure(l);
      if (n <= lines) break;
      lines = n;
    }
    return lines;
  }

  Widget _body(
    BuildContext context,
    AppState app,
    Track t,
    double w,
    double h,
    String uiLang,
    bool showControls,
  ) {
    final lines = _titleLines(context, t.title, w, h);
    // One blend parameter drives the three cover scales:
    //   0 = rest (controls hidden)            → cover / title / heart 1.0
    //   1 = controls shown + playing          → 0.95 (layout calibrated here)
    //   2 = controls shown + paused           → 0.91 (a touch smaller)
    // Between 1 and 2 the box geometry (sBox = 0.95) is identical, so only
    // the cover, title, artist and heart change size; the button slot and
    // lyrics never move there.
    final target = showControls ? (app.playing ? 1.0 : 2.0) : 0.0;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: target, end: target),
      duration: motionMs(300),
      curve: Curves.easeOutCubic,
      builder: (context, k, _) {
        final double sBox;
        final double sContent;
        if (k <= 1.0) {
          final s = 1.0 + (tvControlsShownScale - 1.0) * k;
          sBox = s;
          sContent = s;
        } else {
          sBox = tvControlsShownScale;
          sContent =
              tvControlsShownScale +
              (tvControlsPausedScale - tvControlsShownScale) * (k - 1.0);
        }
        final l = _layoutFor(
          w,
          h,
          sBox: sBox,
          sContent: sContent,
          titleLines: lines,
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            // Fixed cover slot: the artwork scales about the slot's centre,
            // so the cover's centre never moves.
            Positioned(
              left: l.edgeX,
              top: l.lyricsTop,
              width: l.slotSize,
              height: l.slotSize,
              child: _cover(t, l, sContent),
            ),
            Positioned(
              left: l.columnLeft,
              top: l.titleTop,
              width: l.columnW,
              child: _titleRow(context, app, t, l),
            ),
            // Permanent button-row slot: the row fades in / out here; its
            // box is the same for controls-shown playing and paused.
            Positioned(
              left: l.columnLeft,
              top: l.rowTop,
              width: l.columnW,
              height: l.rowHeight,
              child: showControls
                  ? _controlsRow(context, app, l)
                  : const SizedBox.shrink(),
            ),
            // The lyrics column is anchored to the REST column's right edge,
            // so it never moves when the left column scales with the
            // controls.
            Positioned(
              left: l.edgeX + l.slotSize + l.gap,
              right: l.edgeX,
              top: app.hasLyrics ? l.lyricsTop : l.edgeY,
              bottom: l.edgeY,
              child: _rightColumn(context, app, t, l, uiLang),
            ),
          ],
        );
      },
    );
  }

  /// Artwork centred in its fixed slot. [sContent] scales the drawn artwork
  /// (1.0 at rest, 0.95 controls shown + playing, 0.91 shown + paused) about
  /// the slot's centre.
  Widget _cover(Track t, _NpLayout l, double sContent) {
    final cover = l.slotSize * sContent;
    final radius = _coverRadius(cover);
    return Center(
      child: Container(
        // Rounded artwork with a small radius and a soft drop shadow over
        // the ambient background. Applied directly on TV (not through
        // motionShadows).
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          boxShadow: [
            BoxShadow(
              color: ba(0.35),
              blurRadius: 28,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Cover(t.cover, w: cover, h: cover, r: radius),
      ),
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
          padding: const EdgeInsets.only(top: 8),
          child: _tx(
            _exitHintText(lang),
            (artistSize * 0.9).clamp(16.0, 17.0).toDouble(),
            w: w600,
            c: wa(0.78),
            lines: 1,
            h: 1.3,
            key: const ValueKey('tv-np-exit-hint'),
          ),
        );
      },
    );
  }

  /// Title row: the now-playing badge, the title and artist (plus the exit
  /// hint), and the like heart flush with the column's right edge and centred
  /// on the title line. The whole row scales with the cover.
  Widget _titleRow(BuildContext context, AppState app, Track t, _NpLayout l) {
    final titleSize = l.titleSize;
    final artistSize = l.artistSize;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(top: titleSize * 0.38),
          child: _NowPlayingBadge(playing: app.playing),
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
        SizedBox(width: titleSize * 0.35),
        Padding(
          padding: EdgeInsets.only(top: l.heartTop),
          child: AnimatedBuilder(
            animation: Listenable.merge([_likeFill, _burst]),
            builder: (context, _) {
              final burst = _burst.value;
              final v = _likeFill.value;
              return _TvHeart(
                liked: app.isLiked,
                // 0 when idle; while the gesture runs: rising 0→1 when
                // liking, draining 1→0 when unliking.
                fill: v <= 0
                    ? 0.0
                    : (app.isLiked ? 1.0 - v : v).clamp(0.0, 1.0),
                burst: burst >= 1.0 ? 0.0 : burst,
                size: l.heartSize,
                onTap: () {
                  _toggleLike(app);
                  _pokeIdle();
                },
              );
            },
          ),
        ),
      ],
    );
  }

  /// Lyrics column: the sung line large and bright in the middle, the lines
  /// before and after it smaller, dimmer and slightly blurred. Shows a quiet
  /// mark when the song has no lyrics (instrumental / MV).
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
    // Following playback the window is top-aligned: the current (singing)
    // line — or line 0 before the first timestamp — sits first, its top on
    // the lyric baseline (= cover top), and the following lines render below
    // it; past lines are not shown. While a lyric is picked with UP/DOWN the
    // window is centred on the picked line (5 rows) so the selection is easy
    // to see.
    final window = picked != null
        ? [for (var i = center - 2; i <= center + 2; i++) i]
        : [for (var i = center; i < center + l.rows; i++) i];
    final big = l.big;
    final small = l.small;
    final sub = l.sub;
    final slot = l.slot;
    // Non-current rows get a slight gaussian blur (static, cheap); the picked
    // line keeps half of it so it stays readable; the sung line is crisp.
    final blurSigma = small * tvLyricBlurFactor;
    const markerKey = ValueKey('tv-np-lyric-sel');

    Widget marker(double height) => Container(
      key: markerKey,
      width: 5,
      height: height,
      margin: const EdgeInsets.only(right: 16),
      decoration: squircle(2.5, color: accent),
    );

    return ClipRect(
      child: OverflowBox(
        // Top aligned: the page positions the right column at the lyric
        // baseline (_body), so the five rows hang from it.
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
                      style: _ts(
                        big,
                        w: w900,
                        f: F.wide,
                        c: white,
                        h: 1.25,
                        ls: 0.3,
                      ),
                    ),
                    if (tr != null) ...[
                      SizedBox(height: big * 0.22),
                      CjkText(
                        tr,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: _ts(sub, w: w600, c: wa(0.82), h: 1.36, ls: 0.1),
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
                                padding: EdgeInsets.only(top: big * 0.08),
                                child: marker(big * 1.12),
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
                      1 => 0.5,
                      2 => 0.38,
                      _ => 0.28,
                    };
              final size = isPicked ? small * 1.08 : small;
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
                      h: 1.22,
                      ls: 0.15,
                    ),
                  ),
                  if (tr != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: CjkText(
                        tr,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _ts(
                          sub * 0.86,
                          w: w600,
                          c: wa(isPicked ? 0.82 : opacity * 0.86),
                          h: 1.3,
                          ls: 0.08,
                        ),
                      ),
                    ),
                ],
              );
              final sigma = isPicked ? blurSigma * 0.5 : blurSigma;
              final rowContent = Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (isPicked) marker(small * 1.2),
                  Expanded(
                    child: ImageFiltered(
                      key: ValueKey('tv-np-blur-$i'),
                      enabled: sigma > 0.01,
                      imageFilter: ImageFilter.blur(
                        sigmaX: sigma,
                        sigmaY: sigma,
                      ),
                      child: content,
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
                    child: rowContent,
                  ),
                ),
              );
            }

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final i in window)
                  row(
                    i,
                    i - center,
                    // The sung line is current; before the first timestamp
                    // the first line takes the current style. While a pick
                    // is active only the sung line is current.
                    current:
                        i == singing && i >= 0 ||
                        (picked == null && i == 0 && singing < 0),
                  ),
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
  /// gains elapsed / remaining (U+2212) labels above its ends, accepts pointer
  /// seek/drag, and while focused (ControlsScrubber) grows taller, lifts a
  /// few pixels so the thumb is not clipped by the screen edge, turns white
  /// with a thumb at the playhead.
  Widget _progressLine(
    AppState app,
    double w,
    double h, {
    required bool shown,
    required bool focused,
  }) {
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
            // Focused: the line lifts 4 px and the box grows so the 14 px
            // thumb can straddle it without being cut off at the bottom edge.
            final lineBottom = focused ? 4.0 : 0.0;
            final boxH = shown ? (focused ? 26.0 : 18.0) : lineH;
            final line = SizedBox(
              height: boxH,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: lineBottom,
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
                      bottom: lineBottom + (lineH - 14) / 2,
                      height: 14,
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
                  padding: const EdgeInsets.fromLTRB(
                    _labelMargin,
                    0,
                    _labelMargin,
                    6,
                  ),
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
                        '−${_fmtTime(remaining)}',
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

  /// Apple Music–style rounded-rectangle button row, centred in the left
  /// column right under the track info — no tray, no mask, no overlay
  /// progress bar. Focused = solid white with a dark glyph and a slight
  /// scale-up; unfocused = translucent white with a white glyph.
  Widget _controlsRow(BuildContext context, AppState app, _NpLayout l) {
    final l10n = context.l10n;
    final mode = _playMode(app, l10n);
    final ids = _rowIds(app);
    final focusedId = _zone == _Zone.row ? _focusedControl : null;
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

    Widget buttonFor(String id) => switch (id) {
      'tv-np-mode' => _TvControlButton(
        id: id,
        icon: mode.icon,
        onTap: () => tap(() {
          _cycleMode(app);
          showToast(_playMode(app, l10n).tip);
        }),
        width: l.btnW,
        height: l.btnH,
        radius: l.btnRadius,
        iconSize: l.btnIcon * 0.95,
        color: app.shuffle ? accent : null,
        active: focusedId == id,
      ),
      'tv-np-prev' => _TvControlButton(
        id: id,
        icon: 'previous',
        onTap: () => tap(() => app.prev(restart: false)),
        width: l.btnW,
        height: l.btnH,
        radius: l.btnRadius,
        iconSize: l.btnIcon,
        // Optical nudge: the glyph's visual mass sits right of its box.
        nudge: const Offset(-1.0, 0),
        active: focusedId == id,
      ),
      'tv-np-play' => _TvControlButton(
        id: id,
        icon: app.playing ? 'pause' : 'play',
        onTap: () => tap(app.togglePlay),
        width: l.playW,
        height: l.playH,
        radius: l.playRadius,
        iconSize: l.playIcon,
        // Optical nudge: the play triangle's centroid sits left of centre;
        // the pause bars are symmetric.
        nudge: app.playing ? Offset.zero : const Offset(1.5, 0),
        active: focusedId == id,
      ),
      'tv-np-next' => _TvControlButton(
        id: id,
        icon: 'next',
        onTap: () => tap(app.next),
        width: l.btnW,
        height: l.btnH,
        radius: l.btnRadius,
        iconSize: l.btnIcon,
        nudge: const Offset(1.0, 0),
        active: focusedId == id,
      ),
      'tv-np-trans' => _TvControlButton(
        id: id,
        icon: '',
        label: '译',
        onTap: () => tap(() => _toggleTranslation(app)),
        width: l.btnW,
        height: l.btnH,
        radius: l.btnRadius,
        iconSize: l.btnIcon * 0.86,
        color: transOn ? white : wa(0.5),
        active: focusedId == id,
      ),
      'tv-np-queue' => _TvControlButton(
        id: id,
        icon: 'queue',
        onTap: () => tap(() => widget.onShowQueue?.call()),
        width: l.btnW,
        height: l.btnH,
        radius: l.btnRadius,
        iconSize: l.btnIcon * 0.95,
        active: focusedId == id,
      ),
      _ => const SizedBox.shrink(),
    };

    // The row spans exactly the artwork column: its left and right edges line
    // up with the cover's edges (the strongest alignment cue). Six buttons
    // fill the width with tight 0.16× gaps; fewer are spaced evenly.
    return SizedBox(
      width: l.columnW,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0.0, end: 1.0),
        duration: motionMs(180),
        curve: Curves.easeOut,
        builder: (context, t, child) => Opacity(opacity: t, child: child),
        child: Row(
          key: const ValueKey('tv-np-controls'),
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [for (final id in ids) buttonFor(id)],
        ),
      ),
    );
  }
}

/// Layout of the Now Playing page for two blend values:
/// - [sBox]: the geometry of the left column (its horizontal inset, width,
///   title row position and the permanent button-row slot). It is 1.0 at
///   rest and [tvControlsShownScale] while the controls are shown — the same
///   for paused and playing, so the boxes never move between those two.
/// - [sContent]: the scale of the cover, title, artist and heart. 1.0 at
///   rest (largest cover), [tvControlsShownScale] while the controls are
///   shown and playing, [tvControlsPausedScale] while shown and paused (a
///   touch smaller — the pause change is gentle and perceptible).
/// The cover is drawn in a fixed slot anchored at the lyric baseline and
/// scales from the slot's centre. The lyric window ([lyricsTop], [big],
/// [small], [sub], [slot]) is fixed — the lyrics never move or scale.
class _NpLayout {
  const _NpLayout({
    required this.edgeX,
    required this.edgeY,
    required this.lyricsTop,
    required this.slotSize,
    required this.coverRadius,
    required this.columnLeft,
    required this.columnW,
    required this.titleTop,
    required this.rowTop,
    required this.rowHeight,
    required this.gap,
    required this.big,
    required this.small,
    required this.sub,
    required this.slot,
    required this.titleSize,
    required this.artistSize,
    required this.heartSize,
    required this.heartTop,
    required this.rows,
    required this.btnW,
    required this.btnH,
    required this.playW,
    required this.playH,
    required this.btnGap,
    required this.btnRadius,
    required this.playRadius,
    required this.btnIcon,
    required this.playIcon,
  });

  final double edgeX;
  final double edgeY;
  final double lyricsTop;

  /// Side of the fixed cover slot at rest (= the artwork column width).
  final double slotSize;

  /// Corner radius of the artwork.
  final double coverRadius;

  /// Left edge / width of the title row and the button-row slot.
  final double columnLeft;
  final double columnW;

  /// Top of the title row (under the cover at the shown geometry).
  final double titleTop;

  /// Fixed position / height of the permanent button-row slot.
  final double rowTop;
  final double rowHeight;

  final double gap;
  final double big;
  final double small;
  final double sub;
  final double slot;
  final double titleSize;
  final double artistSize;
  final double heartSize;
  final double heartTop;

  /// Lyric rows visible at once (the top-aligned window, at most 5).
  final int rows;
  final double btnW;
  final double btnH;
  final double playW;
  final double playH;
  final double btnGap;
  final double btnRadius;
  final double playRadius;
  final double btnIcon;
  final double playIcon;
}

/// Height of the progress-line block at the bottom when the controls are
/// shown: the 15 px time labels (height 1.25) + 6 px gap + 18 px line box.
const double _progressBlockHeight = 15 * 1.25 + 6 + 18;

/// Screen-edge margin of the elapsed / remaining labels above the progress
/// line (the line itself is edge-to-edge).
const double _labelMargin = 16.0;

/// Cover / title / heart scale while the controls are shown and playing
/// (the auto-hide window): the largest of the two controls-shown states; the
/// layout is calibrated on it.
const double tvControlsShownScale = 0.95;

/// Cover / title / heart scale while the controls are shown and paused: the
/// smallest state — only a little smaller than [tvControlsShownScale].
const double tvControlsPausedScale = 0.91;

/// Rounded-square button sizes for a column [columnW] wide. Sized for the
/// worst case of six buttons (mode · prev · play · next · 译 · queue): five
/// regular buttons, the play button 1.15× larger, and five tight gaps of
/// 0.16× a button fill the column width exactly (the row is spread with
/// [MainAxisAlignment.spaceBetween], so its edges align with the column's).
/// With fewer buttons the row still spans the column, simply spaced wider.
class _RowMetrics {
  const _RowMetrics({
    required this.btnW,
    required this.btnH,
    required this.playW,
    required this.playH,
    required this.gap,
  });

  final double btnW;
  final double btnH;
  final double playW;
  final double playH;
  final double gap;

  double get height => playH;
}

/// 5 regular (1×) + play (1.15×) + 5 gaps (0.16×) = 6.95 units.
const double _rowUnits = 6.95;

_RowMetrics _rowMetrics(double columnW) {
  final unit = columnW / _rowUnits;
  return _RowMetrics(
    btnW: unit,
    btnH: unit,
    playW: unit * 1.15,
    playH: unit * 1.15,
    gap: unit * 0.16,
  );
}

double _coverRadius(double cover) =>
    (cover * 0.04).clamp(10.0, 16.0).toDouble();

/// Horizontal content margin: slightly more than 2/3 of the artwork top
/// margin at rest and at least 10 % of the width (128 px at 1280×720), so the
/// artwork is not pushed against the left edge. Shared by the artwork slot
/// and the lyrics column's right edge.
double _edgeX(double w, double h) {
  final edgeY = (h * 0.075).clamp(40.0, 72.0).toDouble();
  final m = _lyricMetrics(h);
  final topAtRest = math.max(edgeY, (h - m.slot * 5) / 2);
  return math.max(w * 0.10, topAtRest * 2 / 3).clamp(96.0, 220.0).toDouble();
}

/// Rest column width (before any fit adjustment) for the given page size.
double _maxColumn(double w, double h, double lyricsTop, double edgeY) => math
    .min(h * 0.52, math.min(w * 0.30, h - lyricsTop - edgeY - 150))
    .clamp(180.0, 420.0)
    .toDouble();

_NpLayout _layoutFor(
  double w,
  double h, {
  double sBox = 1.0,
  double sContent = 1.0,
  int titleLines = 1,
}) {
  final edgeX = _edgeX(w, h);
  final edgeY = (h * 0.075).clamp(40.0, 72.0).toDouble();
  final m = _lyricMetrics(h);
  final lyricsTop = math.max(edgeY, (h - m.slot * 5) / 2);
  final gap = (w * 0.045).clamp(36.0, 96.0).toDouble();
  final rowGap = (h * 0.02).clamp(12.0, 18.0).toDouble() * tvControlsShownScale;
  const clearance = 28.0;
  double titleAt(double c) => (c * 0.074).clamp(22.0, 34.0).toDouble();
  double artistAt(double c) => (c * 0.048).clamp(15.0, 22.0).toDouble();
  // Geometry of the largest controls-shown state (sBox = sContent = shown
  // scale): slot inset + cover + title gap + title lines + artist gap +
  // artist + row gap + button slot must end [clearance] above the labels.
  const sm = tvControlsShownScale;
  final avail = h - _progressBlockHeight - clearance - lyricsTop;
  double heightFor(double c, int lines) =>
      c * (1 - sm) / 2 +
      c * sm * 1.05 +
      titleAt(c) * sm * 1.14 * lines +
      6 * sm +
      artistAt(c) * sm * 1.3 +
      rowGap +
      _rowMetrics(c * sm).height;
  // The slot stays as large as allowed; only long (two-line) titles shrink
  // it in small steps so the button slot never reaches the labels.
  var c = _maxColumn(w, h, lyricsTop, edgeY);
  while (c > 180 && heightFor(c, titleLines) > avail) {
    c *= 0.97;
  }
  final slotSize = c;
  final columnLeft = edgeX + c * (1 - sBox) / 2;
  final columnW = c * sBox;
  final titleTop = lyricsTop + c * (1 - sBox) / 2 + c * sBox * 1.05;
  final row = _rowMetrics(c * sm);
  final rowTop =
      titleTop +
      titleAt(c) * sm * 1.14 * titleLines +
      6 * sm +
      artistAt(c) * sm * 1.3 +
      rowGap;
  final titleSize = titleAt(c) * sContent;
  final artistSize = artistAt(c) * sContent;
  final coverRadius = _coverRadius(c);
  final shownCoverR = _coverRadius(c * sm);
  final btnRadius = math.min(row.btnW * 0.22, shownCoverR - 1.5).toDouble();
  final playRadius = math.min(row.playW * 0.22, shownCoverR - 1.5).toDouble();
  // The heart reads from 3 m: a little larger than the title's text height,
  // centred on the title line, flush with the column's right edge.
  final heartSize = titleSize * 1.15;
  final heartTop = math.max(0.0, titleSize * 1.14 / 2 - heartSize / 2);
  return _NpLayout(
    edgeX: edgeX,
    edgeY: edgeY,
    lyricsTop: lyricsTop,
    slotSize: slotSize,
    coverRadius: coverRadius,
    columnLeft: columnLeft,
    columnW: columnW,
    titleTop: titleTop,
    rowTop: rowTop,
    rowHeight: row.height,
    gap: gap,
    big: m.big,
    small: m.small,
    sub: m.sub,
    slot: m.slot,
    titleSize: titleSize,
    artistSize: artistSize,
    heartSize: heartSize,
    heartTop: heartTop,
    rows: ((h - edgeY - lyricsTop) / m.slot).floor().clamp(2, 5),
    btnW: row.btnW,
    btnH: row.btnH,
    playW: row.playW,
    playH: row.playH,
    btnGap: row.gap,
    btnRadius: btnRadius,
    playRadius: playRadius,
    btnIcon: row.btnH * 0.44,
    playIcon: row.playH * 0.44,
  );
}

// ───────────── Pieces ─────────────

/// Background layers of the page, derived from the cover palette: an opaque
/// vertical gradient plus a soft radial glow anchored behind the top-left
/// artwork. Both are axis-aligned (vertical / circular) and the glow fades to
/// fully transparent, so no diagonal edge and no overlapping semi-transparent
/// band can show up as a seam on the TV GPU.
///
/// Chromatic covers get a bright, airy Apple Music–style wash: top lightness
/// ≈ 0.50, mid ≈ 0.32, bottom ≈ 0.20 with a slight hue drift, and a lighter,
/// more saturated glow (≈ 0.65) fading to alpha 0. Lightness never exceeds
/// [tvAmbientMaxLightness] and saturation stays below 0.9, so nothing clips
/// to pure white. Achromatic (black & white) covers keep a neutral dark.
({LinearGradient base, RadialGradient glow}) tvAmbientLayers(CoverPalette pal) {
  final dom = HSLColor.fromColor(pal.dominant);
  final deep = HSLColor.fromColor(pal.deep);
  final chromatic = dom.saturation > 0.12;
  final hue = chromatic ? dom.hue : deep.hue;
  final sat = chromatic ? dom.saturation.clamp(0.32, 0.82).toDouble() : 0.0;
  Color tone(double shift, double satScale, double light, [double a = 1]) =>
      HSLColor.fromAHSL(
        1,
        (hue + shift) % 360,
        (sat * satScale).clamp(0.0, 0.88).toDouble(),
        light.clamp(0.0, tvAmbientMaxLightness).toDouble(),
      ).toColor().withValues(alpha: a);
  final base = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: chromatic
        ? [tone(-8, 0.95, 0.50), tone(2, 0.92, 0.32), tone(12, 0.90, 0.20)]
        : [tone(-8, 0.90, 0.20), tone(2, 0.85, 0.12), tone(12, 0.80, 0.07)],
    stops: const [0.0, 0.5, 1.0],
  );
  final g = chromatic ? tone(-16, 1.0, 0.65) : tone(-8, 0.9, 0.30);
  final glow = RadialGradient(
    center: const Alignment(-0.9, -0.85),
    radius: 1.45,
    colors: [
      g.withValues(alpha: 0.72),
      g.withValues(alpha: 0.26),
      g.withValues(alpha: 0.0),
    ],
    stops: const [0.0, 0.5, 1.0],
  );
  return (base: base, glow: glow);
}

/// Upper bound on the lightness of any ambient background colour (never
/// pure white).
const double tvAmbientMaxLightness = 0.72;

/// The page background: opaque vertical base with the top-left radial glow
/// painted over it (the glow fades to alpha 0, so its edge is invisible).
Widget _ambientBackground(CoverPalette pal) {
  final layers = tvAmbientLayers(pal);
  return Stack(
    fit: StackFit.expand,
    children: [
      DecoratedBox(
        key: const ValueKey('tv-np-ambient-base'),
        decoration: BoxDecoration(gradient: layers.base),
      ),
      DecoratedBox(
        key: const ValueKey('tv-np-ambient-glow'),
        decoration: BoxDecoration(gradient: layers.glow),
      ),
    ],
  );
}

/// Type and row metrics of the lyric window (golden-ratio sizes, Apple Music
/// feel): big : small : sub ≈ 1 : 1/1.5 : 1/2.25, one row of 1.87 × big so
/// the five visible rows fit the screen with the larger type. Fixed — the
/// lyrics never move or scale when the controls appear.
({double big, double small, double sub, double slot}) _lyricMetrics(double h) {
  final big = (h * 0.072).clamp(38.0, 60.0).toDouble();
  final small = big / 1.5;
  return (big: big, small: small, sub: small / 1.5, slot: big * 1.87);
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

/// Apple Music–style rounded-square button on the Now Playing page (no tray
/// behind the row). Focused ([active]) = solid white with a dark glyph and a
/// slight scale-up; unfocused = translucent white with a white glyph. The
/// corner radius is tighter than the artwork's. Pointer hover lifts the
/// translucency a little and press scales it down.
class _TvControlButton extends StatefulWidget {
  const _TvControlButton({
    required this.id,
    required this.icon,
    required this.onTap,
    required this.width,
    required this.height,
    required this.radius,
    required this.iconSize,
    this.label,
    this.color,
    this.active = false,
    this.nudge = Offset.zero,
  });

  final String id, icon;
  final VoidCallback onTap;
  final double width, height, radius, iconSize;

  /// Glyph shown instead of [icon] (e.g. the Translate button's 译).
  final String? label;

  /// Unfocused glyph colour (defaults to white).
  final Color? color;

  /// Whether this button currently holds the row focus.
  final bool active;

  /// Optical nudge of the glyph inside the button (px).
  final Offset nudge;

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
    final radius = widget.radius;
    final glyph = widget.label != null
        ? CjkText(
            widget.label!,
            style: _ts(widget.iconSize, w: w800, c: iconColor, h: 1.0),
          )
        : Ico(widget.icon, size: widget.iconSize, color: iconColor);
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
          scale: _pressed ? 0.94 : (active ? 1.07 : 1.0),
          duration: motionMs(150),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: motionMs(140),
            curve: Curves.easeOut,
            width: widget.width,
            height: widget.height,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              color: active ? white : wa(_hover ? 0.22 : 0.14),
            ),
            child: Transform.translate(offset: widget.nudge, child: glyph),
          ),
        ),
      ),
    );
  }
}

/// The heart under the artwork, at the right end of the title block. It is
/// not a remote-focusable control (tap it with a pointer, or use the long-OK
/// like gesture) and has no disc, ring or background.
///
/// At rest: red outline heart when not liked, solid red heart when liked.
/// While the long-OK like gesture runs ([fill] 0 → 1) the heart itself is the
/// indicator: its outline is traced from dim red to bright red along the
/// heart's edge, starting at the bottom tip and sweeping up around both lobes
/// (on a liked track the bright stroke drains back to dim). [burst] (0–1)
/// plays the short heart pop and particle burst after a like lands.
class _TvHeart extends StatefulWidget {
  const _TvHeart({
    required this.liked,
    required this.fill,
    required this.burst,
    required this.size,
    required this.onTap,
  });

  final bool liked;
  final double fill;
  final double burst;
  final double size;
  final VoidCallback onTap;

  @override
  State<_TvHeart> createState() => _TvHeartState();
}

class _TvHeartState extends State<_TvHeart> {
  bool _hover = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final fill = widget.fill.clamp(0.0, 1.0).toDouble();
    final burst = widget.burst.clamp(0.0, 1.0).toDouble();
    final liked = widget.liked;
    final s = widget.size;
    final tracing = fill > 0;
    // Liking: the bright stroke grows 0 → 1. Unliking: it drains 1 → 0.
    final progress = (liked ? 1.0 - fill : fill).clamp(0.0, 1.0).toDouble();
    final pop = burst > 0 && burst < 1
        ? 1.0 + 0.4 * math.sin(math.pi * burst)
        : 1.0;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        key: const ValueKey('tv-np-heart'),
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed ? 0.88 : (_hover ? 1.08 : 1.0),
          duration: motionMs(140),
          curve: Curves.easeOutCubic,
          child: SizedBox(
            width: s,
            height: s,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Transform.scale(
                  scale: pop,
                  child: SizedBox(
                    width: s * 0.88,
                    height: s * 0.88,
                    child: tracing
                        ? CustomPaint(
                            key: const ValueKey('tv-np-heart-trace'),
                            painter: _HeartTracePainter(progress: progress),
                          )
                        : liked
                        ? Ico('heart-filled', size: s * 0.88, color: heart)
                        : CustomPaint(
                            key: const ValueKey('tv-np-heart-outline'),
                            painter: _HeartTracePainter(
                              progress: 1.0,
                              opacity: _hover ? 1.0 : 0.92,
                            ),
                          ),
                  ),
                ),
                if (burst > 0 && burst < 1)
                  Positioned(
                    left: -s * 0.6,
                    top: -s * 0.6,
                    width: s * 2.2,
                    height: s * 2.2,
                    child: IgnorePointer(
                      child: CustomPaint(
                        key: const ValueKey('tv-np-like-burst'),
                        painter: _LikeBurstPainter(t: burst, button: s),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Heart outline traced by progress: the heart's edge is drawn in dim red,
/// then the first [progress] fraction — starting at the bottom tip and
/// sweeping up and around — is drawn in bright red, slightly thicker as it
/// brightens.
class _HeartTracePainter extends CustomPainter {
  const _HeartTracePainter({required this.progress, this.opacity = 1.0});

  final double progress;

  /// Overall opacity of the bright stroke (the dim trace is slightly darker
  /// too when this is below 1).
  final double opacity;

  /// The 24×24 outline of the app's heart icon (assets/icons/heart.svg),
  /// starting at the bottom tip (12, 20).
  static final Path _unit = Path()
    ..moveTo(12, 20)
    ..cubicTo(12, 20, 3, 14.6, 3, 8.9)
    ..cubicTo(3, 6.2, 5.1, 4, 7.7, 4)
    ..cubicTo(9.6, 4, 11.2, 5.1, 12, 6.8)
    ..cubicTo(12.8, 5.1, 14.4, 4, 16.3, 4)
    ..cubicTo(18.9, 4, 21, 6.2, 21, 8.9)
    ..cubicTo(21, 14.6, 12, 20, 12, 20)
    ..close();

  /// Dim red of the untraced part of the outline.
  static const Color dim = Color(0xFF6E2530);

  /// The heart path scaled into [size], starting at the bottom tip.
  static Path heartPath(Size size) {
    final k = size.shortestSide / 24;
    return _unit.transform(
      (Matrix4.identity()
            ..translateByDouble(
              size.width / 2 - 12 * k,
              size.height / 2 - 12 * k,
              0,
              1,
            )
            ..scaleByDouble(k, k, 1, 1))
          .storage,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.shortestSide / 24;
    final path = heartPath(size);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4 * k
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = dim.withValues(alpha: opacity),
    );
    final p = progress.clamp(0.0, 1.0).toDouble();
    if (p <= 0) return;
    final metric = path.computeMetrics().first;
    final seg = metric.extractPath(0, metric.length * p);
    canvas.drawPath(
      seg,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = (2.4 + 0.5 * p) * k
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = heart.withValues(alpha: opacity),
    );
  }

  @override
  bool shouldRepaint(_HeartTracePainter old) =>
      old.progress != progress || old.opacity != opacity;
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
