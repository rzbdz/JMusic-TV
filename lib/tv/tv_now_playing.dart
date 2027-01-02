// Apple TV–style Now Playing for the 10-foot layout, with the player visuals
// fused from am_atv (MIT — see THIRD_PARTY_NOTICES.md): the blurred-cover
// backdrop, the focal-anchor lyric viewport with FLIP scrolling, the thin
// vector heart and the Apple Music controls chrome. The remote state machine
// below is ours, unchanged.
//
// Layout: rounded-rectangle artwork with the track info on the left, the lyric
// viewport filling the right half of the screen to the right edge, a thin
// persistent progress line at the bottom edge, and rounded-square controls
// that fade into a permanent slot under the track info when the remote asks
// for them. The left column scales between three close levels, centred on
// the artwork: 1.0 at rest, 0.95 while controls are shown and playing, 0.91
// while paused (controls shown or not). Under reduceMotion (TV default) the
// page is static: no tickers, no blur animation, transitions instant; the
// preserved controllers only run when motion is enabled.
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
// - long OK (≥ [tvLikeGate], 800 ms) starts the like gesture from ANY state,
//   hidden or shown: a full-screen dim + circular frosted lens + big floating
//   heart overlay (NpLikeOverlay) fades in, the small heart hides, and the
//   big heart's outline traces over [tvLikeHold] (2 s, 2.8 s total): liking
//   traces CLOCKWISE and fills the heart in, unliking traces COUNTER-CLOCKWISE
//   and drains it. Completing while still held toggles like (burst when
//   liking), keeps the overlay ~350 ms then fades it; releasing (or any
//   arrow key / focus change / skip / track change / Back) before completion
//   cancels without any action. A release between [tvLongOk] and
//   [tvLikeGate] does nothing. There is no long-OK play/pause any more.
//   Timer-driven (never tied to AnimationController status, which runs at 5 %
//   speed when the TV reports animations disabled).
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
// - UP: focus the heart under the title → HeartZone;
//   DOWN: focus the persistent bottom progress line → ControlsScrubber;
// - short OK (< [tvLongOk]): activate the focused button;
// - holding OK ≥ [tvLikeGate]: the like gesture overlay (see Hidden);
// - Back / Escape: hide the controls (stay on the page).
//
// HeartZone (controls visible, heart focused)
// The small heart is wrapped in a rounded-rectangle focus block (accent thin
// border + light tint, no fill when unfocused).
// - short OK: toggle like (burst when liking); long OK: the like gesture;
// - UP: no-op (top edge); DOWN: back to ControlsRow;
// - LEFT / RIGHT: no-op (no focus move, no seek, no skip);
// - Back / Escape: hide the controls.
//
// ControlsScrubber (controls visible, progress line focused)
// - LEFT / RIGHT short: seek ∓ / ± 5 s (on key-up, so a hold never seeks
//   first); long: prev(restart:false) / next();
// - UP: back to ControlsRow (remembers the focused button); DOWN: no-op
//   (bottom edge);
// - short OK: no-op; long OK: the same like gesture overlay;
// - Back / Escape: hide the controls.
//
// Auto-hide: armed only while playing and restarted by every key / pointer
// interaction; never while a key is held down or a modal (queue sheet etc.)
// is above the page — the timer restarts when the modal closes. Paused never
// auto-hides.
//
// Exit hint (r8): the page draws no exit text any more. Back from the home
// root opens Now Playing with the "再按返回退出" toast for 1 s (main.dart /
// TvBackController, shown by the shell's ToastView over this page).
//
// Visuals: the background is the cover sampled at 96 px, box-blurred and
// tone-mapped (NpBackdrop) with a subtle bottom vignette. The artwork
// (NpCoverArt) is a rounded rectangle (radius = slot × 0.04) with a soft drop
// shadow and a white inner hairline, drawn centred in a fixed slot anchored at
// the lyric baseline so its centre never moves; it crossfades 360 ms between
// tracks and scales from the centre between 1.0 (rest), 0.95 (controls shown
// + playing) and 0.91 (paused) over 300 ms decelerate
// (1 − (1 − t)^2.4, am_atv); the title row scales and shifts with it (boxes
// calibrated on 0.95). The title and artist start flush with the cover's
// left edge; the now-playing mark beside the artist is the animated
// NpBandIndicator (static under reduceMotion). The like heart (NpHeart: thin
// #F42850 outline, solid when liked, #FF2442 trace sweeping the edge while
// the long-OK gesture fills) is flush with the column's right edge, centred
// on the title line, 1.15× the title size. Lyrics fill the right half
// (NpLyricsView): at rest the active line's block starts half a line height
// below the cover top, upcoming lines below and past lines above stay in the
// waterfall (the reel is hard-clipped to the full screen height, so historical
// lines scroll continuously off the top edge); a pick centres the picked row
// in the view, rows FLIP 750 ms with the am_atv stagger (snap on jumps >
// 2 lines), non-current rows are blurred stepwise (nearest σ = neighbour size
// × 0.03, then ×1.7 / ×2.4 / ×3, capped at 3 px), top 3 % / bottom
// 24 %↔10 % fade masks, and the picked line gets a rounded backdrop and the
// accent marker. The button row (NpChromeFade + NpControlButton) stays
// mounted in a permanent slot under the title/artist and spans the scaled
// column; the buttons are rounded squares (radius 0.22 × size, tighter than
// the cover's; focused = solid white with a dark glyph and a 1.07 scale-up;
// unfocused = translucent white) with no tray or mask. The bottom progress
// line (NpProgressLine) is edge-to-edge, gains elapsed / remaining labels
// 16 px from the screen edges 6 px above the line when the controls show,
// and becomes a lifted capsule with a thumb while the scrubber is focused.
//
// Translation: shown under the original lyric lines (smaller, dimmer) when
// on. Default: off for English lyrics, on for other languages, falling back
// to the UI language when the lyrics have no letters. The Translate button
// stores an explicit on/off choice in the app prefs (AppState.lyricTranslation).

