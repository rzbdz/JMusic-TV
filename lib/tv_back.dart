// TV Back: the home-root rule opens Now Playing with a 1 s 「再按退出」 toast
// window, and the testable core of the app's Back handler.
//
// `main.dart handleBack()` closes overlays first and then feeds the Back press
// to [TvBackController], which runs the state machine:
//
//   1. exit window open → exit the app (a second Back inside the 1 s);
//   2. Now Playing open → hide the controls / drop a lyric pick, else close
//      Now Playing (back to the page it came from);
//   3. page stack → pop one page;
//   4. TV home root with a queue → open Now Playing + show the toast for 1 s;
//   5. otherwise → leave the app.
//
// The controller is a plain class so it can be unit tested without mounting
// the app.

import 'dart:async';

import 'package:flutter/foundation.dart' show VoidCallback;

import 'ui/misc.dart' show hideToast, showToast;

/// How long the 「再按返回退出」 toast stays up: a second Back inside this
/// window exits the app; after it the toast is gone and Now Playing is normal.
const Duration tvExitToastDuration = Duration(seconds: 1);

/// The toast text for the UI language code: zh 「再按返回退出」, ja
/// 「もう一度戻るで終了」, otherwise `Press back again to exit`.
String tvExitToastText(String lang) => switch (lang) {
  'ja' => 'もう一度戻るで終了',
  'zh' => '再按返回退出',
  _ => 'Press back again to exit',
};

enum TvBackAction {
  /// An overlay (or the Now Playing controls / lyric pick) consumed Back.
  consumed,

  /// Back at the home root opened Now Playing and armed the 1 s exit window.
  exitArmed,

  /// The exit window was open: leave the app (Android backgrounds the task).
  exitApp,

  /// Now Playing was closed.
  closedNowPlaying,

  /// The page stack popped one page.
  poppedPage,

  /// Already at the root: leave the app.
  background,
}

class TvBackController {
  TvBackController({
    required this.closeOverlays,
    required this.isNpOpen,
    required this.openNowPlaying,
    required this.closeNowPlaying,
    required this.hideNpControls,
    required this.canBack,
    required this.back,
    required this.isTvHomeRoot,
    required this.lang,
    Timer Function(Duration, void Function())? timerFactory,
    void Function(String text)? showToastFn,
    void Function(String text)? hideToastFn,
  }) : _timerFactory = timerFactory ?? Timer.new,
       _showToast =
           showToastFn ??
           ((t) => showToast(t, duration: tvExitToastDuration)),
       _hideToast = hideToastFn ?? hideToast;

  /// Closes any open overlay; true when one was closed (Back is consumed).
  final bool Function() closeOverlays;
  final bool Function() isNpOpen;
  final VoidCallback openNowPlaying;
  final VoidCallback closeNowPlaying;

  /// Hides the TV Now Playing controls overlay or drops a lyric pick; true
  /// when something was hidden.
  final bool Function() hideNpControls;
  final bool Function() canBack;
  final VoidCallback back;

  /// TV layout, on the home page and a queue exists.
  final bool Function() isTvHomeRoot;

  /// UI language code (for the toast text): `zh`, `ja` or anything else.
  final String Function() lang;
  final Timer Function(Duration, void Function()) _timerFactory;
  final void Function(String text) _showToast;
  final void Function(String text) _hideToast;

  Timer? _timer;
  bool _armed = false;

  /// Whether the 1 s exit window is open.
  bool get exitArmed => _armed;
  bool get exitTimerActive => _timer?.isActive ?? false;

  /// Handles one Back press (after the overlays were checked).
  TvBackAction handle() {
    if (closeOverlays()) return TvBackAction.consumed;
    if (_armed) {
      // Second Back inside the 1 s: dismiss the toast and exit.
      _armed = false;
      _timer?.cancel();
      _timer = null;
      _hideToast(tvExitToastText(lang()));
      hideNpControls();
      return TvBackAction.exitApp;
    }
    if (isNpOpen()) {
      if (hideNpControls()) return TvBackAction.consumed;
      closeNowPlaying();
      return TvBackAction.closedNowPlaying;
    }
    if (canBack()) {
      back();
      return TvBackAction.poppedPage;
    }
    if (isTvHomeRoot()) {
      _arm();
      openNowPlaying();
      return TvBackAction.exitArmed;
    }
    return TvBackAction.background;
  }

  /// Whether a Back press would exit the app right now (returns false from
  /// handleBack → Android backgrounds the task).
  bool wouldExit() => _armed || (!isNpOpen() && !canBack() && !isTvHomeRoot());

  void _arm() {
    _timer?.cancel();
    _armed = true;
    _showToast(tvExitToastText(lang()));
    _timer = _timerFactory(tvExitToastDuration, () {
      _timer = null;
      _armed = false;
      _hideToast(tvExitToastText(lang()));
    });
  }

  /// Drops the window and its toast without handling Back (teardown, leaving
  /// the page by other means).
  void cancelExitWindow() {
    _armed = false;
    _timer?.cancel();
    _timer = null;
    _hideToast(tvExitToastText(lang()));
  }
}
