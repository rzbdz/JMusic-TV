// Global TV remote input: D-pad navigation plus long-press media shortcuts.
//
// Android TV remotes send the D-pad as ordinary hardware keys (arrow keys and
// select/enter). Flutter's focus system already moves the focus on arrow keys
// and activates the focused control on OK, so short presses need no code here.
// This file adds the long-press layer on top:
//
//   hold left / right   previous / next track
//   hold OK             play / pause
//
// The handler is registered as an early key event handler on the app's
// [FocusManager], so it runs before page-level key handlers. It only consumes
// a key once the long press has fired (its repeats and key-up), so a short
// press keeps behaving exactly like a normal D-pad press:
//
//  * Left / right: the initial key-down is passed through (focus moves, or a
//    focused control such as the Now Playing scrubber uses it). While the key
//    stays down the repeats are swallowed; holding past [TvInput.longPress]
//    fires previous/next once and puts the focus back where it started.
//  * OK: the press is held back until the key is released. Releasing before
//    the threshold replays the press through the focus tree (confirming the
//    focused control); holding it past [TvInput.longPress] toggles playback
//    instead. This keeps the long press from also activating the control.
//
// Everything is active only while [tvLayout] is on and does nothing while the
// focus is inside a text field, so typing and caret movement keep working.
//
// While the TV Now Playing page is open ([tvNowPlayingActive]) this handler
// steps aside for the D-pad: that page decodes the remote itself (at rest OK
// is play/pause + controls, LEFT/RIGHT skip tracks, UP/DOWN walk the lyrics;
// with the controls shown LEFT/RIGHT move between buttons — hold to skip —
// and UP/DOWN switch between the button row and the progress line, hold OK
// to like), so the global long-press state machine must not consume or
// replay keys.
//
// The remote MENU / INFO key on Now Playing is handled here instead (the
// page's own key handler does not see it in every focus state): its key-down
// and key-up are consumed and [onNpMenu] runs — the host toggles the
// single-track detail panel floating over Now Playing (track info plus
// trackMenu actions such as Go to Album / Go to Artist). Everywhere else
// MENU / INFO passes through untouched (the debug overlay toggles debug on
// INFO / double / long MENU).

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'tv.dart';
import 'tv/tv_now_playing.dart' show tvNowPlayingActive;

/// Duration a D-pad key must be held down to count as a long press.
const Duration tvLongPressDuration = Duration(milliseconds: 550);

/// Creates the timer that fires a long press; injectable for tests.
typedef TvTimerFactory = Timer Function(Duration, void Function());

Timer _realTimer(Duration duration, void Function() callback) =>
    Timer(duration, callback);

enum _TvKeyKind { previous, next, ok }

/// Long-press state machine for the TV remote's D-pad.
///
/// Feed every key event from [FocusManager] into [handleKeyEvent]; the result
/// tells the focus manager whether the event was consumed. See the file
/// comment for the key map.
class TvInput {
  TvInput({
    required this.onPrev,
    required this.onNext,
    required this.onTogglePlay,
    bool Function()? isActive,
    bool Function()? isTyping,
    bool Function()? isBypassed,
    this.onNpMenu,
    this.longPress = tvLongPressDuration,
    TvTimerFactory? timerFactory,
  }) : _isActive = isActive ?? _defaultActive,
       _isTyping = isTyping ?? tvInputTypingFocus,
       _isBypassed = isBypassed ?? _defaultBypassed,
       _timerFactory = timerFactory ?? _realTimer;

  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onTogglePlay;

  /// Remote MENU / INFO pressed while the TV Now Playing page is open (it
  /// steps into the bypassed state): the host toggles the single-track detail
  /// panel over Now Playing (opens it, or closes it when already open).
  final VoidCallback? onNpMenu;

  /// Whether the event is the remote MENU or INFO key.
  static bool isMenuKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.contextMenu || key == LogicalKeyboardKey.info;
  final Duration longPress;
  final bool Function() _isActive;
  final bool Function() _isTyping;

  /// When true every D-pad key is passed through untouched and any pending
  /// press is dropped: the TV Now Playing page handles the remote on its own.
  /// MENU / INFO is still consumed here and forwarded to [_onNpMenu].
  final bool Function() _isBypassed;
  final TvTimerFactory _timerFactory;

  static bool _defaultActive() => tvLayout;

  static bool _defaultBypassed() => tvLayout && tvNowPlayingActive;

  bool _attached = false;

  /// Whether this handler is currently listening to key events.
  bool get attached => _attached;

  _TvKeyKind? _heldKind;
  LogicalKeyboardKey? _heldKey;
  bool _longFired = false;
  Timer? _timer;
  FocusNode? _focusBefore;

  /// Starts listening to key events before the focus tree.
  void attach() {
    if (_attached) return;
    _attached = true;
    FocusManager.instance.addEarlyKeyEventHandler(handleKeyEvent);
  }

  /// Stops listening and cancels a pending long press.
  void dispose() {
    if (!_attached) return;
    _attached = false;
    FocusManager.instance.removeEarlyKeyEventHandler(handleKeyEvent);
    _clear();
    if (identical(_installed, this)) _installed = null;
  }

