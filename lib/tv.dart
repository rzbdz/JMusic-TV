// TV (remote-first) layout detection and focus helpers.
//
// The Android side reports whether it runs on a television
// (UiModeManager.UI_MODE_TYPE_TELEVISION). The result is cached in [tvLayout],
// which the shell and the widgets read to switch to the desktop-style rail
// navigation, always-visible focus highlights and D-pad friendly behavior.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Whether the UI should use the TV layout. Set during startup by
/// [initTvLayout]; false until then (phones never turn it on).
bool tvLayout = false;

const MethodChannel _window = MethodChannel('yesplaymusic/window');

/// Asks the platform whether this is a television. A missing method (phones,
/// the desktop runners, tests) or any error answers false.
Future<bool> detectTelevision() async {
  if (!Platform.isAndroid) return false;
  try {
    return await _window.invokeMethod<bool>('isTelevision') ?? false;
  } catch (_) {
    return false;
  }
}

/// Applies the `tv_mode` preference: `'on'` forces the TV layout, `'off'`
/// forces it off, anything else (including null) asks [detectTelevision].
Future<bool> initTvLayout([String? mode]) async {
  tvLayout = switch (mode) {
    'on' => true,
    'off' => false,
    _ => await detectTelevision(),
  };
  return tvLayout;
}

/// Focuses the first focusable widget inside [scope] in reading order.
/// Returns false when the scope holds nothing focusable (yet).
bool focusFirstInScope(FocusScopeNode scope) {
  for (final node in scope.traversalDescendants) {
    final ctx = node.context;
    if (ctx == null || !ctx.mounted) continue;
    final ro = ctx.findRenderObject();
    if (ro is RenderBox && ro.hasSize && !ro.size.isEmpty) {
      node.requestFocus();
      return true;
    }
  }
  return false;
}

/// True when no real widget holds the focus: nothing is focused, or only a
/// [FocusScopeNode] is (which happens after the focused widget is removed).
bool get focusIsIdle {
  final f = FocusManager.instance.primaryFocus;
  return f == null || f is FocusScopeNode;
}