import '../cover_color.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../data.dart';
import '../l10n/l10n.dart';
import '../motion.dart';
import '../state.dart';
import '../theme.dart';
import '../ui.dart';
import '../ui/modal_depth.dart' show appModalDepth;
import 'np/np_backdrop.dart';
import 'np/np_controls.dart';
import 'np/np_cover.dart';
import 'np/np_heart.dart';
import 'np/np_like_overlay.dart';
import 'np/np_lyrics.dart';

// ───────────── Controls overlay hooks ─────────────

/// How long the controls stay up without a remote key or a click while
/// playing. While paused the controls never hide themselves.
const Duration tvControlsAutoHide = Duration(seconds: 5);

/// Hold time of a D-pad key that counts as a long press: the OK "long"
/// threshold (a release before it is a short press) and long LEFT/RIGHT
/// (previous / next track). Matches the app-wide long-press duration in
/// tv_input.dart.
const Duration tvLongOk = Duration(milliseconds: 550);

/// How long OK must stay held (in any state — controls hidden or shown)
/// before the like gesture starts: the overlay fades in and the big heart's
/// trace begins. A shorter release is either a normal short OK
/// (< [tvLongOk]) or does nothing.
const Duration tvLikeGate = Duration(milliseconds: 800);

/// Duration of the like fill once the gate has passed: the big heart's
/// outline traces from dim to bright red over this duration and toggles like
/// / unlike when it completes while still held (gate + fill = 2.8 s total).
const Duration tvLikeHold = Duration(seconds: 2);

/// Fade / scale-in of the like overlay once the gate passes.
const Duration tvLikeOverlayIn = Duration(milliseconds: 180);

/// Fade-out of the like overlay when the gesture is cancelled or after a
/// completed like has been shown.
const Duration tvLikeOverlayOut = Duration(milliseconds: 220);

/// How long the completed state (solid heart + burst) stays on the like
/// overlay before it fades out.
const Duration tvLikeOverlayHold = Duration(milliseconds: 350);

/// How long a lyric pick (UP/DOWN while the controls are hidden) stays
/// armed without another UP/DOWN or OK before it clears itself and the lyrics
/// return to following playback.
const Duration tvLyricPickTimeout = Duration(seconds: 3);

/// Blur sigma of the non-current lyric rows, as a fraction of the
/// neighbour font size: the nearest rows keep σ = size × factor, further
/// rows step up ×1.7 / ×2.4 / ×3 (capped at 3 px); the current and picked
/// rows stay crisp.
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

/// Whether the heart under the title holds the focus (HeartZone, controls
/// shown): the small heart is wrapped in a rounded-rectangle focus block.
bool get tvHeartFocused =>
    _active != null && _active!._shown && _active!._zone == _Zone.heart;

/// Whether the like gesture is running right now (long OK held past the
/// gate, in any state). The trace is painted on the big heart inside the
/// [NpLikeOverlay] while the small heart is hidden.
bool get tvLikeFocused => _active?._likeFilling ?? false;

/// Whether the Translate button is the focused button of the row.
bool get tvTransFocused => _active?._focusedControl == 'tv-np-trans';

/// The focused control while the controls are shown: a button id such as
/// `tv-np-play` / `tv-np-next` / `tv-np-trans` / `tv-np-queue`, `heart` for
/// the heart under the title, `scrubber` for the progress line, or null when
/// the controls are hidden.
String? get tvFocusedControl => _active?._focusedControl;

/// Progress of the like fill (0 → 1), 0 while the gate has not passed.
double get tvLikeProgress => _active?._likeFill.value ?? 0;

