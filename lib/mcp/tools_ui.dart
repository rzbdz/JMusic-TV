// MCP tools that drive the UI itself: synthetic D-pad / remote key presses,
// reading the current UI focus/state, typing into the search field and
// dismissing overlays.
//
// Keys are delivered through the same path as real remote input:
// HardwareKeyboard (so global key handlers like debug overlay / TvInput see
// them) followed by FocusManager.handleKeyMessage (focus traversal, TV long
// press handling, shortcuts and actions).

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../debug.dart';
import '../motion.dart';
import '../pages/now_playing.dart' show closeQueueSheet;
import '../pages/plugin_ui.dart' show closePluginDialog;
import '../pages/source_switcher.dart' show closeSourceSwitcher;
import '../state.dart';
import '../tv.dart';
import '../tv/tv_now_playing.dart' show hideTvControls, tvControlsShown;
import '../ui/dialog.dart' show closeDialogCard;
import '../ui/menu.dart' show closeMenu;
import '../ui/modal_depth.dart' show appModalDepth;
import 'tool_registry.dart';

typedef _KeySpec = ({
  LogicalKeyboardKey logical,
  PhysicalKeyboardKey physical,
  String? character,
});

const Map<String, _KeySpec> _keys = {
  'up': (
    logical: LogicalKeyboardKey.arrowUp,
    physical: PhysicalKeyboardKey.arrowUp,
    character: null,
  ),
  'down': (
    logical: LogicalKeyboardKey.arrowDown,
    physical: PhysicalKeyboardKey.arrowDown,
    character: null,
  ),
  'left': (
    logical: LogicalKeyboardKey.arrowLeft,
    physical: PhysicalKeyboardKey.arrowLeft,
    character: null,
  ),
  'right': (
    logical: LogicalKeyboardKey.arrowRight,
    physical: PhysicalKeyboardKey.arrowRight,
    character: null,
  ),
  'ok': (
    logical: LogicalKeyboardKey.select,
    physical: PhysicalKeyboardKey.select,
    character: null,
  ),
  'select': (
    logical: LogicalKeyboardKey.select,
    physical: PhysicalKeyboardKey.select,
    character: null,
  ),
  'enter': (
    logical: LogicalKeyboardKey.enter,
    physical: PhysicalKeyboardKey.enter,
    character: '\n',
  ),
  'escape': (
    logical: LogicalKeyboardKey.escape,
    physical: PhysicalKeyboardKey.escape,
    character: null,
  ),
  'menu': (
    logical: LogicalKeyboardKey.contextMenu,
    physical: PhysicalKeyboardKey.contextMenu,
    character: null,
  ),
  'info': (
    logical: LogicalKeyboardKey.info,
    physical: PhysicalKeyboardKey.info,
    character: null,
  ),
  'f12': (
    logical: LogicalKeyboardKey.f12,
    physical: PhysicalKeyboardKey.f12,
    character: null,
  ),
  'space': (
    logical: LogicalKeyboardKey.space,
    physical: PhysicalKeyboardKey.space,
    character: ' ',
  ),
  'tab': (
    logical: LogicalKeyboardKey.tab,
    physical: PhysicalKeyboardKey.tab,
    character: null,
  ),
};

String _str(Map<String, Object?> args, String key) {
  final v = args[key];
  return v is String ? v.trim() : '';
}

int _int(Map<String, Object?> args, String key, [int fallback = 0]) {
  final v = args[key];
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v.trim()) ?? fallback;
  return fallback;
}

bool _dispatchKeyEvent(KeyEvent event) {
  final hardware = HardwareKeyboard.instance.handleKeyEvent(event);
  var focus = false;
  try {
    // The focus tree (traversal, shortcuts, actions, onKeyEvent handlers) is
    // fed through the same key-message handler the engine uses. It lives on
    // the deprecated KeyEventManager but has no public replacement.
    // ignore: deprecated_member_use
    final manager = ServicesBinding.instance.keyEventManager;
    // ignore: deprecated_member_use
    final handler = manager.keyMessageHandler;
    if (handler != null) {
      // ignore: deprecated_member_use
      focus = handler(KeyMessage([event], null));
    }
  } catch (_) {}
  return hardware || focus;
}