  /// Handles one key event; returns whether it was consumed.
  KeyEventResult handleKeyEvent(KeyEvent event) {
    if (!_isActive()) {
      if (_heldKind != null) _clear();
      return KeyEventResult.ignored;
    }
    if (_isBypassed()) {
      if (_heldKind != null) _clear();
      // TV Now Playing: MENU / INFO toggles the track detail panel.
      // Consumed so it never reaches a focused Tap's context-menu action or
      // the debug overlay. Key-down fires once; repeats and the key-up are
      // swallowed without firing again.
      if (isMenuKey(event.logicalKey) && onNpMenu != null && !_isTyping()) {
        if (event is KeyDownEvent) onNpMenu!();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final kind = _kindOf(key);
    if (kind == null) return KeyEventResult.ignored;
    if (_isTyping()) {
      if (_heldKind != null) _clear();
      return KeyEventResult.ignored;
    }
    if (kind == _TvKeyKind.ok) return _handleOk(event, key);
    return _handleArrow(event, key, kind);
  }

  KeyEventResult _handleArrow(
    KeyEvent event,
    LogicalKeyboardKey key,
    _TvKeyKind kind,
  ) {
    if (event is KeyDownEvent) {
      if (_heldKind != null) _clear();
      _heldKind = kind;
      _heldKey = key;
      _longFired = false;
      _focusBefore = FocusManager.instance.primaryFocus;
      _arm(key);
      // Short press: let the focus tree move the focus / use the key as usual.
      return KeyEventResult.ignored;
    }
    if (_heldKey != key) return KeyEventResult.ignored;
    if (event is KeyRepeatEvent) {
      // No auto-repeat focus movement while the key is held.
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) {
      final fired = _longFired;
      _clear();
      return fired ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleOk(KeyEvent event, LogicalKeyboardKey key) {
    if (event is KeyDownEvent) {
      if (_heldKind != null) _clear();
      _heldKind = _TvKeyKind.ok;
      _heldKey = key;
      _longFired = false;
      _arm(key);
      // Decided on release: short press confirms, long press toggles playback.
      return KeyEventResult.handled;
    }
    if (_heldKey != key) return KeyEventResult.ignored;
    if (event is KeyRepeatEvent) return KeyEventResult.handled;
    if (event is KeyUpEvent) {
      final fired = _longFired;
      _clear();
      if (!fired) _replayShortPress(event);
      return KeyEventResult.handled;
    }
    return KeyEventResult.handled;
  }

  void _arm(LogicalKeyboardKey key) {
    _timer?.cancel();
    _timer = _timerFactory(longPress, () {
      _timer = null;
      if (_heldKey != key || _longFired) return;
      _longFired = true;
      _fire();
    });
  }

  void _fire() {
    switch (_heldKind) {
      case _TvKeyKind.previous:
        _restoreFocus();
        onPrev();
      case _TvKeyKind.next:
        _restoreFocus();
        onNext();
      case _TvKeyKind.ok:
        onTogglePlay();
      case null:
        break;
    }
  }

  /// Undoes the focus move the initial key-down of a held arrow caused.
  void _restoreFocus() {
    final before = _focusBefore;
    if (before == null || before is FocusScopeNode) return;
    if (before.context == null || !before.canRequestFocus) return;
    if (identical(before, FocusManager.instance.primaryFocus)) return;
    before.requestFocus();
  }

  /// Delivers a short OK press to the focus tree: the same leaf-to-root walk
  /// the focus manager does, once for the press and once for the release, so
  /// Shortcuts / Actions (Tap's ActivateIntent) and custom Focus.onKeyEvent
  /// handlers (e.g. a page that acts on key-up) all see the press.
  void _replayShortPress(KeyUpEvent up) {
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null) return;
    final down = KeyDownEvent(
      physicalKey: up.physicalKey,
      logicalKey: up.logicalKey,
      timeStamp: up.timeStamp,
    );
    _dispatchSynthetic(primary, down);
    _dispatchSynthetic(primary, up);
  }

  void _dispatchSynthetic(FocusNode primary, KeyEvent event) {
    for (final node in <FocusNode>[primary, ...primary.ancestors]) {
      final callback = node.onKeyEvent;
      if (callback == null) continue;
      if (callback(node, event) != KeyEventResult.ignored) return;
    }
  }

  void _clear() {
    _timer?.cancel();
    _timer = null;
    _heldKind = null;
    _heldKey = null;
    _longFired = false;
    _focusBefore = null;
  }

  static _TvKeyKind? _kindOf(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.arrowLeft) return _TvKeyKind.previous;
    if (key == LogicalKeyboardKey.arrowRight) return _TvKeyKind.next;
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.gameButtonA) {
      return _TvKeyKind.ok;
    }
    return null;
  }
}

/// True when the focus is inside a text field (the user is typing).
bool tvInputTypingFocus() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  return context.widget is EditableText ||
      context.findAncestorWidgetOfExactType<EditableText>() != null;
}

TvInput? _installed;

/// Whether the global TV remote handler is installed.
bool get tvInputInstalled => _installed != null;

/// Installs the global TV remote handler, replacing any previous installation.
///
/// [isActive] defaults to [tvLayout]; [isTyping] defaults to
/// [tvInputTypingFocus]. Call [uninstallTvInput] (or [TvInput.dispose]) to
/// remove it.
TvInput installTvInput({
  required VoidCallback onPrev,
  required VoidCallback onNext,
  required VoidCallback onTogglePlay,
  bool Function()? isActive,
  bool Function()? isTyping,
  bool Function()? isBypassed,
  VoidCallback? onNpMenu,
  Duration longPress = tvLongPressDuration,
  TvTimerFactory? timerFactory,
}) {
  _installed?.dispose();
  final input = TvInput(
    onPrev: onPrev,
    onNext: onNext,
    onTogglePlay: onTogglePlay,
    isActive: isActive,
    isTyping: isTyping,
    isBypassed: isBypassed,
    onNpMenu: onNpMenu,
    longPress: longPress,
    timerFactory: timerFactory,
  );
  _installed = input;
  input.attach();
  return input;
}

/// Removes the handler installed by [installTvInput], if any.
void uninstallTvInput() {
  _installed?.dispose();
  _installed = null;
}