/// Fade of the like overlay (0 = hidden, 1 = fully shown).
double get tvLikeOverlayAppear => _active?._overlayCtrl.value ?? 0;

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
bool hideTvControls() {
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

// ───────────── Page ─────────────

class TvNowPlaying extends StatefulWidget {
  const TvNowPlaying({super.key, this.onShowQueue});

  /// Opens the queue (the existing D-pad navigable queue sheet); the queue
  /// button is omitted when null.
  final VoidCallback? onShowQueue;

  @override
  State<TvNowPlaying> createState() => _TvNowPlayingState();
}

/// Focus of the shown controls (see docs/tv-now-playing-state-machine.md):
/// the heart under the title, the button row, or the progress line. Spatially
/// from top to bottom: heart ↑ → row ↑ ↓ → scrubber; edges stop.
enum _Zone { heart, row, scrubber }

/// Padding of the rounded-rectangle focus block around the small heart and
/// its corner radius (same language as the rail / tabs highlight).
const double _heartFocusPad = 6;
const double _heartFocusRadius = 10;

/// Index of Play/Pause in the button row: mode · prev · **play** · next ·
/// 译? · queue?.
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

  // True when the next-two cover prefetch was scheduled for the current
  // open session (reset when Now Playing closes).
  bool _coversWarmed = false;

  // OK press. A release before [tvLongOk] is a short press (hidden: toggle
  // play/pause + controls, or seek to a lyric pick; shown: activate the
  // focused control). Holding for the full [tvLikeGate] (800 ms) starts the
  // like gesture overlay in ANY state (hidden or shown); it completes after
  // [tvLikeHold] more (2.8 s total). All timer-driven: AnimationController
  // status is not reliable when the TV reports animations disabled.
  Timer? _okTimer; // tvLongOk threshold
  Timer? _gateTimer; // tvLikeGate (any state)
  Timer? _fillTimer; // tvLikeHold after the gate
  Timer? _overlayTimer; // tvLikeOverlayHold after completion
  bool _okHeld = false;
  bool _okLong = false;
  bool _likeGatePassed = false;
  bool _likeDone = false;
  String? _okTrackKey;

  // True for the whole UNLIKING gesture until the overlay has fully faded
  // out. Set when the gate passes on a liked track (grey drain + trace), kept
  // while the cancel request is in flight (even though app.isLiked may
  // already report false optimistically) and cleared when the overlay closes.
  // The big heart then paints in the neutral grey palette so a cancel-like
  // reads as "removing" rather than another red heart. Liking stays red.
  // [_unlikeClear] holds the clear until the fade-out timer has finished.
  bool _unlikeGesture = false;
  bool _unlikeClear = false;
  Timer? _unlikeClearTimer;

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

  // Like overlay fade: forward when the gate passes, reverse when the
  // gesture is cancelled or after the completed state has been held.
  late final AnimationController _overlayCtrl = AnimationController(
    vsync: this,
    duration: tvLikeOverlayIn,
    reverseDuration: tvLikeOverlayOut,
    animationBehavior: AnimationBehavior.preserve,
  );

  // 140 ms fade of the rounded-rectangle focus block around the small heart
  // (HeartZone). Preserved so it also animates when the TV reports animations
  // disabled: it is direct feedback for a remote key.
  late final AnimationController _heartFocus = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 140),
    animationBehavior: AnimationBehavior.preserve,
  );

  // mpv ticks the position ~10 times a second, but the lyrics only change
  // with the sung line: listen to [AppState.pos] and rebuild only then.
  AppState? _posApp;
  String _posTrackCover = '';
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
    _overlayTimer?.cancel();
    _hideTimer?.cancel();
    _arrowTimer?.cancel();
    _pickTimer?.cancel();
    _likeFill.dispose();
    _unlikeClearTimer?.cancel();
    _unlikeClearTimer = null;
    _burst.dispose();
    _overlayCtrl.dispose();
    _heartFocus.dispose();
    _pageNode.dispose();
    if (identical(_active, this)) {
      _active = null;
      tvControlsVisible.value = false;
    }
    super.dispose();
  }

  /// Button row for the current state, left → right:
  /// mode · prev · play/pause · next · 译? · queue?.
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

  /// Id of the focused control, `heart` for the heart under the title,
  /// `scrubber` for the progress line, or null while the controls are hidden.
  String? get _focusedControl {
    if (!_shown) return null;
    if (_zone == _Zone.heart) return 'heart';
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
    _syncHeartFocus();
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
    _syncHeartFocus();
  }

  /// Drives the rounded-rectangle focus block around the small heart
  /// (forward while the HeartZone holds the focus, back otherwise).
  void _syncHeartFocus() {
    final on = _shown && _zone == _Zone.heart;
    if (on) {
      _heartFocus.forward();
    } else {
      _heartFocus.reverse();
    }
  }

  /// Drops an OK press in progress (release, focus change, Back, skip, track
  /// change): pending timers are cancelled, no button is activated and the
  /// like fill / overlay reset.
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
    _unlikeClear = false;
    _unlikeGesture = false;
    _dismissOverlay();
  }

  void _cancelLikeFill() {
    _likeFill.stop();
    if (_likeFill.value != 0) _likeFill.value = 0;
  }

  /// Fades the like overlay out now (cancelled, or after the completed state
  /// was held for [tvLikeOverlayHold]). The grey unliking flag is held until
  /// the fade has finished so the resting grey outline does not flash red.
  void _dismissOverlay() {
    _overlayTimer?.cancel();
    _overlayTimer = null;
    final ctrl = _overlayCtrl;
    if (ctrl.value > 0 || ctrl.isAnimating) {
      _unlikeClearTimer?.cancel();
      _unlikeClear = true;
      _unlikeClearTimer = Timer(tvLikeOverlayOut, () {
        _unlikeClearTimer = null;
        if (!_unlikeClear) return; // a new gesture took over
        _unlikeClear = false;
        if (!ctrl.isAnimating && ctrl.value <= 0) _unlikeGesture = false;
      });
      ctrl.reverse();
    } else {
      _unlikeClearTimer?.cancel();
      _unlikeClearTimer = null;
      _unlikeClear = false;
      _unlikeGesture = false;
    }
  }

  /// True while the long-OK like gesture is running (past the gate, before
  /// the toggle lands), in any state.
  bool get _likeFilling =>
      _okHeld && !_likeDone && (_likeGatePassed || _likeFill.value > 0);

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
  /// on key-up; long = prev/next track, focus stays put. In the HeartZone
  /// LEFT/RIGHT do nothing.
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
    if (_zone == _Zone.heart) {
      // Direction keys cancel a held OK (the like gesture).
      if (e is KeyDownEvent && _okHeld) _cancelOkHold();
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
      if (_okHeld) _cancelOkHold();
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
  /// Controls shown (spatial order, top → bottom: heart, button row,
  /// scrubber): row ↑ → heart, row ↓ → scrubber, heart ↓ → row,
  /// scrubber ↑ → row; the outer edges (heart ↑, scrubber ↓) stop.
  KeyEventResult _onVertical(AppState app, LogicalKeyboardKey key, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.handled;
    // A direction key cancels a held OK (the like gesture).
    if (_okHeld) _cancelOkHold();
    if (_shown) {
      if (e is KeyDownEvent) {
        final up = key == LogicalKeyboardKey.arrowUp;
        switch (_zone) {
          case _Zone.row:
            _setZone(up ? _Zone.heart : _Zone.scrubber);
          case _Zone.heart:
            if (!up) _setZone(_Zone.row);
          case _Zone.scrubber:
            if (up) _setZone(_Zone.row);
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
  /// Any state: a hold reaching [tvLikeGate] (800 ms) starts the like
  /// gesture — the NpLikeOverlay fades in with the big heart tracing over
  /// [tvLikeHold] (2 s): liking clockwise, unliking counter-clockwise;
  /// completing while still held toggles like (see [_completeLike]).
  /// Hidden: short on a lyric pick seeks there; short otherwise toggles
  /// play/pause and reveals the controls; long OK no longer toggles playback.
  /// Shown: short (< [tvLongOk]) activates the focused control (button,
  /// heart; no-op on the scrubber).
  /// A release between [tvLongOk] and [tvLikeGate], during the trace, or
  /// after it completed does nothing.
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
        _overlayTimer?.cancel();
        _overlayTimer = null;
        _okTimer = Timer(tvLongOk, () {
          _okTimer = null;
          if (!_okHeld) return;
          _okLong = true;
        });
        if (_shown) _pokeIdle();
        final trackKey = _okTrackKey;
        _gateTimer = Timer(tvLikeGate, () {
          _gateTimer = null;
          if (!_okHeld || _likeDone) return;
          if (!mounted || !_open || trackKey != app.track.key) {
            _cancelOkHold();
            return;
          }
          _likeGatePassed = true;
          // Starting from a liked track = the unlike gesture: grey big heart.
          // A fresh gesture cancels any pending clear from a previous overlay.
          _unlikeClearTimer?.cancel();
          _unlikeClearTimer = null;
          _unlikeClear = false;
          _unlikeGesture = app.isLiked;
          if (_sel != null) _setSel(null);
          _overlayCtrl.forward(from: 0);
          _likeFill.forward(from: 0);
          _fillTimer = Timer(tvLikeHold, () {
            _fillTimer = null;
            if (!_okHeld || !_likeGatePassed || _likeDone) return;
            if (!mounted || !_open || trackKey != app.track.key) {
              _cancelOkHold();
              return;
            }
            _completeLike(app);
          });
        });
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
      if (gatePassed) {
        // The gesture ran: a release before completion cancels the overlay
        // and the trace; after completion the overlay keeps its hold timer.
        if (!done) {
          _cancelLikeFill();
          _dismissOverlay();
        }
        _pokeIdle();
        return KeyEventResult.handled;
      }
      // Only a genuinely short press acts; a release past [tvLongOk] but
      // before the gate does nothing.
      if (!long) {
        if (!_shown) {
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
        } else if (_zone == _Zone.heart) {
          _toggleLike(app);
        } else if (_zone == _Zone.row) {
          _activateFocused(app);
        }
      }
      _pokeIdle();
      return KeyEventResult.handled;
    }
    return KeyEventResult.handled;
  }

  /// Gate passed and the trace reached 1.0 with OK still held: toggle like
  /// (burst when liking), reset the trace and hold the overlay (solid heart
  /// + burst) for [tvLikeOverlayHold] before it fades out. The following key
  /// -up does not activate the focused control ([_likeDone] gates it).
  void _completeLike(AppState app) {
    _likeDone = true;
    final wasLiked = app.isLiked;
    app.toggleLike();
    _likeFill.stop();
    _likeFill.value = 0;
    if (!wasLiked) _burst.forward(from: 0);
    _overlayTimer?.cancel();
    _overlayTimer = Timer(tvLikeOverlayHold, () {
      _overlayTimer = null;
      if (mounted) _dismissOverlay();
    });
    _pokeIdle();
  }

  /// Activates the focused button of the row (short OK while shown).
  void _activateFocused(AppState app) {
    final id = _focusedControl;
    if (id == null || id == 'scrubber' || id == 'heart') return;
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
    _posTrackCover = t.cover;
    final uiLang = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
    final wasOpen = _open;
    _open = app.npOpen;
    if (_open && !wasOpen) {
      _sel = null;
      _zone = _Zone.row;
      _focusId = 'tv-np-play';
      _focusFallback = _playButtonIndex;
    }
    if (!_open) {
      _sel = null;
      _coversWarmed = false;
    }
    if (_open) _warmUpcomingCovers(context, app);
    if (_trackKey != t.key) {
      _trackKey = t.key;
      _coversWarmed = false;
      _warmUpcomingCovers(context, app);
      _sel = null;
      _cancelPickTimer();
      _singing = app.lyricIndex;
      _anchor = app.lyricAnchorIndex;
      // A track change mid-hold cancels the like gesture (never like the
      // next track).
      if (_okHeld && _okTrackKey != null && _okTrackKey != t.key) {
        _cancelOkHold();
      }
    }
    final lines = app.lyricLines;
    if (!identical(lines, _lines)) {
      _lines = lines;
      _sel = null;
      _cancelPickTimer();
    }
    // Keep the position caches in sync with what this build actually shows:
    // lyrics can arrive while the position is unchanged (anchor stays -1),
    // and a later seek back to before the first line must still rebuild.
    _singing = app.lyricIndex;
    _anchor = app.lyricAnchorIndex;
    // Keep the row focus on a button that exists (译 appears with
    // translations); the id is kept across list changes.
    _syncFocus(app);
    if (!_open &&
        (_shown ||
            tvControlsVisible.value ||
            _okHeld ||
            _overlayCtrl.value > 0 ||
            _likeFill.value > 0)) {
      // The host keeps the page mounted while it slides away; drop the
      // controls and any like gesture so the next open starts clean.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _open) return;
        if (_shown || tvControlsVisible.value) _setShown(false);
        if (_okHeld || _overlayCtrl.value > 0 || _likeFill.value > 0) {
          _cancelOkHold();
        }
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
    return Focus(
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
              // Background: the cover sampled at 96 px, box-blurred and
              // tone-mapped (no live blur, no gradient wash), with a subtle
              // bottom vignette so the progress line and lyrics stay legible.
              Positioned.fill(
                child: RepaintBoundary(
                  child: NpBackdrop(
                    key: const ValueKey('tv-np-backdrop'),
                    coverId: t.cover,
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
                shown: shown,
                focused: shown && _zone == _Zone.scrubber,
              ),
              // Like gesture overlay: dim scrim + circular frosted lens +
              // big floating heart (NpLikeOverlay), above everything. Built
              // only while it is fading in / shown / fading out, so the page
              // is idle at rest.
              AnimatedBuilder(
                animation: Listenable.merge([_overlayCtrl, _likeFill, _burst]),
                builder: (context, _) {
                  final appear = _overlayCtrl.value;
                  if (appear <= 0) return const SizedBox.shrink();
                  return NpLikeOverlay(
                    key: const ValueKey('tv-np-like-overlay'),
                    appear: appear,
                    progress: _likeFill.value,
                    // Current liked state before the toggle: false = liking
                    // (clockwise trace), true = unliking (counter-clockwise).
                    liked: app.isLiked,
                    burst: _burst.value >= 1.0 ? 0.0 : _burst.value,
                    // Unlike gesture: neutral grey heart + grey resting
                    // outline held after the cancel lands.
                    grey: _unlikeGesture,
                  );
                },
              ),
            ],
          );
        },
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
      // Title text box: the column minus the gap and the heart on its
      // right (the title starts flush with the cover's left edge).
      final textW = l.columnW - l.heartSize - l.titleSize * 0.35;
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

  /// Cover double-buffer warm-up: decodes the next two queue covers into the
  /// image cache at exactly the size Now Playing draws them, using the same
  /// provider key as `Cover` (ResizeImage of the variant-picked
  /// coverImage(id, px) at logical side × dpr, where the side is the slot for
  /// THAT track's own title line count — a long title shrinks the slot).
  /// Runs once per open and once after each track change, so a prefetched
  /// cover is already in the cache (decoded, synchronously available) when
  /// the user skips to it; NpCoverArt's outgoing-under / incoming-fade
  /// double buffer then shows it on the first frame and fades only the
  /// previous artwork out. Nothing is pinned: the ImageCache LRU keeps the
  /// most recent images and only two are warmed.
  void _warmUpcomingCovers(BuildContext context, AppState app) {
    if (_coversWarmed) return;
    final sz = MediaQuery.maybeSizeOf(context);
    if (sz == null) return;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final up = app.upNext;
    if (up.isEmpty) return;
    _coversWarmed = true;
    final seen = <String>{app.track.cover};
    var n = 0;
    for (final t in up) {
      if (n >= 2) break;
      if (t.cover.isEmpty || !seen.add(t.cover)) continue;
      n++;
      final lines = _titleLines(context, t.title, sz.width, sz.height);
      final side = _layoutFor(sz.width, sz.height, titleLines: lines).slotSize;
      final px = (side * dpr).ceil();
      final provider = ResizeImage.resizeIfNeeded(
        px,
        null,
        coverImage(t.cover, px: px),
      );
      precacheImage(provider, context).catchError((_) {});
    }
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
    final rest = _layoutFor(w, h, titleLines: lines);
    final shownLayout = _layoutFor(
      w,
      h,
      sBox: tvControlsShownScale,
      sContent: tvControlsShownScale,
      titleLines: lines,
    );
    // The lyric viewport spans the right half of the screen to the right
    // edge: its text (padded [_lyricPadL] inside the view) starts at
    // max(47 % of the width, cover right edge + 98) and ends
    // (w * 0.065).clamp(52, 80) px from the right edge. It never overlaps
    // the artwork column, and it never moves when the controls appear.
    final lyricLeft =
        math.max(w * 0.47, rest.edgeX + rest.slotSize + 98.0) - _lyricPadL;
    final lyricRight = (w * 0.065).clamp(52.0, 80.0).toDouble();
    // Target cover scale: 1.0 at rest (playing, no controls), 0.95 while the
    // controls are shown and playing, 0.91 while paused — whether or not the
    // controls are shown, so a long-press pause at rest still shrinks the
    // cover and a long-press play grows it back. NpCoverArt animates to it
    // from the centre (300 ms decelerate).
    final coverScale = app.playing
        ? (showControls ? tvControlsShownScale : 1.0)
        : tvControlsPausedScale;
    // One blend parameter (scale → k) drives the title / heart / column
    // geometry with the same three levels as the cover:
    //   0 = playing, controls hidden          → title / heart 1.0
    //   1 = controls shown + playing          → 0.95 (layout calibrated here)
    //   2 = paused (controls shown or not)    → 0.91 (a touch smaller)
    // The button slot and the lyrics never move.
    final target = app.playing ? (showControls ? 1.0 : 0.0) : 2.0;
    return Stack(
      fit: StackFit.expand,
      children: [
        TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: target, end: target),
          duration: motionMs(300),
          curve: const _ArtworkDecelCurve(),
          builder: (context, k, _) {
            final double sBox;
            final double sContent;
            if (k <= 1.0) {
              final s = 1.0 + (tvControlsShownScale - 1.0) * k;
              sBox = s;
              sContent = s;
            } else {
              // Paused: the whole column (cover, title, heart) shrinks to
              // 0.91 together so the title stays flush with the cover; the
              // control boxes are laid out from the fixed shown box below.
              sBox =
                  tvControlsShownScale +
                  (tvControlsPausedScale - tvControlsShownScale) * (k - 1.0);
              sContent = sBox;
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
                // Fixed artwork slot: the cover is centred in it and scales
                // about its centre, so the centre never moves.
                Positioned(
                  left: l.edgeX,
                  top: l.lyricsTop,
                  width: l.slotSize,
                  height: l.slotSize,
                  child: RepaintBoundary(
                    child: NpCoverArt(
                      coverId: t.cover,
                      size: l.slotSize,
                      scale: coverScale,
                      radiusFactor: 0.04,
                    ),
                  ),
                ),
                // Word-sync (TTML) tag: a small glass pill floating on the
                // artwork's bottom-right corner, only when this song's lyrics
                // really carry per-word timing. Positioned relative to the
                // SCALED cover: the slot is the layout box, the artwork
                // shrinks about its centre to sContent (same blend as the
                // cover's own 300 ms scale), so the tag tracks the visible
                // corner while the controls show / pause (0.95 / 0.91).
                if (app.hasWordSyncLyrics) _ttmlTagOnCover(w, h, l, sContent),
                // Title / artist / band indicator / heart: the whole row
                // scales and shifts with the cover.
                Positioned(
                  left: l.columnLeft,
                  top: l.titleTop,
                  width: l.columnW,
                  child: RepaintBoundary(child: _titleRow(context, app, t, l)),
                ),
              ],
            );
          },
        ),
        // Permanent button-row slot at the controls-shown geometry (shared by
        // playing and paused): the row stays mounted so its layout never
        // jumps; NpChromeFade fades it in / out and ignores pointers while
        // hidden.
        Positioned(
          left: shownLayout.columnLeft,
          top: shownLayout.rowTop,
          width: shownLayout.columnW,
          height: shownLayout.rowHeight,
          child: RepaintBoundary(
            child: NpChromeFade(
              visible: showControls,
              child: _controlsRow(context, app, shownLayout),
            ),
          ),
        ),
        // Lyric viewport: the full height of the right half; at rest the
        // singing line's block starts half a line height below the cover top
        // (topInset = rest.lyricsTop; NpLyricsView adds the half line). Fixed
        // — the lyrics never move or scale.
        Positioned(
          left: lyricLeft,
          right: lyricRight,
          top: 0,
          bottom: 0,
          child: RepaintBoundary(
            child: _rightColumn(
              context,
              app,
              t,
              uiLang,
              showControls,
              rest.lyricsTop,
            ),
          ),
        ),
      ],
    );
  }

  /// The TTML tag floating on the artwork's bottom-right corner at cover
  /// scale [s]: the cover is centred in its slot and scaled about the centre
  /// (see [NpCoverArt]), so the visible corner is at centre + half × s; the
  /// tag's margin is a fraction of the visible cover side so it keeps the
  /// same relative inset at every scale.
  Widget _ttmlTagOnCover(double w, double h, _NpLayout l, double s) {
    final side = l.slotSize * s;
    final cx = l.edgeX + l.slotSize / 2;
    final cy = l.lyricsTop + l.slotSize / 2;
    final right = cx + side / 2;
    final bottom = cy + side / 2;
    final tagH = NpTtmlTag.heightFor(side);
    final margin = side * NpTtmlTag.coverMarginFactor;
    return Positioned(
      right: (w - right + margin).clamp(0.0, double.infinity),
      bottom: (h - bottom + margin).clamp(0.0, double.infinity),
      child: CoverTone(
        coverId: _posTrackCover,
        builder: (context, p) => NpTtmlTag(
          key: const ValueKey('tv-np-ttml'),
          height: tagH,
          luminance: p.dominant.computeLuminance(),
        ),
      ),
    );
  }

  /// Title row: the title, the artist with the now-playing band indicator
  /// beside it, and the like heart flush with the column's right edge and
  /// centred on the title line. Title and artist start flush with the cover's
  /// left edge, and the whole row scales with the cover.
  Widget _titleRow(BuildContext context, AppState app, Track t, _NpLayout l) {
    final titleSize = l.titleSize;
    final artistSize = l.artistSize;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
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
                Row(
                  children: [
                    Flexible(
                      child: _tx(
                        t.artist,
                        artistSize,
                        w: w600,
                        c: wa(0.72),
                        lines: 1,
                      ),
                    ),
                    SizedBox(width: artistSize * 0.42),
                    NpBandIndicator(
                      key: const ValueKey('tv-np-band'),
                      playing: app.playing,
                      size: artistSize * 0.8,
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        SizedBox(width: titleSize * 0.35),
        Padding(
          padding: EdgeInsets.only(top: l.heartTop),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              AnimatedBuilder(
                animation: Listenable.merge([
                  _likeFill,
                  _burst,
                  _overlayCtrl,
                  _heartFocus,
                ]),
                builder: (context, _) {
                  final burst = _burst.value;
                  final v = _likeFill.value;
                  final overlay = _overlayCtrl.value.clamp(0.0, 1.0);
                  final focus = _heartFocus.value.clamp(0.0, 1.0);
                  return Opacity(
                    // The long-press like overlay carries the big heart: the
                    // small heart (and its focus block) hide while it shows.
                    opacity: 1.0 - overlay,
                    child: SizedBox(
                      width: l.heartSize,
                      height: l.heartSize,
                      child: Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.center,
                        children: [
                          NpHeart(
                            key: const ValueKey('tv-np-heart'),
                            size: l.heartSize,
                            liked: app.isLiked,
                            // Raw 0 → 1 rising gesture progress; the painter
                            // handles liking (the outline fills in) vs unliking
                            // (the solid drains out). Back to 0 once the toggle
                            // lands. The trace is drawn on the big overlay heart.
                            trace: v <= 0 ? 0.0 : v,
                            burst: burst >= 1.0 ? 0.0 : burst,
                            clockwise: !app.isLiked,
                            onTap: () {
                              _toggleLike(app);
                              _pokeIdle();
                            },
                          ),
                          // HeartZone focus: a rounded-rectangle block around the
                          // small heart (accent thin border + light tint), the
                          // same focus language as the rail / tabs highlight. No
                          // block when unfocused.
                          if (focus > 0)
                            Positioned(
                              left: -_heartFocusPad,
                              right: -_heartFocusPad,
                              top: -_heartFocusPad,
                              bottom: -_heartFocusPad,
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  key: const ValueKey('tv-np-heart-focus'),
                                  decoration: BoxDecoration(
                                    color: accent.withValues(
                                      alpha: 0.16 * focus,
                                    ),
                                    borderRadius: BorderRadius.circular(
                                      _heartFocusRadius,
                                    ),
                                    border: Border.all(
                                      color: accent.withValues(
                                        alpha: 0.95 * focus,
                                      ),
                                      width: 2,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Right half: the lyric viewport (NpLyricsView), or a quiet mark while
  /// the song has no lyrics (instrumental / MV) or the lyrics are still
  /// loading.
  Widget _rightColumn(
    BuildContext context,
    AppState app,
    Track t,
    String uiLang,
    bool controlsShown,
    double topInset,
  ) {
    if (app.hasLyrics) {
      final lines = app.lyricLines;
      // Translation on → original lines with the translation beneath; off →
      // the original lines only.
      final mode = _translationOn(app, lines, uiLang)
          ? LyricMode.both
          : LyricMode.original;
      final totalMs = (app.playbackDuration * 1000).round();
      return NpLyricsView(
        key: const ValueKey('tv-np-lyrics'),
        rows: [
          for (var i = 0; i < lines.length; i++)
            NpLyricRow(
              main: _mainText(lines[i], mode),
              sub: _subText(lines[i], mode),
              startMs: lines[i].start,
              // The sung cue ends at the next line's start or at its blank
              // cue; the last line ends at the track end (when known).
              endMs:
                  lines[i].clearAt ??
                  (i + 1 < lines.length && lines[i + 1].start > lines[i].start
                      ? lines[i + 1].start
                      : (i == lines.length - 1 && totalMs > lines[i].start
                            ? totalMs
                            : null)),
              clearAt: lines[i].clearAt,
              words: [
                for (final w in lines[i].words)
                  NpLyricWord(w.start, w.end, w.text),
              ],
              // Word timing belongs to the original text; the translation
              // row (mode trans) has no word timing.
              original: mode == LyricMode.trans && lines[i].trans.isNotEmpty
                  ? lines[i].text
                  : null,
            ),
        ],
        singing: app.lyricIndex,
        anchor: app.lyricAnchorIndex,
        picked: _sel,
        controlsShown: controlsShown,
        blurSigmaFactor: tvLyricBlurFactor,
        topInset: topInset,
        // Karaoke fill follows playback position (AppState.pos).
      );
    }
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

  /// The persistent progress line at the bottom edge (NpProgressLine). At
  /// rest it is a thin edge-to-edge line. With the controls shown it gains
  /// elapsed / remaining (U+2212) labels 16 px from the screen edges, 6 px
  /// above the line, and accepts pointer seek / drag; while focused (the
  /// scrubber zone) it grows into a lifted capsule with a thumb at the
  /// playhead and brighter labels.
  Widget _progressLine(
    AppState app, {
    required bool shown,
    required bool focused,
  }) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      // Own repaint layer: the position ticks ~10×/s while playing and must
      // not repaint the backdrop / artwork / lyrics with it.
      child: RepaintBoundary(
        child: ValueListenableBuilder<double>(
          valueListenable: app.pos,
          builder: (context, _, _) {
            final total = app.playbackDuration;
            final elapsed = app.position.clamp(0.0, total);
            final remaining = math.max(0.0, total - elapsed);
            final f = app.progress.clamp(0.0, 1.0).toDouble();
            return NpProgressLine(
              key: const ValueKey('tv-np-progress'),
              progress: f,
              elapsedLabel: _fmtTime(elapsed),
              remainingLabel: '−${_fmtTime(remaining)}',
              shown: shown,
              focused: focused,
              onSeekPreview: (_) => _pokeIdle(),
              onSeekFraction: (frac) {
                _pokeIdle();
                app.seek(frac.clamp(0.0, 1.0));
              },
            );
          },
        ),
      ),
    );
  }

  /// Apple Music–style rounded-square transport buttons (NpControlButton),
  /// centred in the left column under the track info — no tray, no mask, no
  /// overlay progress bar. Focused = solid white with a dark glyph and a
  /// 1.07 scale-up; unfocused = translucent white with a white glyph.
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

    // The keyed wrapper carries the button's id and its unscaled layout box
    // (the focused button scales up past it by 1.07 without moving the row).
    Widget button(String id, double size, Widget child) =>
        SizedBox(key: ValueKey(id), width: size, height: size, child: child);

    Widget buttonFor(String id) => switch (id) {
      'tv-np-mode' => button(
        id,
        l.btnW,
        NpControlButton(
          icon: mode.icon,
          size: l.btnW,
          focused: focusedId == id,
          active: app.shuffle,
          onTap: () => tap(() {
            _cycleMode(app);
            showToast(_playMode(app, l10n).tip);
          }),
        ),
      ),
      'tv-np-prev' => button(
        id,
        l.btnW,
        NpControlButton(
          icon: 'previous',
          size: l.btnW,
          focused: focusedId == id,
          onTap: () => tap(() => app.prev(restart: false)),
        ),
      ),
      'tv-np-play' => button(
        id,
        l.playW,
        NpControlButton(
          icon: app.playing ? 'pause' : 'play',
          size: l.playW,
          focused: focusedId == id,
          primary: true,
          onTap: () => tap(app.togglePlay),
        ),
      ),
      'tv-np-next' => button(
        id,
        l.btnW,
        NpControlButton(
          icon: 'next',
          size: l.btnW,
          focused: focusedId == id,
          onTap: () => tap(app.next),
        ),
      ),
      'tv-np-trans' => button(
        id,
        l.btnW,
        NpControlButton(
          icon: '',
          label: '译',
          size: l.btnW,
          focused: focusedId == id,
          active: transOn,
          onTap: () => tap(() => _toggleTranslation(app)),
        ),
      ),
      'tv-np-queue' => button(
        id,
        l.btnW,
        NpControlButton(
          icon: 'queue',
          size: l.btnW,
          focused: focusedId == id,
          onTap: () => tap(() => widget.onShowQueue?.call()),
        ),
      ),
      _ => const SizedBox.shrink(),
    };

    // The row spans exactly the artwork column at the controls-shown scale:
    // its left and right edges line up with the cover's edges (the strongest
    // alignment cue). Six buttons fill the width with tight 0.16× gaps; fewer
    // are spaced evenly.
    return SizedBox(
      width: l.columnW,
      height: l.rowHeight,
      child: Row(
        key: const ValueKey('tv-np-controls'),
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [for (final id in ids) buttonFor(id)],
      ),
    );
  }
}

/// Layout of the Now Playing page for two blend values:
/// - [sBox]: the geometry of the left column (its horizontal inset, width,
///   title row position and the permanent button-row slot). It is 1.0 at
///   rest and [tvControlsShownScale] while the controls are shown — the same
///   for paused and playing, so the boxes never move between those two.
/// - [sContent]: the scale of the title, artist and heart. 1.0 at rest
///   (largest cover), [tvControlsShownScale] while the controls are shown
///   and playing, [tvControlsPausedScale] while shown and paused (a touch
///   smaller — the pause change is gentle and perceptible).
/// The cover (NpCoverArt) is drawn in a fixed slot anchored at the lyric
/// baseline and scales about the slot's centre on its own (same curve and
/// duration). The lyric viewport is fixed — it never moves or scales.
class _NpLayout {
  const _NpLayout({
    required this.edgeX,
    required this.lyricsTop,
    required this.slotSize,
    required this.columnLeft,
    required this.columnW,
    required this.titleTop,
    required this.rowTop,
    required this.rowHeight,
    required this.gap,
    required this.titleSize,
    required this.artistSize,
    required this.heartSize,
    required this.heartTop,
    required this.btnW,
    required this.playW,
  });

  final double edgeX;
  final double lyricsTop;

  /// Side of the fixed cover slot at rest (= the artwork column width).
  final double slotSize;

  /// Left edge / width of the title row and the button-row slot.
  final double columnLeft;
  final double columnW;

  /// Top of the title row (under the cover at the shown geometry).
  final double titleTop;

  /// Fixed position / height of the permanent button-row slot.
  final double rowTop;
  final double rowHeight;

  final double gap;
  final double titleSize;
  final double artistSize;
  final double heartSize;
  final double heartTop;
  final double btnW;
  final double playW;
}

/// Height of the progress-line block at the bottom when the controls are
/// shown: the 15 px time labels (height 1.25) + 6 px gap + 18 px line box.
const double _progressBlockHeight = 15 * 1.25 + 6 + 18;

/// Horizontal text padding inside the lyric viewport (mirrors
/// `NpLyricsView._padL`): the viewport box starts this much left of the text
/// ink so the ink lines up with the reference at ~47 % of the width.
const double _lyricPadL = 14.0;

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
  const _RowMetrics({required this.btnW, required this.playW});

  final double btnW;
  final double playW;

  double get height => playW;
}

/// 5 regular (1×) + play (1.15×) + 5 gaps (0.16×) = 6.95 units.
const double _rowUnits = 6.95;

_RowMetrics _rowMetrics(double columnW) {
  final unit = columnW / _rowUnits;
  return _RowMetrics(btnW: unit, playW: unit * 1.15);
}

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
  // The heart reads from 3 m: a little larger than the title's text height,
  // centred on the title line, flush with the column's right edge.
  final heartSize = titleSize * 1.15;
  final heartTop = math.max(0.0, titleSize * 1.14 / 2 - heartSize / 2);
  return _NpLayout(
    edgeX: edgeX,
    lyricsTop: lyricsTop,
    slotSize: slotSize,
    columnLeft: columnLeft,
    columnW: columnW,
    titleTop: titleTop,
    rowTop: rowTop,
    rowHeight: row.height,
    gap: gap,
    titleSize: titleSize,
    artistSize: artistSize,
    heartSize: heartSize,
    heartTop: heartTop,
    btnW: row.btnW,
    playW: row.playW,
  );
}

// ───────────── Pieces ─────────────

/// Type and row metrics of the legacy lyric window (golden-ratio sizes,
/// Apple Music feel): big : small : sub ≈ 1 : 1/1.5 : 1/2.25, one row of
/// 1.87 × big so the five rows fit the screen. The cover slot's top (the
/// "lyric baseline") and the horizontal margin are still derived from it so
/// the artwork stays where the composition was calibrated; the rows themselves
/// are laid out by NpLyricsView.
({double big, double small, double sub, double slot}) _lyricMetrics(double h) {
  final big = (h * 0.072).clamp(38.0, 60.0).toDouble();
  final small = big / 1.5;
  return (big: big, small: small, sub: small / 1.5, slot: big * 1.87);
}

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
/// choice made with the Translate button for THIS track wins; otherwise the
/// default, resolved afresh for every track: ON only for Japanese / Korean
/// lyrics, OFF for everything else (Chinese incl. Cantonese, English, other).
/// Nothing is saved across tracks.
bool _translationOn(AppState app, List<LyricLine> lines, String uiLang) =>
    app.lyricTranslationForTrack ??
    AppState.defaultLyricTranslationFor(lines, uiLang);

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

String _fmtTime(double s) {
  final t = s.isFinite && s > 0 ? s.round() : 0;
  final m = t ~/ 60;
  final sec = (t % 60).toString().padLeft(2, '0');
  return '$m:$sec';
}

/// 1 − (1 − t)^2.4 — am_atv's artwork decelerate curve
/// (DecelerateInterpolator(1.2)); matches NpCoverArt's scale curve so the
/// title row and the cover move together.
class _ArtworkDecelCurve extends Curve {
  const _ArtworkDecelCurve();

  @override
  double transformInternal(double t) => 1.0 - math.pow(1.0 - t, 2.4);
}

/// Small glass tag floating on the artwork's bottom-right corner when the
/// current song's lyrics have per-word timing (YRC / TTML / enhanced LRC).
/// White-grey pill that follows the app's rounded, translucent focus/label
/// language. Its size follows the visible cover side so the relative
/// position stays right while the cover scales (1.0 / 0.95 / 0.91).
class NpTtmlTag extends StatelessWidget {
  const NpTtmlTag({super.key, this.height = 16, this.luminance});

  /// Reference height at the full (rest) cover size.
  static const double baseHeight = 16;

  /// Inset from the artwork's bottom-right corner as a fraction of the
  /// visible cover side.
  static const double coverMarginFactor = 0.045;

  /// Tag height for a visible cover side (clamped to a readable 13–16 px).
  static double heightFor(double coverSide) =>
      (baseHeight * coverSide / 267.0).clamp(13.0, baseHeight).toDouble();

  final double height;

  /// Relative luminance (0..1) of the cover under the tag, or null when
  /// unknown (the neutral dark glass look is used).
  final double? luminance;

  /// Tag colours for a cover background luminance: a glass pill that stays
  /// legible on both light and dark artwork without shouting — dark artwork →
  /// light glass + bright text; light artwork → dark ink-wash glass + dark
  /// text (still translucent, so the artwork shows through).
  static ({Color fill, Color border, Color text}) colorsFor(double? lum) {
    if (lum == null) {
      return (
        fill: const Color.fromRGBO(255, 255, 255, 0.16),
        border: const Color.fromRGBO(255, 255, 255, 0.36),
        text: const Color.fromRGBO(255, 255, 255, 0.92),
      );
    }
    // Light artwork: dark smoked glass with dark text.
    if (lum >= 0.55) {
      return (
        fill: const Color.fromRGBO(16, 16, 20, 0.34),
        border: const Color.fromRGBO(16, 16, 20, 0.50),
        text: const Color.fromRGBO(18, 18, 22, 0.92),
      );
    }
    // Dark artwork: brighter frosted glass with near-white text.
    return (
      fill: const Color.fromRGBO(255, 255, 255, 0.24),
      border: const Color.fromRGBO(255, 255, 255, 0.52),
      text: const Color.fromRGBO(255, 255, 255, 0.97),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = colorsFor(luminance);
    return Container(
      height: height,
      padding: EdgeInsets.symmetric(horizontal: height * 0.42),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.fill,
        borderRadius: BorderRadius.circular(height * 0.34),
        border: Border.all(color: c.border, width: 1),
      ),
      child: Text(
        'TTML',
        style: ts(
          height * 0.62,
          w: w800,
          c: c.text,
          f: F.wide,
          h: 1.0,
          ls: height * 0.06,
        ),
      ),
    );
  }
}