Map<String, Object?> _focusInfo() {
  final fm = FocusManager.instance;
  final node = fm.primaryFocus;
  Map<String, Object?> info() {
    if (node == null) return {'focused': false};
    final ctx = node.context;
    final out = <String, Object?>{
      'focused': node.hasFocus,
      if (node.debugLabel != null) 'debugLabel': node.debugLabel,
      if (ctx != null) 'widget': ctx.widget.runtimeType.toString(),
      if (node is FocusScopeNode) 'scope': true,
    };
    try {
      final r = node.rect;
      out['rect'] = {
        'left': r.left.round(),
        'top': r.top.round(),
        'width': r.width.round(),
        'height': r.height.round(),
      };
    } catch (_) {}
    if (ctx != null) {
      try {
        final label = ctx
            .findAncestorWidgetOfExactType<Semantics>()
            ?.properties
            .label;
        if (label != null && label.isNotEmpty) out['label'] = label;
      } catch (_) {}
      final editable = ctx.findAncestorStateOfType<EditableTextState>();
      if (editable != null) {
        final value = editable.textEditingValue;
        out['editable'] = {
          'text': value.text,
          'selection': value.selection.isValid
              ? [value.selection.start, value.selection.end]
              : null,
        };
      }
    }
    return out;
  }

  return info();
}

EditableTextState? _editableOnScreen() {
  EditableTextState? fromNode(FocusNode? n) {
    final ctx = n?.context;
    if (ctx == null) return null;
    final s = ctx.findAncestorStateOfType<EditableTextState>();
    return (s != null && s.mounted) ? s : null;
  }

  final fm = FocusManager.instance;
  final direct = fromNode(fm.primaryFocus);
  if (direct != null) return direct;
  try {
    for (final n in fm.rootScope.traversalDescendants) {
      final s = fromNode(n);
      if (s != null) return s;
    }
  } catch (_) {}
  return null;
}

/// Closes every open overlay layer (topmost first). Returns the layers closed.
List<String> _closeAllOverlays() {
  final closed = <String>[];
  for (var i = 0; i < 16; i++) {
    if (closePluginDialog()) {
      closed.add('pluginDialog');
    } else if (closeSourceSwitcher()) {
      closed.add('sourceSwitcher');
    } else if (closeMenu()) {
      closed.add('menu');
    } else if (closeDialogCard()) {
      closed.add('dialog');
    } else if (closeQueueSheet()) {
      closed.add('queueSheet');
    } else if (hideTvControls()) {
      closed.add('tvControls');
    } else {
      break;
    }
  }
  return closed;
}

/// The app-level Back handler (the same one MainActivity's Back button
/// calls: `handleBack` in main.dart). Registered at start-up so MCP Back
/// presses follow the real TV rules: overlay order, the Now Playing exit
/// hint window, home-root Back opening Now Playing, and reporting when the
/// app would move to the background.
Future<bool> Function()? mcpBackHandler;

/// What a Back press can change, for the `actions` report.
Map<String, Object?> _backSnapshot(AppState app) => {
  'npOpen': app.npOpen,
  'path': app.path,
  'controls': appModalDepth.value,
};

/// Emulates the hardware Back button / Escape: closes overlays first, then
/// Now Playing, then pops the navigation stack.
List<String> _goBack(AppState app) {
  final closed = _closeAllOverlays();
  if (closed.isNotEmpty) return closed;
  if (app.npOpen) {
    app.closeNowPlaying();
    return ['nowPlaying'];
  }
  if (app.canBack) {
    app.back();
    return ['page'];
  }
  return closed;
}

List<McpTool> buildUiTools() => [
  McpTool(
    name: 'press_key',
    category: 'ui',
    core: true,
    readOnly: false,
    idempotent: true,
    description:
        'Send a remote-control / keyboard key press to the app, exactly like the TV remote. '
        'Supported keys: up, down, left, right, ok (alias select), enter, back, '
        'escape, menu, info, f12, space, tab. '
        'back runs the app Back handler (overlays first, then the TV exit-hint window, Now Playing, page stack; at the home root it opens Now Playing with the exit hint, and a second Back reports actions ["background"]). '
        'Use holdMs for a long press: LEFT/RIGHT long-press = previous/next track (when not in Now Playing a long OK = play/pause only). '
        'On the TV Now Playing page: at rest short OK = play/pause + show controls, long OK = play/pause only; with controls shown short OK activates the focused button, long LEFT/RIGHT skips, and holding OK for 3 s starts the 2 s like fill (5 s total toggles like).',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'key': {
          'type': 'string',
          'description': 'Key name: up, down, left, right, ok, select, enter, back, escape, menu, info, f12, space, tab.',
        },
        'holdMs': {
          'type': 'integer',
          'minimum': 0,
          'maximum': 8000,
          'default': 0,
          'description':
              'Hold the key down for this many milliseconds before releasing (0 = normal short press). '
              'Long-press threshold is 550 ms (use ~700 for prev/next or play/pause); the Now Playing like gesture '
              'starts after 3000 ms and completes at 5000 ms (use ~5200).',
        },
        'repeat': {
          'type': 'integer',
          'minimum': 1,
          'maximum': 30,
          'default': 1,
          'description': 'Number of short presses (ignored when holdMs > 0).',
        },
      },
      'required': ['key'],
      'additionalProperties': false,
    },
    handler: (args, ctx) async {
      final app = ctx.app;
      final rawKey = _str(args, 'key').toLowerCase();
      if (rawKey.isEmpty) throw ArgumentError('key is required.');
      if (rawKey == 'back') {
        final handler = mcpBackHandler;
        if (handler != null) {
          final before = _backSnapshot(app);
          final handled = await handler();
          final after = _backSnapshot(app);
          final actions = <String>[];
          if (before['npOpen'] != after['npOpen']) {
            actions.add(
              after['npOpen'] == true ? 'openNowPlaying' : 'closeNowPlaying',
            );
          }
          if (before['path'] != after['path']) {
            actions.add('page:${after['path']}');
          }
          if (before['controls'] != after['controls']) {
            actions.add(
              after['controls'] == 0 ? 'closedOverlay' : 'openedOverlay',
            );
          }
          if (!handled) actions.add('background');
          return {
            'ok': true,
            'key': 'back',
            'actions': actions,
            'wouldExit': !handled,
            'path': app.path,
            'nowPlaying': app.npOpen,
            'tvControls': tvControlsShown,
            'focus': _focusInfo(),
          };
        }
        final actions = _goBack(app);
        return {
          'ok': true,
          'key': 'back',
          'actions': actions,
          'path': app.path,
          'nowPlaying': app.npOpen,
          'focus': _focusInfo(),
        };
      }
      final spec = _keys[rawKey];
      if (spec == null) {
        throw ArgumentError(
          'Unsupported key "$rawKey". Supported: ${_keys.keys.join(', ')}, back.',
        );
      }
      final holdMs = _int(args, 'holdMs').clamp(0, 8000);
      final repeat = _int(args, 'repeat', 1).clamp(1, 30);
      var handled = false;
      if (holdMs > 0) {
        _dispatchKeyEvent(
          KeyDownEvent(
            physicalKey: spec.physical,
            logicalKey: spec.logical,
            character: spec.character,
            timeStamp: Duration.zero,
          ),
        );
        await Future<void>.delayed(Duration(milliseconds: holdMs));
        handled = _dispatchKeyEvent(
          KeyUpEvent(
            physicalKey: spec.physical,
            logicalKey: spec.logical,
            timeStamp: Duration.zero,
          ),
        );
      } else {
        for (var i = 0; i < repeat; i++) {
          final down = _dispatchKeyEvent(
            KeyDownEvent(
              physicalKey: spec.physical,
              logicalKey: spec.logical,
              character: spec.character,
              timeStamp: Duration.zero,
            ),
          );
          final up = _dispatchKeyEvent(
            KeyUpEvent(
              physicalKey: spec.physical,
              logicalKey: spec.logical,
              timeStamp: Duration.zero,
            ),
          );
          handled = handled || down || up;
        }
      }
      return {
        'ok': true,
        'key': rawKey,
        if (holdMs > 0) 'holdMs': holdMs,
        if (holdMs > 0) 'longPress': true,
        if (holdMs == 0) 'repeat': repeat,
        'handled': handled,
        'path': app.path,
        'nowPlaying': app.npOpen,
        'npTab': app.npTab.name,
        'focus': _focusInfo(),
      };
    },
  ),
  McpTool(
    name: 'get_ui_state',
    category: 'ui',
    core: true,
    readOnly: true,
    idempotent: true,
    description:
        'Inspect the current UI state: route, Now Playing overlay/tab, active lyric mode, layout (TV/desktop), '
        'open overlay depth, focused widget (type, semantic label, rectangle, editable text), screen size, '
        'and MCP server status. Use this to see where focus is before sending press_key.',
    inputSchema: const {
      'type': 'object',
      'properties': {},
      'additionalProperties': false,
    },
    handler: (args, ctx) async {
      final app = ctx.app;
      Map<String, Object?>? screen;
      try {
        final view = WidgetsBinding.instance.platformDispatcher.implicitView;
        if (view != null) {
          final size = view.physicalSize;
          final dpr = view.devicePixelRatio;
          if (dpr > 0) {
            screen = {
              'width': (size.width / dpr).round(),
              'height': (size.height / dpr).round(),
              'devicePixelRatio': dpr,
            };
          }
        }
      } catch (_) {}
      final mcp = app.mcp;
      return {
        'ok': true,
        'path': app.path,
        'canBack': app.canBack,
        'canForward': app.canForward,
        'navSerial': app.navSerial,
        'nowPlaying': app.npOpen,
        'npTab': app.npTab.name,
        'lyricMode': app.lyricMode.name,
        'activeSource': app.sourceId,
        'tvLayout': tvLayout,
        'tvMode': app.tvMode,
        'reduceMotion': reduceMotion,
        'reducedMotionPref': reduceMotionPref,
        'modalDepth': appModalDepth.value,
        'tvControls': tvControlsShown,
        'debugEnabled': debugEnabled,
        'screen': ?screen,
        'focus': _focusInfo(),
        'mcp': {
          'running': mcp.running,
          'error': mcp.error,
          'sessions': mcp.sessionCount,
        },
      };
    },
  ),
  McpTool(
    name: 'input_text',
    category: 'ui',
    readOnly: false,
    idempotent: true,
    description:
        'Type text into the currently focused (or only visible) text field, e.g. the search box. '
        'Open the search page first with navigate_to(tab:"search"), then call input_text(text:"...") which '
        'replaces the field content and submits it (triggering the search). Set submit:false to only fill the field.',
    inputSchema: const {
      'type': 'object',
      'properties': {
        'text': {
          'type': 'string',
          'description':
              'Text to put into the field (replaces existing content).',
        },
        'clear': {
          'type': 'boolean',
          'default': false,
          'description': 'Clear the field instead of typing text.',
        },
        'submit': {
          'type': 'boolean',
          'default': true,
          'description': 'Submit the field (search action) after typing.',
        },
      },
      'additionalProperties': false,
    },
    handler: (args, ctx) async {
      final raw = args['text'];
      final hasText = raw is String;
      final clear = args['clear'] == true;
      if (!hasText && !clear) {
        throw ArgumentError('text is required (or pass clear:true).');
      }
      final state = _editableOnScreen();
      if (state == null) {
        throw ArgumentError(
          'No text field is visible. Open the search page first with navigate_to(tab:"search"), then call input_text again.',
        );
      }
      final before = state.textEditingValue.text;
      final next = clear ? '' : (raw as String);
      if (next != before) {
        state.userUpdateTextEditingValue(
          TextEditingValue(
            text: next,
            selection: TextSelection.collapsed(offset: next.length),
          ),
          SelectionChangedCause.keyboard,
        );
      }
      final submit = args['submit'] != false;
      if (submit) {
        state.performAction(TextInputAction.search);
      }
      return {
        'ok': true,
        'fieldFound': true,
        'previousText': before,
        'text': state.textEditingValue.text,
        'submitted': submit,
        'path': ctx.app.path,
        'focus': _focusInfo(),
      };
    },
  ),
  McpTool(
    name: 'dismiss_overlay',
    category: 'ui',
    readOnly: false,
    idempotent: true,
    description:
        'Close any open overlay layers (plugin dialog, source switcher, popup menu, dialog, queue sheet, '
        'TV Now Playing controls). Does not navigate back or close Now Playing; use press_key(key:"back") for that.',
    inputSchema: const {
      'type': 'object',
      'properties': {},
      'additionalProperties': false,
    },
    handler: (args, ctx) async {
      final app = ctx.app;
      final closed = _closeAllOverlays();
      return {
        'ok': true,
        'closed': closed,
        'dismissed': closed.isNotEmpty,
        'path': app.path,
        'nowPlaying': app.npOpen,
        'modalDepth': appModalDepth.value,
        'focus': _focusInfo(),
      };
    },
  ),
];
