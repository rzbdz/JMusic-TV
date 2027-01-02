import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'data.dart';
import 'l10n/l10n.dart';
import 'menus.dart';
import 'motion.dart';
import 'pages/album.dart';
import 'pages/coverflow.dart';
import 'pages/import_playlist.dart';
import 'pages/library.dart';
import 'pages/now_playing.dart';
import 'pages/plugin_dialog_layer.dart';
import 'pages/plugin_ui.dart';
import 'pages/profile.dart';
import 'pages/remote.dart';
import 'pages/settings.dart';
import 'pages/sign_in_dialog.dart';
import 'pages/source_switcher.dart';
import 'state.dart';
import 'theme.dart';
import 'tv.dart';
import 'tv/tv_shell_focus.dart';
import 'ui.dart';
import 'ui/edge_bounce.dart';
import 'updater.dart';

const _window = MethodChannel('yesplaymusic/window');

/// Tells the native side whether closing the window should keep the app running,
/// plus the localized tray menu labels (Windows). Only sends when something changed.
String? _sentWindowPrefs;
void _syncWindowPrefs(bool keepRunning, AppLocalizations l) {
  final args = {
    'keepRunning': keepRunning,
    'show': l.trayShowWindow,
    'quit': l.trayQuit,
    // Playback labels feed the Linux tray menu too (issue #2530); macOS
    // ignores the keys it does not use.
    'play': l.actionPlay,
    'pause': l.actionPause,
    'prev': l.actionPrev,
    'next': l.actionNext,
    'like': l.actionLike,
    'unlike': l.actionUnlike,
    'shuffle': l.actionShuffle,
    'repeat': l.miniRepeatOn,
    'repeatOne': l.miniRepeatOne,
  };
  final key = '$args';
  if (key == _sentWindowPrefs) return;
  _sentWindowPrefs = key;
  _window.invokeMethod('prefs', args).catchError((_) => null);
}

/// Drag the window by holding empty space (macOS hides the title bar).
class DragWindow extends StatelessWidget {
  const DragWindow({super.key, this.child});
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    // Phones have no window to drag: keep the hit area but claim no gesture, or
    // lists could not be scrolled from the top of the page.
    if (mobileLayout) return child ?? const SizedBox.expand();
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: (_) =>
          _window.invokeMethod('startDrag').catchError((_) => null),
      onDoubleTap: () => _window.invokeMethod('zoom').catchError((_) => null),
      child: child ?? const SizedBox.expand(),
    );
  }
}

/// Window state the native side reports (Windows only).
final _maximized = ValueNotifier(false);
final _active = ValueNotifier(true);

void _applyWindowState(Object? state) {
  if (state is! Map) return;
  _maximized.value = state['maximized'] == true;
  _active.value = state['active'] != false;
}

/// Minimize, maximize and close for Windows, where the app draws its own title bar.
/// Sized and styled like the Windows 11 caption buttons (46 × 32, Segoe glyphs).
class WindowButtons extends StatefulWidget {
  const WindowButtons({super.key});

  static bool get shown => Platform.isWindows;

  @override
  State<WindowButtons> createState() => _WindowButtonsState();
}

class _WindowButtonsState extends State<WindowButtons> {
  @override
  void initState() {
    super.initState();
    _window.setMethodCallHandler((call) async {
      if (call.method == 'state') _applyWindowState(call.arguments);
    });
    _window
        .invokeMethod('state')
        .then(_applyWindowState)
        .catchError((_) => null);
  }

  @override
  void dispose() {
    _window.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return ListenableBuilder(
      listenable: Listenable.merge([_maximized, _active]),
      builder: (context, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _CaptionButton(
            glyph: '\uE921',
            label: l.windowMinimize,
            onTap: () => _window.invokeMethod('minimize'),
          ),
          _CaptionButton(
            glyph: _maximized.value ? '\uE923' : '\uE922',
            label: _maximized.value ? l.windowRestore : l.windowMaximize,
            onTap: () => _window.invokeMethod('zoom'),
          ),
          _CaptionButton(
            glyph: '\uE8BB',
            label: l.actionClose,
            close: true,
            onTap: () => _window.invokeMethod('close'),
          ),
        ],
      ),
    );
  }
}

class _CaptionButton extends StatelessWidget {
  const _CaptionButton({
    required this.glyph,
    required this.label,
    required this.onTap,
    this.close = false,
  });

  final String glyph, label;
  final VoidCallback onTap;
  final bool close;

  /// Windows 11 close button red.
  static const _red = Color(0xFFC42B1C);

  @override
  Widget build(BuildContext context) {
    return Tap(
      semanticLabel: label,
      cursor: SystemMouseCursors.basic,
      onTap: onTap,
      builder: (_, hover, pressed) {
        final Color bg;
        if (close) {
          bg = pressed
              ? _red.withValues(alpha: 0.9)
              : hover
              ? _red
              : const Color(0x00000000);
        } else {
          bg = P.ink.withValues(
            alpha: pressed
                ? 0.04
                : hover
                ? 0.08
                : 0,
          );
        }
        final fg = close && (hover || pressed)
            ? const Color(0xFFFFFFFF)
            : P.ink.withValues(alpha: _active.value ? 1 : 0.4);
        return Container(
          width: 46,
          height: 32,
          color: bg,
          alignment: Alignment.center,
          child: Text(
            glyph,
            style: TextStyle(
              fontFamily: 'Segoe Fluent Icons',
              fontFamilyFallback: const ['Segoe MDL2 Assets'],
              fontSize: 10,
              color: fg,
            ),
          ),
        );
      },
    );
  }
}

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with SingleTickerProviderStateMixin {
  late final AnimationController _npController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 560),
    reverseDuration: const Duration(milliseconds: 420),
  );

  /// The version already offered in this session, so a repeated check doesn't
  /// open a second dialog.
  String? _promptedVersion;

  /// The page area on a TV: focus is moved here when the page changes and
  /// nothing else holds it (the remote has no pointer to click with).
  final FocusScopeNode _contentScope = FocusScopeNode(debugLabel: 'tv-content');

  /// The rail on the left of a TV.
  final FocusScopeNode _railScope = FocusScopeNode(debugLabel: 'tv-rail');

  /// Wraps the rail and the page area. The D-pad moves within a region with
  /// Flutter's directional traversal; at the edges [TvShellFocusAction] hands
  /// the focus to the neighbouring region. On a TV the browse layer has no
  /// bottom player bar (Now Playing opens from the cover on the rail), so
  /// there is no third region.
  final FocusScopeNode _shellScope = FocusScopeNode(
    debugLabel: 'tv-shell',
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
  );
  AppState? _app;
  String? _lastPath;
  bool? _lastNpOpen;
  bool _wasTv = false;
  int _lastSongStart = 0;
  bool _launchChecked = false;

  /// Which region (rail or content) held the focus last, and the rail node it
  /// was on, so closing Now Playing returns to where the user came from.
  bool _lastRegionRail = false;
  FocusNode? _lastRailFocus;
  Timer? _focusTimer;
  int _focusToken = 0;

  @override
  void initState() {
    super.initState();
    Updater.instance.addListener(_maybePromptUpdate);
    FocusManager.instance.addListener(_onFocusChanged);
    FocusManager.instance.addListener(_trackFocusRegion);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = context.appRead;
    if (!identical(app, _app)) {
      _app?.removeListener(_onAppChanged);
      _app = app..addListener(_onAppChanged);
      _lastPath = app.path;
      _lastNpOpen = app.npOpen;
      _wasTv = tvLayout;
      _lastSongStart = app.songStartSerial;
      _launchChecked = false;
      if (tvLayout) {
        _ensureContentFocus();
        _checkLaunch();
      }
    }
  }

  /// On a TV the full-screen Now Playing page is the root layer: when the
  /// last session's queue was restored, open it right away instead of the
  /// browse page.
  void _checkLaunch() {
    if (_launchChecked) return;
    _launchChecked = true;
    final app = _app;
    if (app == null || !tvLayout || app.npOpen || !app.hasQueue) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !tvLayout) return;
      final a = _app;
      if (a != null && !a.npOpen && a.hasQueue) a.openNowPlaying();
    });
  }

  bool get _focusInContent {
    final f = FocusManager.instance.primaryFocus;
    return f != null &&
        f is! FocusScopeNode &&
        f.ancestors.contains(_contentScope);
  }

  /// Starting a single track from the browse layer opens Now Playing (Apple TV
  /// style). Play / Shuffle of a whole playlist or album, a mode card, and the
  /// play/pause buttons keep the page where it is: only a single-track start
  /// (a song row or queue entry) bumps [AppState.songStartSerial]. The real
  /// state change is applied after the frame so it doesn't re-enter the
  /// current notification.
  void _maybeEnterNowPlaying(AppState app) {
    // The caller only gets here when [AppState.songStartSerial] just bumped.
    if (app.npOpen) return;
    // Only when the track was picked in the browse page itself; the rail cover
    // and other chrome never bump the serial, but keep the guard explicit.
    if (!_focusInContent) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !tvLayout) return;
      final a = _app;
      // A stream that fails right away may already have dropped `playing`;
      // the page still opens for the track that was started.
      if (a != null && !a.npOpen && a.hasQueue) a.openNowPlaying();
    });
  }

  /// Follows navigation and Now Playing so the focus never gets stranded when
  /// the widget that held it leaves the tree.
  void _onAppChanged() {
    final app = _app;
    if (app == null || !mounted) return;
    final wasTv = _wasTv;
    _wasTv = tvLayout;
    final prevSongStart = _lastSongStart;
    _lastSongStart = app.songStartSerial;
    if (!tvLayout) return;
    if (!wasTv) {
      // The TV layout was switched on at runtime (Settings → TV mode): this is
      // not a launch, so don't auto-open Now Playing over the current page.
      _launchChecked = true;
      _ensureContentFocus();
      return;
    }
    if (app.songStartSerial != prevSongStart) _maybeEnterNowPlaying(app);
    final pathChanged = app.path != _lastPath;
    final npChanged = app.npOpen != _lastNpOpen;
    _lastPath = app.path;
    _lastNpOpen = app.npOpen;
    if (npChanged && app.npOpen) {
      // Now Playing takes the focus itself.
      _cancelFocusRetry();
      return;
    }
    if (pathChanged || npChanged) _restoreRegionFocus();
  }

  /// Remembers whether the remote focus sits in the rail or the page content.
  /// Now Playing's own focus is in neither, so the last region survives while
  /// it is open.
  void _trackFocusRegion() {
    final f = FocusManager.instance.primaryFocus;
    if (f == null || f is FocusScopeNode) return;
    if (f.ancestors.contains(_railScope)) {
      _lastRegionRail = true;
      _lastRailFocus = f;
    } else if (f.ancestors.contains(_contentScope)) {
      _lastRegionRail = false;
    }
  }

  /// Restores the focus after Now Playing closes (or the page changes): the
  /// rail item the user came from when Now Playing was opened from the rail,
  /// otherwise the page's remembered control.
  void _restoreRegionFocus() {
    if (!tvLayout || !mounted) return;
    final rail = _lastRegionRail ? _lastRailFocus : null;
    if (rail == null) {
      _ensureContentFocus();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !tvLayout) return;
      final f = FocusManager.instance.primaryFocus;
      final held =
          f != null &&
          f is! FocusScopeNode &&
          (f.ancestors.contains(_contentScope) ||
              f.ancestors.contains(_railScope));
      if (held) return;
      if (rail.context != null &&
          rail.canRequestFocus &&
          rail.ancestors.contains(_railScope)) {
        rail.requestFocus();
      } else {
        _ensureContentFocus();
      }
    });
  }

  void _cancelFocusRetry() {
    _focusToken++;
    _focusTimer?.cancel();
    _focusTimer = null;
  }

  /// Focuses the page when no real control of the shell holds the focus
  /// (startup, page change, Now Playing closed). The remembered item of the
  /// page is restored first, then the first focusable one; the new page may
  /// still be loading, so it keeps trying briefly. Focus on the rail, a dialog
  /// or a control is never taken away. A focus left on a removed widget (e.g.
  /// the closing Now Playing page) does not count.
  void _ensureContentFocus({int attempts = 15}) {
    if (!tvLayout || !mounted) return;
    final token = ++_focusToken;
    var left = attempts;
    void attempt() {
      if (!mounted || token != _focusToken || !tvLayout) return;
      final f = FocusManager.instance.primaryFocus;
      final held =
          f != null &&
          f is! FocusScopeNode &&
          (f.ancestors.contains(_contentScope) ||
              f.ancestors.contains(_railScope));
      if (held) return;
      // The page may hold its content in its own focus scope (TvPageFocus), so
      // unwrap nested scopes down to the item that actually held the focus.
      FocusNode? remembered = _contentScope.focusedChild;
      while (remembered is FocusScopeNode) {
        remembered = remembered.focusedChild;
      }
      if (remembered != null &&
          remembered is! FocusScopeNode &&
          remembered.context != null &&
          remembered.canRequestFocus &&
          remembered.ancestors.contains(_contentScope)) {
        remembered.requestFocus();
        return;
      }
      if (_focusFirstInContent()) return;
      if (left-- <= 0) return;
      _focusTimer = Timer(const Duration(milliseconds: 100), attempt);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => attempt());
  }

  /// Focuses the first real control of the page. Nested focus scopes (the
  /// page's own rows and content) are skipped: focusing a scope node itself
  /// would leave the remote without a visible target.
  bool _focusFirstInContent() {
    for (final n in _contentScope.traversalDescendants) {
      if (n is FocusScopeNode) continue;
      final ctx = n.context;
      if (ctx == null || !ctx.mounted || !n.canRequestFocus) continue;
      if (n.skipTraversal) continue;
      final ro = ctx.findRenderObject();
      if (ro is RenderBox && ro.hasSize && !ro.size.isEmpty) {
        n.requestFocus();
        return true;
      }
    }
    return false;
  }

  /// If the focused control of a TV page is rebuilt away, Flutter hands the
  /// focus to the enclosing scope node (no visible target). Put the focus back
  /// on a real control of the page.
  void _onFocusChanged() {
    if (!tvLayout || !mounted) return;
    final app = _app;
    if (app == null || app.npOpen) return;
    final f = FocusManager.instance.primaryFocus;
    if (f is FocusScopeNode && f.ancestors.contains(_contentScope)) {
      _ensureContentFocus();
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_trackFocusRegion);
    FocusManager.instance.removeListener(_onFocusChanged);
    Updater.instance.removeListener(_maybePromptUpdate);
    _cancelFocusRetry();
    _app?.removeListener(_onAppChanged);
    _contentScope.dispose();
    _railScope.dispose();
    _shellScope.dispose();
    _npController.dispose();
    super.dispose();
  }

  /// Offers a newer release once per version, unless the user asked not to be
  /// reminded about exactly that version. The launch check finishes after the
  /// first frame, so the dialog opens over a ready UI.
  void _maybePromptUpdate() {
    final u = Updater.instance;
    final version = u.latest;
    if (version == null || version == u.skipVersion) return;
    if (version == _promptedVersion) return;
    _promptedVersion = version;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final l = context.l10n;
      final app = context.app;
      showDialogCard(
        context,
        title: l.updaterPromptTitle(version),
        body: (close) => Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Btn(
              label: l.updaterSkipVersion,
              size: BtnSize.m,
              kind: BtnKind.secondary,
              onTap: () {
                close();
                u.skipThisVersion();
              },
            ),
            const SizedBox(width: 12),
            Btn(
              label: l.updaterGoUpdate,
              size: BtnSize.m,
              kind: BtnKind.primary,
              onTap: () {
                close();
                openSettings(app, SettingsTab.about);
                if (u.latestApk == null) {
                  u.openDownload();
                } else {
                  u.downloadAndInstall();
                }
              },
            ),
          ],
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    if (mobileLayout && !tvLayout) return _buildMobile(app);
    if (!mobileLayout) _syncWindowPrefs(app.keepRunning, context.l10n);
    final full = app.path.startsWith('/coverflow');
    final underlay = Stack(
      children: [
        if (full) ...[
          const Positioned.fill(child: RepaintBoundary(child: PageHost())),
          // On a TV the browse layer has no bottom player bar; Now Playing is
          // the root layer and the rail cover is its shortcut.
          if (!tvLayout)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: TipScope(
                child: RepaintBoundary(
                  child: const MiniPlayer(onDark: true, collapse: true),
                ),
              ),
            ),
        ] else ...[
          // Page, sidebar and player bar each get a RepaintBoundary, so the
          // player bar's progress updates don't re-record the whole page.
          // Don't clip the left side of the page: cover shadows etc. can extend under the sidebar instead of being cut at x72.
          // The sidebar is painted above the page, so icons are unaffected.
          Positioned(
            left: 72,
            top: 0,
            right: 0,
            bottom: 0,
            child: ClipRect(
              clipper: const _BleedLeft(),
              child: RepaintBoundary(
                // Scopes the page's focusables so the TV shell can hand the
                // focus to the first item after a page change.
                child: FocusScope(node: _contentScope, child: const PageHost()),
              ),
            ),
          ),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 72,
            child: RepaintBoundary(child: _tvRegion(_railScope, const Rail())),
          ),
          // The empty area of the top title bar supports dragging and double-click to zoom (avoiding the back button on the left and buttons on the right)
          const Positioned(
            left: 168,
            right: 96,
            top: 0,
            height: 72,
            child: DragWindow(),
          ),
          // Desktop/phone keep the floating player bar; a TV drops it (the
          // D-pad could not reach it) in favour of the rail's Now Playing
          // cover, so there is nothing below the page to own the focus.
          if (!tvLayout)
            Positioned(
              left: 72,
              right: 0,
              bottom: 0,
              child: TipScope(
                child: RepaintBoundary(child: const MiniPlayer()),
              ),
            ),
        ],
      ],
    );
    final shell = Container(
      color: P.ground,
      child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _npController,
              builder: (context, child) {
                // Keep the underlay live until the opaque page finishes opening;
                // npOpen turning false restores it before the closing frames.
                // With reduced motion the page appears at once.
                final culled =
                    app.npOpen &&
                    (reduceMotion ||
                        _npController.status == AnimationStatus.completed);
                return Visibility(
                  key: const Key('now-playing-underlay'),
                  visible: !culled,
                  maintainState: true,
                  child: child!,
                );
              },
              // The browse layer must not catch the D-pad while Now Playing
              // covers it.
              child: ExcludeFocus(
                excluding: tvLayout && app.npOpen,
                child: underlay,
              ),
            ),
          ),
          Positioned.fill(child: NowPlayingHost(controller: _npController)),
          // Plugin dialogs live in the Shell rather than in the root Overlay:
          // app dialogs opened as overlay entries stay above them instead of being removed or replaced.
          const Positioned.fill(child: PluginDialogLayer()),
          const Positioned.fill(child: SignInPromptLayer()),
          // Toasts sit at the bottom, 12 above the player bar, centered in the page area like the player bar:
          // floating player bar bottom 16 + height 64; on Now Playing the bar's bottom is 32 + height 72.
          // On a TV the browse layer has no player bar, so toasts sit at the bottom edge.
          Positioned(
            left: full || app.npOpen ? 0 : 72,
            right: 0,
            bottom: app.npOpen ? 116 : (!tvLayout && app.hasQueue ? 92 : 32),
            child: const ToastView(),
          ),
          // Windows has no system title bar; the caption buttons sit above every page
          if (WindowButtons.shown)
            const Positioned(top: 0, right: 0, child: WindowButtons()),
        ],
      ),
    );
    return Actions(
      actions: tvLayout
          ? <Type, Action<Intent>>{
              DirectionalFocusIntent: TvShellFocusAction(
                TvShellRegions(
                  rail: _railScope,
                  content: _contentScope,
                  // Library pages: RIGHT from the rail lands on the header tab
                  // row (歌曲 | 专辑 | 歌单 | 艺人) first.
                  railEnterTopRow: app.path.startsWith('/library'),
                ),
              ),
            }
          : const <Type, Action<Intent>>{},
      child: FocusScope(node: _shellScope, child: shell),
    );
  }

  /// Gives a part of the browse layer its own focus scope on a TV, so the
  /// shell can route the D-pad between the rail and the page.
  Widget _tvRegion(FocusScopeNode scope, Widget child) =>
      tvLayout ? FocusScope(node: scope, child: child) : child;

  /// Phone shell: the page runs to the bottom edge underneath the floating
  /// glass chrome (mini player and navigation capsules), which blur it; Now
  /// Playing still rises over all of it.
  Widget _buildMobile(AppState app) {
    final insets = MediaQuery.paddingOf(context);
    // Space the keyboard covers, so the page stays fully visible above it
    final ime = MediaQuery.viewInsetsOf(context).bottom;
    // Height the floating chrome takes at the bottom (toasts clear it)
    final chrome =
        phoneNavHeight +
        phoneChromeGap +
        insets.bottom +
        (app.hasQueue ? phoneMiniHeight + phoneChromeGap : 0);
    return Container(
      color: P.ground,
      child: Stack(
        children: [
          Positioned.fill(
            child: Padding(
              // Below the status bar only: the page paints under the floating
              // chrome, and each page's scroll view leaves room for it
              padding: EdgeInsets.only(top: insets.top, bottom: ime),
              child: NotificationListener<ScrollStartNotification>(
                // Dragging the page while typing puts the keyboard away, like a phone app
                onNotification: (n) {
                  if (n.dragDetails != null) {
                    FocusManager.instance.primaryFocus?.unfocus();
                  }
                  return false;
                },
                child: const RepaintBoundary(child: PageHost()),
              ),
            ),
          ),
          // Floating glass capsules stay above the page and the keyboard covers them while typing.
          // The navigation bar is painted first so its frost only samples the page: painted later,
          // the mini player's cover would smear down into the navigation bar's selected tab.
          Positioned(
            left: phoneChromeEdge,
            right: phoneChromeEdge,
            bottom: phoneChromeGap + insets.bottom,
            child: const MobileNavBar(),
          ),
          if (app.hasQueue)
            Positioned(
              left: phoneChromeEdge,
              right: phoneChromeEdge,
              bottom: phoneNavHeight + phoneChromeGap * 2 + insets.bottom,
              child: const TipScope(
                child: RepaintBoundary(child: MobileMiniPlayer()),
              ),
            ),
          Positioned.fill(child: NowPlayingHost(controller: _npController)),
          const Positioned.fill(child: PluginDialogLayer()),
          const Positioned.fill(child: SignInPromptLayer()),
          Positioned(
            left: 0,
            right: 0,
            // Above the player bar, or above Now Playing's controls when it is open
            bottom: app.npOpen ? 176 : chrome + 12,
            child: const ToastView(),
          ),
        ],
      ),
    );
  }
}

/// The avatar at the bottom left of the sidebar, showing the current music source:
/// - plugin signed in with an avatar: the account avatar, with the plugin icon overlaid at the bottom right;
/// - plugin without an avatar: the plugin icon clipped to a circle;
/// - local music: the Music icon.
/// Click (or right-click) opens the "Music source" menu, which also leads to the profile page.
class _Avatar extends StatelessWidget {
  const _Avatar();

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final pending = app.pendingPluginSource;
    final id = app.sourceId;
    final plugin = app.plugins.where((x) => x.id == id).firstOrNull;
    final l = context.l10n;
    final img = pending || plugin == null
        ? ''
        : app.accounts[id]?.imageUrl ?? '';
    final name = plugin == null ? l.sourceLocal : plugin.tr(plugin.info.name);
    final content = pending
        ? SizedBox.square(
            key: const ValueKey('pending'),
            dimension: 40,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: P.raised,
              ),
            ),
          )
        : img.isNotEmpty
        ? KeyedSubtree(
            key: ValueKey('avatar:$id:$img'),
            child: Cover(img, w: 40, h: 40, r: 20),
          )
        : SourceIcon(
            key: ValueKey('icon:$id'),
            id: id,
            name: name,
            size: 40,
            round: true,
          );
    return Tap(
      key: const ValueKey('sidebar-avatar'),
      tip: l.sourceMusicSource,
      onTap: () => showSourceSwitcher(context),
      onMenu: (_) => showSourceSwitcher(context),
      builder: (_, h, p) => PressScale(
        pressed: p,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: AnimatedSwitcher(duration: fast, child: content),
              ),
              // Slightly brighter on hover
              Positioned.fill(
                child: AnimatedContainer(
                  duration: fast,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: wa(h ? 0.12 : 0),
                  ),
                ),
              ),
              if (img.isNotEmpty)
                Positioned(
                  right: -4,
                  bottom: -4,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: squircle(7, color: P.ground),
                    child: SourceIcon(id: id, name: name, size: 16),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Clips only the top, right and bottom; the left extends an extra 72 under the sidebar.
class _BleedLeft extends CustomClipper<Rect> {
  const _BleedLeft();
  @override
  Rect getClip(Size size) => Rect.fromLTRB(-72, 0, size.width, size.height);
  @override
  bool shouldReclip(_BleedLeft old) => false;
}

// ───────────── Page transitions ─────────────

/// Switches between keyed pages with the shell's fade and horizontal slide.
///
/// Unlike [AnimatedSwitcher], returning to a page that is still leaving reuses
/// that entry and runs the same transition backwards. At most two page entries
/// exist at once. If navigation is retargeted to a third page mid-transition,
/// the visually dominant page becomes the outgoing page; the replacement
/// transition starts at the progress whose outgoing opacity matches that
/// page's current opacity, then continues at the same speed. Interrupted
/// reversals therefore take only the time needed for their remaining distance,
/// while retargets never restart a mostly hidden page as fully visible.
class PageTransitionSwitcher extends StatefulWidget {
  const PageTransitionSwitcher({
    super.key,
    required this.child,
    required this.back,
    this.duration = const Duration(milliseconds: 320),
  });

  /// The active page. Its key identifies the logical page for interruption reuse.
  final Widget child;

  /// Whether the latest navigation was backwards.
  final bool back;

  /// The time a full uninterrupted transition takes.
  final Duration duration;

  static const _slide = 24.0;

  @override
  State<PageTransitionSwitcher> createState() => _PageTransitionSwitcherState();
}

class _TransitionPage {
  _TransitionPage(this.child);

  Widget child;

  bool isSamePage(Widget other) =>
      child.key == other.key && child.runtimeType == other.runtimeType;
}

class _PageTransitionSwitcherState extends State<PageTransitionSwitcher>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late _TransitionPage _current;
  _TransitionPage? _outgoing;
  _TransitionPage? _incoming;

  /// +1 forward (incoming from the right), -1 backward (incoming from the left).
  double _direction = 1;

  /// The end of the interpolation the controller is navigating toward.
  int _target = 1;
  bool _arming = false;

  static double _incomingOpacity(double t) => Curves.easeOutCubic.transform(t);
  static double _outgoingOpacity(double t) =>
      Curves.easeInCubic.transform(1 - t);
  static double _unit(double x) => x.clamp(0.0, 1.0).toDouble();

  /// Inverts [_outgoingOpacity], which decreases monotonically from 1 to 0.
  static double _progressForOutgoingOpacity(double opacity) {
    final target = _unit(opacity);
    var low = 0.0, high = 1.0;
    for (var i = 0; i < 32; i++) {
      final mid = (low + high) / 2;
      if (_outgoingOpacity(mid) > target) {
        low = mid;
      } else {
        high = mid;
      }
    }
    return (low + high) / 2;
  }

  @override
  void initState() {
    super.initState();
    assert(widget.child.key != null);
    _controller = AnimationController(
      duration: widget.duration,
      reverseDuration: widget.duration,
      vsync: this,
    )..addStatusListener(_settleIfFinished);
    _current = _TransitionPage(widget.child);
  }

  void _settleIfFinished(AnimationStatus status) {
    if (_arming || !mounted || _outgoing == null || _incoming == null) return;
    if (status == AnimationStatus.completed && _target == 1) {
      setState(() {
        _current = _incoming!;
        _outgoing = null;
        _incoming = null;
      });
    } else if (status == AnimationStatus.dismissed && _target == 0) {
      setState(() {
        _current = _outgoing!;
        _outgoing = null;
        _incoming = null;
      });
    }
  }

  /// Assigning a controller value can synchronously report an endpoint status;
  /// that status belongs to the re-arm, not to a completed transition.
  void _setProgress(double value) {
    _arming = true;
    _controller.value = value;
    _arming = false;
  }

  @override
  void didUpdateWidget(PageTransitionSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.duration = widget.duration;
    _controller.reverseDuration = widget.duration;
    assert(widget.child.key != null);

    // Reduced motion (TV): swap pages with no transition at all. Driving the
    // controller with a zero duration would complete inside this build.
    if (widget.duration == Duration.zero) {
      _controller.stop();
      _outgoing = null;
      _incoming = null;
      _target = 1;
      if (_controller.value != 0) _setProgress(0);
      // Same page, same subtree: only swap the child so an AppState update
      // doesn't remount the page (and destroy its focused control) under
      // reduced motion. _page() keys pages by ObjectKey, so a fresh
      // _TransitionPage would rebuild the whole page subtree.
      if (_current.isSamePage(widget.child)) {
        _current.child = widget.child;
      } else {
        _current = _TransitionPage(widget.child);
      }
      return;
    }

    final outgoing = _outgoing, incoming = _incoming;
    if (outgoing != null && incoming != null) {
      if (outgoing.isSamePage(widget.child) ||
          incoming.isSamePage(widget.child)) {
        _retargetActive(widget.child);
      } else {
        _navigateToNewPage(widget.child);
      }
    } else if (_current.isSamePage(widget.child)) {
      _current.child = widget.child;
    } else {
      _navigateToNewPage(widget.child);
    }
  }

  /// A navigation target matching either active endpoint continues or reverses
  /// the current interpolation instead of creating another copy of that page.
  void _retargetActive(Widget child) {
    final outgoing = _outgoing!, incoming = _incoming!;
    if (outgoing.isSamePage(child)) {
      outgoing.child = child;
      if (_target != 0) {
        _target = 0;
        _controller.reverse();
      }
    } else {
      incoming.child = child;
      if (_target != 1) {
        _target = 1;
        _controller.forward();
      }
    }
  }

  void _navigateToNewPage(Widget child) {
    final direction = widget.back ? -1.0 : 1.0;
    final outgoing = _outgoing, incoming = _incoming;
    _target = 1;
    if (outgoing == null || incoming == null) {
      _setProgress(0);
      _outgoing = _current;
      _incoming = _TransitionPage(child);
      _direction = direction;
      _controller.forward();
      return;
    }

    // A third destination cannot be composited without unbounded stale pages.
    // Keep the visually dominant side of the interrupted pair and preserve its
    // opacity by starting the replacement transition at the equivalent progress.
    final progress = _controller.value;
    final incomingOpacity = _incomingOpacity(progress);
    final outgoingOpacity = _outgoingOpacity(progress);
    final keepIncoming = incomingOpacity >= outgoingOpacity;
    final kept = keepIncoming ? incoming : outgoing;
    final keptOpacity = keepIncoming ? incomingOpacity : outgoingOpacity;
    _outgoing = kept;
    _incoming = _TransitionPage(child);
    _direction = direction;
    _setProgress(_progressForOutgoingOpacity(keptOpacity));
    _controller.forward();
  }

  Widget _page(
    _TransitionPage page,
    double opacity,
    double x, {
    bool focusable = true,
  }) {
    Widget child = Opacity(
      opacity: _unit(opacity),
      child: Transform.translate(offset: Offset(x, 0), child: page.child),
    );
    // The page on its way out must not catch the D-pad focus while it fades.
    if (!focusable) child = ExcludeFocus(child: child);
    return KeyedSubtree(key: ObjectKey(page), child: child);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final outgoing = _outgoing, incoming = _incoming;
        final children = <Widget>[];
        if (outgoing == null || incoming == null) {
          children.add(_page(_current, 1, 0));
        } else {
          final progress = _unit(_controller.value);
          final inOpacity = _incomingOpacity(progress);
          final outOpacity = _outgoingOpacity(progress);
          children.add(
            _page(
              outgoing,
              outOpacity,
              -_direction * PageTransitionSwitcher._slide * (1 - outOpacity),
              focusable: false,
            ),
          );
          children.add(
            _page(
              incoming,
              inOpacity,
              _direction * PageTransitionSwitcher._slide * (1 - inOpacity),
            ),
          );
        }
        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: children,
        );
      },
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}

class PageHost extends StatelessWidget {
  const PageHost({super.key});

  Widget _page(BuildContext context, AppState app, String path) {
    final seg = path.split('/');
    // Plugin albums, artists, playlists: /album/@<source>/<id>
    final kind = seg.length > 1 ? seg[1] : '';
    if (seg.length > 3 && seg[2].startsWith('@')) {
      final src = seg[2].substring(1), id = Uri.decodeComponent(seg[3]);
      switch (kind) {
        case 'album':
          return RemoteAlbumPage(source: src, id: id);
        case 'artist':
          return RemoteArtistPage(source: src, id: id);
        case 'playlist':
          return RemotePlaylistPage(source: src, id: id);
      }
    }
    switch (kind) {
      // The current source has no home or Discover (local mode, or the plugin doesn't provide them; when going back to these pages)
      case 'home' when !app.hasHome:
        return LibraryPage(tab: app.libraryDefaultTab.name);
      case 'discover' when !app.hasDiscover:
        return LibraryPage(tab: app.libraryDefaultTab.name);
      case 'home' || 'discover':
        // Home and Discover both come from the current music source; while the plugin is still loading,
        // show a skeleton for the source chosen in settings. While local music has found no songs yet, show the library's empty state.
        final src = app.effectiveSourceId;
        if (src == 'local' && app.local == null) {
          return LibraryPage(tab: app.libraryDefaultTab.name);
        }
        return kind == 'home'
            ? RemoteHomePage(source: src, greeting: true)
            : RemoteHomePage(
                source: src,
                title: context.l10n.navDiscover,
                discover: true,
              );
      case 'library':
        return LibraryPage(
          tab: seg.length > 2 ? seg[2] : app.libraryDefaultTab.name,
        );
      case 'coverflow':
        return CoverflowPage(
          tab: seg.length > 2 ? seg[2] : app.libraryDefaultTab.name,
        );
      case 'album' when seg.length > 2:
        return AlbumPage(id: Uri.decodeComponent(seg[2]));
      case 'settings':
        return const SettingsPage();
      case 'import':
        return const ImportPlaylistPage();
      case 'profile':
        return const ProfilePage();
      case 'search':
        return RemoteSearchPage(source: app.sourceId);
    }
    return LibraryPage(tab: app.libraryDefaultTab.name);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final path = app.path;
    // No full-page transition between the four library subpages; the page handles it internally.
    // When the music source changes, pages whose content comes from it are replaced entirely; Settings etc. aren't,
    // or switching the music source in Settings would flash the whole page.
    final base = path.startsWith('/library') ? '/library' : path;
    final bySource = RegExp(
      r'^/(library|coverflow|home|discover|search|profile)(/|$)',
    ).hasMatch(path);
    final key = bySource ? '$base#${app.effectiveSourceId}' : base;
    final back = app.navBack;
    return ScrollConfiguration(
      behavior: const NoBars(),
      child: PageTransitionSwitcher(
        back: back,
        // Instant page changes on a TV (reduced motion); the full slide on desktop/phones.
        duration: motion(const Duration(milliseconds: 320)),
        // Not clipped: pages can show through to the left under the sidebar; Shell's _BleedLeft clips them all
        child: KeyedSubtree(
          key: ValueKey(key),
          child: _page(context, app, path),
        ),
      ),
    );
  }
}

// Nav icon tints: semi-transparent white/black so cover color bleeding under the rail shows
// through; over plain P.ground they composite to the opaque P.ink / P.muted tones.
Color navIcoInk(bool dark) =>
    dark ? const Color(0xF2FFFFFF) : const Color(0xFA000000);
Color navIcoMuted(bool dark) =>
    dark ? const Color(0xA8FFFFFF) : const Color(0xB8000000);

// ───────────── Left icon bar ─────────────

class Rail extends StatelessWidget {
  const Rail({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final path = app.path;
    final l = context.l10n;
    bool on(String p) => path.startsWith(p);
    // TV: a bold music note in the theme accent colour (Apple Music style)
    // instead of the app logo, with no tile behind it: it is a brand mark, not
    // a control (not focusable, not selectable). Desktop/phone keep the logo
    // badge.
    final logo = Container(
      key: const ValueKey('rail-logo'),
      width: tvLayout ? 48 : 40,
      height: tvLayout ? 48 : 40,
      alignment: Alignment.center,
      decoration: tvLayout ? null : squircle(14, color: P.ink),
      child: tvLayout
          ? Ico('music', size: 30, color: accent)
          : Image.asset(
              'assets/icons/png/24/logo.png',
              width: 22,
              height: 22,
              color: P.ground,
              colorBlendMode: BlendMode.srcIn,
              filterQuality: FilterQuality.medium,
              gaplessPlayback: true,
              excludeFromSemantics: true,
            ),
    );
    if (tvLayout) {
      // TV: the ♫ badge sits at the very top of the rail, in the same 40 px
      // column as the avatar at the bottom; the Now Playing cover (when there
      // is a queue) follows below it, then the tab list as ONE vertical
      // focus = select bar (UP / DOWN switch tabs at once, no OK), then the
      // avatar (an Action stop, like the cover).
      final tabs = <_RailTab>[
        // Hidden when the current source provides no home or Discover (local
        // mode has neither).
        // Order: Home · Library · Discover · Search · Settings.
        if (app.hasHome)
          _RailTab('home', l.navHome, on('/home'), () => app.goTab(0)),
        _RailTab(
          'library',
          l.navLibrary,
          on('/library') || on('/album') || on('/playlist') || on('/coverflow'),
          () => app.goTab(2),
        ),
        if (app.hasDiscover)
          _RailTab(
            'compass',
            l.navDiscover,
            on('/discover'),
            () => app.goTab(1),
          ),
        _RailTab('search', l.navSearch, on('/search'), () => app.goTab(3)),
        _RailTab(
          'gear',
          l.navSettings,
          on('/settings') || on('/profile'),
          () => app.go('/settings'),
        ),
      ];
      // No fill: the background comes from Shell's P.ground, letting the
      // album page's cover-color background show through.
      return SizedBox(
        width: 72,
        child: Stack(
          children: [
            const Positioned.fill(child: DragWindow()),
            Positioned.fill(
              child: Column(
                children: [
                  const SizedBox(height: 16),
                  logo,
                  const SizedBox(height: 16),
                  // Each rail focus stop sits in a [TvEdgeBounce]: at the top
                  // (UP) or bottom (DOWN) of the rail the shell bounces the
                  // focused control off the wall instead of wrapping around.
                  if (app.hasQueue) ...[
                    const TvEdgeBounce(child: RailNowCover()),
                    const SizedBox(height: 16),
                  ],
                  Expanded(
                    child: TvEdgeBounce(child: _RailSelectBar(tabs: tabs)),
                  ),
                  const SizedBox(height: 12),
                  const TvEdgeBounce(child: _Avatar()),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ],
        ),
      );
    }
    // Desktop / phone: each button is its own focus stop, the logo keeps its
    // original top offset and there is no Now Playing cover.
    // No fill: the background comes from Shell's P.ground, letting the album page's cover-color background show through.
    return SizedBox(
      width: 72,
      child: Stack(
        children: [
          const Positioned.fill(child: DragWindow()),
          Positioned.fill(
            child: Column(
              children: [
                const SizedBox(height: 92),
                logo,
                const SizedBox(height: 24),
                const SizedBox(height: 12),
                // Hidden when the current source provides no home or Discover (local mode has neither)
                if (app.hasHome) ...[
                  _NavBtn('home', l.navHome, on('/home'), () => app.goTab(0)),
                  const SizedBox(height: 8),
                ],
                if (app.hasDiscover) ...[
                  _NavBtn(
                    'compass',
                    l.navDiscover,
                    on('/discover'),
                    () => app.goTab(1),
                  ),
                  const SizedBox(height: 8),
                ],
                _NavBtn(
                  'library',
                  l.navLibrary,
                  on('/library') || on('/album') || on('/playlist'),
                  () => app.goTab(2),
                ),
                const SizedBox(height: 8),
                _NavBtn(
                  'search',
                  l.navSearch,
                  on('/search'),
                  () => app.goTab(3),
                ),
                const Spacer(),
                _NavBtn(
                  'gear',
                  l.navSettings,
                  on('/settings'),
                  () => app.go('/settings'),
                ),
                const SizedBox(height: 12),
                const _Avatar(),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One item of the TV rail's vertical focus-select tab list.
class _RailTab {
  const _RailTab(this.icon, this.label, this.active, this.onTap);
  final String icon, label;
  final bool active;
  final VoidCallback onTap;
}

/// The TV rail's tab list (Home … Settings): ONE vertical focus = select bar.
/// UP / DOWN switch the active tab immediately — the same call the button
/// makes on OK — so no OK press is needed; the selected item is wrapped by
/// the same small-radius focus block as the horizontal Navigation bars and
/// the other icons brighten while the bar has focus. When the selection is at
/// the top / bottom the key is left to the shell: UP at the top reaches the
/// Now Playing cover above (or bounces when there is no cover) and DOWN at
/// Settings reaches the avatar below (the rail never wraps).
class _RailSelectBar extends StatelessWidget {
  const _RailSelectBar({required this.tabs});
  final List<_RailTab> tabs;

  int get _selected {
    final active = tabs.indexWhere((t) => t.active);
    if (active >= 0) return active;
    // A route that belongs to no tab (e.g. an artist page): highlight the
    // library tab, the catch-all music section.
    final library = tabs.indexWhere((t) => t.icon == 'library');
    return library >= 0 ? library : 0;
  }

  @override
  Widget build(BuildContext context) {
    final sel = _selected;
    return TvFocusSelectBar(
      axis: Axis.vertical,
      autofocus: true,
      semanticLabel: tabs.isEmpty ? null : tabs[sel].label,
      onStep: (delta) {
        final next = sel + delta;
        if (next < 0 || next >= tabs.length) return false;
        tabs[next].onTap();
        return true;
      },
      builder: (context, focused) {
        final last = tabs.length - 1;
        Widget btn(int i) =>
            _RailNav(tab: tabs[i], barFocused: focused, selected: i == sel);
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            children: [
              for (var i = 0; i < last; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                btn(i),
              ],
              if (last <= 0) btn(0) else ...[const Spacer(), btn(last)],
            ],
          ),
        );
      },
    );
  }
}

/// One tab of the TV rail select bar: a 48 px icon button that is not a focus
/// stop of its own (the bar is the single stop). The selected tab is wrapped
/// by [TvFocusSelectHighlight] while the bar has focus.
class _RailNav extends StatelessWidget {
  const _RailNav({
    required this.tab,
    required this.barFocused,
    required this.selected,
  });
  final _RailTab tab;
  final bool barFocused;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Stack(
      key: ValueKey('nav-${tab.icon}'),
      clipBehavior: Clip.none,
      children: [
        TvFocusSelectHighlight(
          focused: barFocused && selected,
          inset: const EdgeInsets.all(6),
        ),
        AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: 48,
          height: 48,
          alignment: Alignment.center,
          decoration: squircle(
            16,
            color: tab.active
                ? glass(P.raised)
                : (barFocused
                      ? glass(P.surface)
                      : glass(P.surface).withValues(alpha: 0)),
          ),
          child: Ico(
            tab.icon,
            size: 24,
            color: tab.active || barFocused
                ? navIcoInk(P.dark)
                : navIcoMuted(P.dark),
          ),
        ),
      ],
    );
  }
}

/// TV rail shortcut to Now Playing, above the Home button: the cover of the
/// current track with a 3-bar equalizer overlay. OK opens Now Playing.
///
/// The bars move only while playing and only when motion is allowed; on a TV
/// (reduced motion) they stay still and no ticker runs, so the rail costs no
/// per-frame work. Paused tracks show the bars dimmed and the cover darkened.
class RailNowCover extends StatefulWidget {
  const RailNowCover({super.key});

  @override
  State<RailNowCover> createState() => _RailNowCoverState();
}

class _RailNowCoverState extends State<RailNowCover>
    with SingleTickerProviderStateMixin {
  static const _size = 48.0;
  static const _radius = 15.0;

  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  bool _running = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Only tick while playing with motion enabled; reduced motion (the TV
    // default) keeps a still pose.
    final run = context.app.playing && motionEnabled;
    if (run == _running) return;
    _running = run;
    if (run) {
      _anim.repeat();
    } else {
      _anim.stop();
      _anim.value = 0;
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  Widget _bars(bool playing) {
    // Still poses as fractions of the 8 px range above the 4 px base.
    const stillPlaying = [0.55, 1.0, 0.75];
    const stillPaused = [0.3, 0.5, 0.4];
    return SizedBox(
      height: 12,
      child: AnimatedBuilder(
        animation: _anim,
        builder: (context, _) {
          final t = _anim.value * 2 * math.pi;
          return Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < 3; i++)
                Padding(
                  padding: EdgeInsets.only(left: i == 0 ? 0 : 2),
                  child: Container(
                    width: 3,
                    height:
                        4 +
                        8 *
                            (_running
                                ? 0.4 +
                                      0.6 * (0.5 + 0.5 * math.sin(t + i * 2.1))
                                : (playing ? stillPlaying[i] : stillPaused[i])),
                    decoration: BoxDecoration(
                      color: Color.fromRGBO(
                        255,
                        255,
                        255,
                        playing ? 0.95 : 0.7,
                      ),
                      borderRadius: BorderRadius.circular(1.5),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final playing = app.playing;
    final cover = app.track.cover;
    return Tap(
      key: const ValueKey('rail-now'),
      tip: context.l10n.miniOpenNowPlaying,
      onTap: () => app.openNowPlaying(),
      focusRadius: _radius + 2,
      builder: (_, h, p) => PressScale(
        pressed: p,
        child: SizedBox(
          width: _size,
          height: _size,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRSuperellipse(
                borderRadius: BorderRadius.circular(_radius),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (cover.isNotEmpty)
                      Cover(cover, w: _size, h: _size, r: 0)
                    else
                      DecoratedBox(
                        decoration: squircle(_radius, color: P.raised),
                        child: Center(
                          child: Ico(
                            'music',
                            size: 24,
                            color: navIcoMuted(P.dark),
                          ),
                        ),
                      ),
                    if (!playing) ColoredBox(color: ba(0.3)),
                    // Scrim so the white bars stay readable on a bright cover.
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Container(
                        height: 18,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [ba(0), ba(0.55)],
                          ),
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: _bars(playing),
                      ),
                    ),
                  ],
                ),
              ),
              // Slight brightening on focus, matching the rail buttons.
              IgnorePointer(
                child: ClipRSuperellipse(
                  borderRadius: BorderRadius.circular(_radius),
                  child: AnimatedContainer(
                    duration: fast,
                    color: wa(h ? 0.12 : 0),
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

/// Desktop / phone rail button: its own [Tap] focus stop. (On TV the rail
/// tabs are one vertical focus-select bar, see [_RailSelectBar].)
class _NavBtn extends StatelessWidget {
  const _NavBtn(this.icon, this.label, this.active, this.onTap);
  final String icon, label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tap(
      key: ValueKey('nav-$icon'),
      tip: label,
      onTap: onTap,
      builder: (_, h, p) => PressScale(
        pressed: p,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: 48,
          height: 48,
          alignment: Alignment.center,
          decoration: squircle(
            16,
            color: active
                ? glass(P.raised)
                : (h
                      ? glass(P.surface)
                      : glass(P.surface).withValues(alpha: 0)),
          ),
          child: Ico(
            icon,
            size: 24,
            color: active || h ? navIcoInk(P.dark) : navIcoMuted(P.dark),
          ),
        ),
      ),
    );
  }
}

// ───────────── Mini player bar ─────────────

BoxShadow _segShadow(bool dark) => BoxShadow(
  color: ba(dark ? 0.63 : 0.12),
  blurRadius: 32,
  offset: const Offset(0, 12),
  spreadRadius: -8,
);

class _Seg extends StatelessWidget {
  const _Seg({
    required this.width,
    required this.child,
    this.hover = false,
    this.onDark = false,
  });
  final double width;
  final bool hover, onDark;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final pal = onDark ? Palette.darkPalette : P;
    return AnimatedContainer(
      duration: fast,
      width: width,
      height: 64,
      decoration: squircle(
        22,
        color: hover ? pal.hover : pal.floating,
        shadows: [_segShadow(pal.dark)],
        side: pal.dark ? null : BorderSide(color: ba(0.06)),
      ),
      child: child,
    );
  }
}

class MiniPlayer extends StatefulWidget {
  const MiniPlayer({super.key, this.onDark = false, this.collapse = false});

  /// Clear space below page controls, including the fade above the bar.
  static const bottomInset = 110.0;

  final bool onDark;

  /// In Coverflow, "Collapse" is added at the far left (final v33); with an empty queue only this part remains
  final bool collapse;

  @override
  State<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<MiniPlayer> {
  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final onDark = widget.onDark;
    final pal = onDark ? Palette.darkPalette : P;
    final fade = onDark ? black : P.ground;
    final collapseSeg = _IconSeg(
      icon: 'chevron-down',
      tip: context.l10n.actionCollapse,
      color: pal.ink,
      onDark: onDark,
      onTap: app.back,
    );
    // Hidden when the queue is empty (final · empty state); Coverflow keeps the collapse button
    if (!app.hasQueue && !widget.collapse) return const SizedBox();
    return SizedBox(
      height: 260,
      child: Stack(
        children: [
          // Bottom gradient so content fades as it slides under the player bar
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: MiniPlayer.bottomInset,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      fade.withValues(alpha: 0),
                      fade.withValues(alpha: 0.9),
                      fade,
                    ],
                    stops: const [0, 0.45, 1],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 16,
            height: 240,
            // Align to the bottom: the expanded volume bar (160) is shorter than this area, so centering would lift the whole player bar.
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (!app.hasQueue)
                    collapseSeg
                  else ...[
                    if (widget.collapse) ...[
                      collapseSeg,
                      const SizedBox(width: 6),
                    ],
                    _NowSeg(onDark: onDark),
                    const SizedBox(width: 6),
                    // Progress repaints stay inside this section
                    RepaintBoundary(child: _LyricSeg(onDark: onDark)),
                    const SizedBox(width: 6),
                    _IconSeg(
                      icon: 'shuffle',
                      tip: app.shuffle
                          ? context.l10n.miniShuffleOn
                          : context.l10n.actionShuffle,
                      color: app.shuffle ? accent : pal.muted,
                      dot: app.shuffle,
                      onDark: onDark,
                      onTap: app.toggleShuffle,
                    ),
                    const SizedBox(width: 6),
                    _ControlsSeg(onDark: onDark),
                    const SizedBox(width: 6),
                    _IconSeg(
                      icon: app.repeatMode == LoopMode.one
                          ? 'repeat-one'
                          : 'repeat',
                      tip: switch (app.repeatMode) {
                        LoopMode.all => context.l10n.miniRepeatOn,
                        LoopMode.one => context.l10n.miniRepeatOne,
                        LoopMode.off => context.l10n.miniRepeatOff,
                      },
                      color: app.repeatMode != LoopMode.off
                          ? accent
                          : pal.muted,
                      dot: app.repeatMode != LoopMode.off,
                      onDark: onDark,
                      onTap: app.toggleRepeat,
                    ),
                    // A TV has its own volume control and the app volume defaults
                    // to 100%, so the vertical slider has no place on the bar.
                    if (!tvLayout) ...[
                      const SizedBox(width: 6),
                      VolumeSeg(
                        width: 52,
                        base: 64,
                        radius: 22,
                        bg: pal.floating,
                        fill: pal.dark ? wa(0.18) : ba(0.1),
                        shadow: true,
                        forceDark: onDark,
                      ),
                    ],
                    const SizedBox(width: 6),
                    _IconSeg(
                      icon: 'queue',
                      tip: context.l10n.miniQueue,
                      color: pal.ink,
                      onDark: onDark,
                      onTap: () => app.openNowPlaying(NpTab.queue),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _IconSeg extends StatelessWidget {
  const _IconSeg({
    required this.icon,
    required this.tip,
    required this.color,
    required this.onTap,
    this.dot = false,
    this.onDark = false,
  });
  final String icon, tip;
  final Color color;
  final bool dot, onDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tap(
      key: const ValueKey('mini-seg'),
      tip: tip,
      onTap: onTap,
      focusRadius: 22,
      builder: (_, h, p) => _Seg(
        width: 52,
        hover: h,
        onDark: onDark,
        child: Stack(
          alignment: Alignment.center,
          children: [
            PressScale(
              pressed: p,
              down: 0.86,
              child: Ico(icon, size: 24, color: color),
            ),
            Positioned(
              top: 46,
              child: AnimatedScale(
                scale: dot ? 1 : 0,
                duration: const Duration(milliseconds: 260),
                curve: bouncy,
                child: Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NowSeg extends StatelessWidget {
  const _NowSeg({this.onDark = false});
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final t = app.track;
    final pal = onDark ? Palette.darkPalette : P;
    return Tap(
      key: const ValueKey('mini-now-seg'),
      tip: context.l10n.miniOpenNowPlaying,
      onTap: () => app.openNowPlaying(NpTab.lyrics),
      onMenu: (pos) => showMenu(context, pos, trackMenu(context, t)),
      focusRadius: 22,
      builder: (_, h, p) => _Seg(
        width: 264,
        hover: h,
        onDark: onDark,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              SizedBox(
                width: 48,
                height: 48,
                child: _SmoothRRectMask(
                  radius: 14,
                  child: Stack(
                    children: [
                      AnimatedSwitcher(
                        transitionBuilder: fadeOnly,
                        duration: const Duration(milliseconds: 300),
                        child: Cover(
                          t.cover,
                          key: ValueKey(t.cover),
                          w: 48,
                          h: 48,
                          r: 0,
                        ),
                      ),
                      AnimatedOpacity(
                        duration: fast,
                        opacity: h ? 1 : 0,
                        child: Container(
                          color: ba(0.6),
                          alignment: Alignment.center,
                          child: AnimatedSlide(
                            duration: const Duration(milliseconds: 200),
                            offset: Offset(0, h ? 0 : 0.3),
                            child: const Ico(
                              'chevron-up',
                              size: 24,
                              color: white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Title and artist use the same font: the wide face is too cramped in such a narrow space
                    tx(t.title, 15, w: w700, c: pal.ink),
                    const SizedBox(height: 4),
                    // The artist is display-only, not clickable: a click here opens Now Playing, so a link would be easy to hit by mistake
                    tx(t.artist, 13, w: w500, c: pal.muted),
                  ],
                ),
              ),
              HeartButton(
                liked: app.isLiked,
                onTap: () => app.toggleLike(),
                size: 20,
                offColor: pal.muted,
                // The whole bar is one focus stop on a TV: liking lives on
                // the Now Playing page.
                focusable: !tvLayout,
              ),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }
}

/// Rounded mask for the floating player cover: renders an offscreen mask with analytically anti-aliased drawRSuperellipse and composites with dstIn,
/// avoiding the jagged rounded corners of ClipRRect/ClipRSuperellipse, which clip with a 4x MSAA stencil under Impeller,
/// and clipping the cover and hover overlay together so two stacked rounded corners don't leak at the edges.
class _SmoothRRectMask extends StatefulWidget {
  const _SmoothRRectMask({required this.radius, required this.child});
  final double radius;
  final Widget child;

  @override
  State<_SmoothRRectMask> createState() => _SmoothRRectMaskState();
}

class _SmoothRRectMaskState extends State<_SmoothRRectMask> {
  ui.Image? _mask;
  ui.ImageShader? _shader;
  int _pw = 0;
  int _ph = 0;
  double _dpr = 0;
  double _radius = 0;

  ui.Shader _shaderFor(Rect bounds, double dpr) {
    final pw = (bounds.width * dpr).round().clamp(1, 4096);
    final ph = (bounds.height * dpr).round().clamp(1, 4096);
    if (_shader == null ||
        _pw != pw ||
        _ph != ph ||
        _dpr != dpr ||
        _radius != widget.radius) {
      _mask?.dispose();
      final rec = ui.PictureRecorder();
      final canvas = Canvas(rec);
      canvas.scale(pw / bounds.width, ph / bounds.height);
      canvas.drawRSuperellipse(
        ui.RSuperellipse.fromRectAndRadius(
          Rect.fromLTWH(0, 0, bounds.width, bounds.height),
          Radius.circular(widget.radius),
        ),
        Paint()
          ..color = const Color(0xFFFFFFFF)
          ..isAntiAlias = true,
      );
      final pic = rec.endRecording();
      _mask = pic.toImageSync(pw, ph);
      pic.dispose();
      _shader = ui.ImageShader(
        _mask!,
        TileMode.clamp,
        TileMode.clamp,
        Matrix4.diagonal3Values(
          bounds.width / pw,
          bounds.height / ph,
          1,
        ).storage,
      );
      _pw = pw;
      _ph = ph;
      _dpr = dpr;
      _radius = widget.radius;
    }
    return _shader!;
  }

  @override
  void dispose() {
    _mask?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => _shaderFor(bounds, dpr),
      child: widget.child,
    );
  }
}

/// Like button: pops when lit.
class HeartButton extends StatelessWidget {
  const HeartButton({
    super.key,
    required this.liked,
    required this.onTap,
    this.size = 20,
    this.offColor,
    this.box = 32,
    this.focusable = true,
  });
  final bool liked;
  final VoidCallback onTap;
  final double size, box;
  final Color? offColor;

  /// False keeps the button out of D-pad traversal (a nested part of a larger
  /// focusable control on a TV).
  final bool focusable;

  @override
  Widget build(BuildContext context) {
    return Tap(
      tip: liked ? context.l10n.actionUnlike : context.l10n.actionLike,
      onTap: onTap,
      canRequestFocus: focusable,
      focusRadius: 10,
      builder: (_, h, p) => SizedBox(
        width: box,
        height: box,
        child: Center(
          child: TweenAnimationBuilder<double>(
            key: ValueKey(liked),
            tween: Tween(begin: liked ? 1.45 : 0.8, end: 1),
            duration: const Duration(milliseconds: 420),
            curve: bouncy,
            builder: (_, s, c) =>
                Transform.scale(scale: s * (p ? 0.85 : 1), child: c),
            child: Ico(
              liked ? 'heart-filled' : 'heart',
              size: size,
              color: liked ? heart : (h ? P.ink : (offColor ?? P.muted)),
            ),
          ),
        ),
      ),
    );
  }
}

/// The progress bar section: played part is translucent white; a purple line at the edge for hover preview and dragging.
class _LyricSeg extends StatefulWidget {
  const _LyricSeg({this.onDark = false});
  final bool onDark;

  @override
  State<_LyricSeg> createState() => _LyricSegState();
}

/// What the mini player's progress section shows for a position: the elapsed
/// second (as [fmtTime] rounds it), the played width in physical pixels and
/// the lyric line. It only needs a rebuild when one of these changes.
@visibleForTesting
(int, int, int) miniProgressKey({
  required double position,
  required double progress,
  required int lyric,
  required double width,
  required double dpr,
}) => (position.round(), (width * progress * dpr).round(), lyric);

class _LyricSegState extends State<_LyricSeg> {
  static const w = 300.0;

  DistinctListenable<(int, int, int)>? _shown;
  late AppState _app;
  double _dpr = 2;

  (int, int, int) _key() => miniProgressKey(
    position: _app.position,
    progress: _app.progress,
    lyric: _app.hasLyrics ? _app.lyricIndex : -1,
    width: w,
    dpr: _dpr,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = context.app;
    _dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2;
    final shown = _shown;
    if (shown == null || !identical(shown.source, _app.pos)) {
      shown?.dispose();
      _shown = DistinctListenable(_app.pos, _key);
    } else {
      shown.select = _key;
    }
  }

  @override
  void dispose() {
    _shown?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final pal = widget.onDark ? Palette.darkPalette : P;
    return Container(
      width: w,
      height: 64,
      decoration: squircle(22, shadows: [_segShadow(pal.dark)]),
      // The position ticks 10× a second; rebuild only when the shown second,
      // played pixel or lyric line changes
      child: ValueListenableBuilder<(int, int, int)>(
        valueListenable: _shown!,
        builder: (context, _, _) {
          final prog = app.progress;
          final duration = app.playbackDuration;
          return Scrubber(
            onChanged: app.scrub,
            onCommit: app.seek,
            builder: (_, at, dragging) {
              final lyricIdx = app.lyricIndex;
              final activeLyric = lyricIdx >= 0
                  ? app.lyricLines[lyricIdx].text
                  : null;
              // With the mini lyric setting on, the lyric is always shown; off, only while the mouse is over the
              // progress bar (or dragging). Hovering other player bar buttons doesn't count.
              final showLyric =
                  activeLyric != null &&
                  (app.miniLyric || at != null || dragging);
              // While dragging, the time on the left follows the hand.
              final elapsed = dragging && at != null
                  ? at * duration
                  : app.position;
              return TipAnchor(
                text: fmtTime((at ?? 0) * duration),
                show: at != null && !dragging,
                dx: (at ?? 0) * w,
                child: ClipRSuperellipse(
                  borderRadius: BorderRadius.circular(22),
                  child: Container(
                    color: pal.floating,
                    child: Stack(
                      children: [
                        Positioned(
                          left: 0,
                          top: 0,
                          bottom: 0,
                          width: w * prog,
                          child: Container(
                            color: pal.dark ? wa(0.18) : ba(0.08),
                          ),
                        ),
                        if (at != null && !dragging && at > prog)
                          Positioned(
                            left: w * prog,
                            top: 0,
                            bottom: 0,
                            width: w * (at - prog),
                            child: Container(
                              color: pal.dark ? wa(0.08) : ba(0.04),
                            ),
                          ),
                        if (dragging)
                          Positioned(
                            left: w * prog - 1,
                            top: 12,
                            bottom: 12,
                            width: 2,
                            child: Container(
                              decoration: squircle(1, color: accent),
                            ),
                          )
                        else if (at != null)
                          Positioned(
                            left: w * at - 1,
                            top: 0,
                            bottom: 0,
                            width: 2,
                            child: Container(color: pal.ink),
                          ),
                        // Final: normally "played … total" is vertically centered; when hovering with lyrics, this line
                        // slides down and the current lyric fades in above. Lyric changes replace directly without animation.
                        // With keys: on hover a preview bar and cursor line are inserted before; without keys
                        // these two layers would rebuild as new widgets and the implicit animations would be lost.
                        Positioned(
                          key: const ValueKey('lyric'),
                          left: 18,
                          right: 18,
                          top: 13,
                          child: IgnorePointer(
                            child: AnimatedOpacity(
                              opacity: showLyric ? 1 : 0,
                              duration: _lyricAnim,
                              curve: Curves.easeOutCubic,
                              child: AnimatedSlide(
                                offset: showLyric
                                    ? Offset.zero
                                    : const Offset(0, 0.4),
                                duration: _lyricAnim,
                                curve: Curves.easeOutCubic,
                                child: tx(
                                  activeLyric ?? '',
                                  14,
                                  w: w600,
                                  c: pal.ink,
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          key: const ValueKey('time'),
                          left: 18,
                          right: 18,
                          top: 0,
                          bottom: 0,
                          child: IgnorePointer(
                            child: AnimatedAlign(
                              // In the 64-high bar: 0 is centered (top 25), 0.44 is about top 36.
                              alignment: Alignment(-1, showLyric ? 0.44 : 0),
                              duration: _lyricAnim,
                              curve: Curves.easeOutCubic,
                              child: Row(
                                children: [
                                  // Make room for lyrics on hover: played time goes from white to gray.
                                  TweenAnimationBuilder<Color?>(
                                    tween: ColorTween(
                                      end: showLyric ? pal.muted : pal.ink,
                                    ),
                                    duration: _lyricAnim,
                                    curve: Curves.easeOutCubic,
                                    builder: (_, c, _) => tx(
                                      fmtTime(elapsed),
                                      12,
                                      w: w600,
                                      c: c,
                                      tnum: true,
                                    ),
                                  ),
                                  const Spacer(),
                                  tx(
                                    fmtTime(duration),
                                    12,
                                    w: w600,
                                    c: pal.muted,
                                    tnum: true,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

const _lyricAnim = Duration(milliseconds: 260);

class _ControlsSeg extends StatelessWidget {
  const _ControlsSeg({this.onDark = false});
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final pal = onDark ? Palette.darkPalette : P;
    Widget btn(String icon, String tip, double size, VoidCallback onTap) => Tap(
      key: ValueKey('mini-ctl-$icon'),
      tip: tip,
      onTap: onTap,
      builder: (_, h, p) => AnimatedContainer(
        duration: fast,
        width: 52,
        height: 64,
        alignment: Alignment.center,
        decoration: squircle(
          22,
          color: h ? pal.hover : const Color(0x00000000),
        ),
        child: PressScale(
          pressed: p,
          down: 0.86,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            transitionBuilder: (c, a) => ScaleTransition(
              scale: a,
              child: FadeTransition(opacity: a, child: c),
            ),
            child: Ico(icon, key: ValueKey(icon), size: size, color: pal.ink),
          ),
        ),
      ),
    );
    return _Seg(
      // 3 x 52 buttons; in the light palette the 1px border insets the child.
      width: 156 + (pal.dark ? 0 : 2),
      onDark: onDark,
      child: Row(
        children: [
          btn('previous', context.l10n.actionPrev, 24, app.prev),
          btn(
            app.playing ? 'pause' : 'play',
            app.playing ? context.l10n.actionPause : context.l10n.actionPlay,
            28,
            app.togglePlay,
          ),
          btn('next', context.l10n.actionNext, 24, app.next),
        ],
      ),
    );
  }
}

// ───────────── Volume (expands vertically) ─────────────

/// When collapsed, the button shows the volume level; on hover it expands upward into a vertical bar, adjusted by drag or wheel; clicking the icon mutes.
class VolumeSeg extends StatefulWidget {
  const VolumeSeg({
    super.key,
    required this.width,
    required this.base,
    required this.radius,
    required this.bg,
    required this.fill,
    this.onCover = false,
    this.shadow = false,
    this.forceDark = false,
  });
  final double width, base, radius;
  final Color bg, fill;
  final bool onCover, shadow, forceDark;

  @override
  State<VolumeSeg> createState() => _VolumeSegState();
}

class _VolumeSegState extends State<VolumeSeg> {
  bool _hover = false;
  bool _drag = false;
  // Expanded height: 2/3 of the original 240, kept even
  static const _open = 160.0;

  void _setFrom(double dy, double h) {
    context.appRead.setVolume(1 - dy / h);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final open = _hover || _drag;
    final vol = app.effectiveVolume;
    final w = widget.width;
    final base = widget.base;
    return SizedBox(
      width: w,
      height: _open,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: open ? _open : base),
            duration: const Duration(milliseconds: 380),
            curve: const SpringCurve(bounce: 0.12),
            builder: (context, h, _) {
              // The number starts appearing at 1/4 expanded and is fully shown at 3/4 (proportional, so changing the height needs no retuning)
              final span = _open - base;
              final reveal = ((h - base - span / 4) / (span / 2)).clamp(
                0.0,
                1.0,
              );
              final fillH = (h * vol).clamp(0.0, h);
              final numOnFill = fillH > h - 36;
              Widget icon(Color c) => app.muted || vol == 0
                  ? Ico('mute', size: 24, color: c)
                  : Ico('volume', size: 24, color: c);
              return Listener(
                onPointerSignal: (e) {
                  if (e is PointerScrollEvent) {
                    app.setVolume(app.volume - e.scrollDelta.dy / 600);
                  }
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) {
                    if (d.localPosition.dy > h - base) {
                      app.toggleMute();
                    } else {
                      _setFrom(d.localPosition.dy, h);
                    }
                  },
                  onVerticalDragStart: (d) => setState(() => _drag = true),
                  onVerticalDragUpdate: (d) => _setFrom(d.localPosition.dy, h),
                  onVerticalDragEnd: (_) => setState(() => _drag = false),
                  onVerticalDragCancel: () => setState(() => _drag = false),
                  child: Container(
                    width: w,
                    height: h,
                    decoration: squircle(
                      widget.radius,
                      color: widget.bg,
                      shadows: widget.shadow
                          ? [_segShadow(widget.forceDark || P.dark)]
                          : null,
                      side: !widget.onCover && !widget.forceDark && !P.dark
                          ? BorderSide(color: ba(0.06))
                          : null,
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      children: [
                        // Fill = current volume
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          height: fillH,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 90),
                            color: widget.fill,
                          ),
                        ),
                        if (_drag)
                          Positioned(
                            left: 12,
                            right: 12,
                            bottom: fillH - 1,
                            height: 2,
                            child: Container(
                              decoration: squircle(1, color: accent),
                            ),
                          ),
                        if (reveal > 0)
                          Positioned(
                            top: 16,
                            left: 0,
                            right: 0,
                            child: Opacity(
                              opacity: reveal,
                              child: tx(
                                app.muted || vol == 0
                                    ? context.l10n.miniMute
                                    : '${(vol * 100).round()}',
                                13,
                                w: w800,
                                tnum: true,
                                align: TextAlign.center,
                                c: widget.onCover
                                    ? (numOnFill ? darkInk : wa(0.85))
                                    : (_drag
                                          ? (widget.forceDark
                                                ? Palette.darkPalette.muted
                                                : P.muted)
                                          : (widget.forceDark || P.dark
                                                ? const Color(0xFFC4C4CC)
                                                : P.muted)),
                              ),
                            ),
                          ),
                        Positioned(
                          left: (w - 24) / 2,
                          bottom: (base - 24) / 2,
                          child: icon(
                            widget.onCover
                                ? white
                                : (widget.forceDark
                                      ? Palette.darkPalette.ink
                                      : P.ink),
                          ),
                        ),
                        // On the cover: the icon inside the white fill turns dark (simulating a difference blend)
                        if (widget.onCover)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: fillH,
                            child: ClipRect(
                              child: OverflowBox(
                                alignment: Alignment.bottomCenter,
                                maxHeight: base,
                                minHeight: base,
                                child: Center(child: icon(darkInk)),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

// ───────────── Phone navigation and player bar ─────────────

/// Bottom navigation for phones: the same destinations as the desktop rail,
/// as a floating glass capsule the page scrolls under.
class MobileNavBar extends StatefulWidget {
  const MobileNavBar({super.key});

  /// Capsule height, without the system gesture area.
  static const height = phoneNavHeight;

  @override
  State<MobileNavBar> createState() => _MobileNavBarState();
}

class _MobileNavBarState extends State<MobileNavBar>
    with TickerProviderStateMixin {
  static const _iconBox = 48.0;
  static const _iconH = 28.0;
  static const _labelH = 13.0;
  static const _pillH = 46.0;

  /// The pill grows past the capsule while a finger is on the bar: taller than
  /// the bar itself, and wide enough to spill over its edge on the end tabs.
  static const _pillGrowH = 18.0;
  static const _pillGrowW = 0.45;

  /// Side padding of the row inside the capsule.
  static const _edge = 6.0;

  /// One shot per tab change: the pill slides to the new tab, then shakes a
  /// little as it brakes into place.
  late final AnimationController _c =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 300),
      )..addStatusListener((s) {
        if (s == AnimationStatus.completed && mounted) setState(() {});
      });

  /// 0 at rest, 1 while a finger is down on the bar: the pill swells up.
  late final AnimationController _grow = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
  );

  /// Slot the pill slides from and to; fractional while it follows a finger.
  double _from = 0;
  double _to = 0;
  bool _placed = false;

  /// Finger position while dragging across the bar, so the pill follows it.
  double? _dragX;
  double? _downX;
  int? _dragTab;

  @override
  void dispose() {
    _c.dispose();
    _grow.dispose();
    super.dispose();
  }

  void _slideTo(double i) {
    _from = _to;
    _to = i;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _c.forward(from: 0);
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final l = context.l10n;
    final path = app.path;
    bool on(String p) => path.startsWith(p);
    final tabs = <(String, String, bool, VoidCallback)>[
      if (app.hasHome)
        ('home-filled', l.navHome, on('/home'), () => app.goTab(0)),
      if (app.hasDiscover)
        ('compass-filled', l.navDiscover, on('/discover'), () => app.goTab(1)),
      (
        'library-filled',
        l.navLibrary,
        on('/library') || on('/album') || on('/playlist') || on('/coverflow'),
        () => app.goTab(2),
      ),
      ('search-filled', l.navSearch, on('/search'), () => app.goTab(3)),
      (
        'gear-filled',
        l.navSettings,
        on('/settings') || on('/profile'),
        () => app.go('/settings'),
      ),
    ];
    final selected = tabs.indexWhere((t) => t.$3);
    if (selected >= 0 && selected != _to) {
      // First paint just puts the pill in place; later changes slide it over
      if (_placed) {
        _slideTo(selected.toDouble());
      } else {
        _from = _to = selected.toDouble();
        _placed = true;
      }
    }
    return SizedBox(
      height: MobileNavBar.height,
      child: LayoutBuilder(
        builder: (context, c) {
          final slot = (c.maxWidth - _edge * 2) / tabs.length;
          double centre(double i) => _edge + slot * (i + 0.5);
          double slotAt(double x) =>
              ((x - _edge) / slot - 0.5).clamp(0.0, tabs.length - 1.0);
          int tabAt(double x) => slotAt(x).round().clamp(0, tabs.length - 1);

          void track(PointerMoveEvent e) {
            final dx = e.localPosition.dx;
            final start = _downX;
            if (_dragX == null) {
              // Only follow the finger once it really travels, so a plain tap
              // doesn't drag the pill out from under the icon
              if (start == null || (dx - start).abs() < 8) return;
            }
            final x = dx.clamp(centre(0), centre(tabs.length - 1.0));
            final tab = tabAt(x);
            if (x == _dragX && tab == _dragTab) return;
            setState(() {
              _dragX = x;
              _dragTab = tab;
            });
          }

          void release() {
            final x = _dragX;
            final tab = _dragTab;
            setState(() {
              _dragX = null;
              _downX = null;
              _dragTab = null;
            });
            if (x == null || tab == null) return;
            // Hand the pill over from where the finger left it, then land on
            // that tab; a plain tap never gets here
            _from = slotAt(x);
            _to = tab.toDouble();
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _c.forward(from: 0);
            });
            tabs[tab].$4();
          }

          return Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (e) {
              _downX = e.localPosition.dx;
              _grow.forward();
            },
            onPointerMove: track,
            onPointerUp: (_) {
              _grow.reverse();
              release();
            },
            onPointerCancel: (_) {
              _grow.reverse();
              setState(() {
                _dragX = null;
                _downX = null;
                _dragTab = null;
              });
            },
            child: AnimatedBuilder(
              animation: Listenable.merge([_c, _grow]),
              builder: (context, _) {
                final slide = Curves.easeOutCubic.transform(_c.value);
                final grow = Curves.easeOutCubic.transform(_grow.value);
                final x = _dragX ?? centre(_from + (_to - _from) * slide);
                final base = slot < 88.0 ? slot : 88.0;
                final w = base * (1 + _pillGrowW * grow);
                final h = _pillH + _pillGrowH * grow;
                // Grows around the middle of the bar, so a held finger pushes
                // it out past the capsule's top and bottom edges
                final rect = Rect.fromCenter(
                  center: Offset(x, MobileNavBar.height / 2),
                  width: w,
                  height: h,
                );
                final shape = RRect.fromRectAndRadius(
                  rect,
                  Radius.circular(h / 2),
                );

                Widget row(Color fg, {bool interactive = false}) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: _edge),
                  child: Row(
                    children: [
                      for (var i = 0; i < tabs.length; i++)
                        _tab(
                          context,
                          tabs[i].$1,
                          tabs[i].$2,
                          fg,
                          interactive ? tabs[i].$4 : null,
                        ),
                    ],
                  ),
                );

                return Stack(
                  fit: StackFit.expand,
                  // The pill spills over the capsule while it is held
                  clipBehavior: Clip.none,
                  children: [
                    const GlassPanel(
                      radius: phoneNavHeight / 2,
                      sigma: 26,
                      child: SizedBox.expand(),
                    ),
                    row(P.muted, interactive: true),
                    // The pill is a lens: it blurs and brightens the page under
                    // it, and the tabs only take the accent colour where it
                    // covers them, so a copy of the row in accent is clipped to it
                    if (selected >= 0) ...[
                      Positioned(
                        left: rect.left,
                        top: rect.top,
                        width: w,
                        height: h,
                        child: IgnorePointer(child: _lens(w, h)),
                      ),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ClipPath(
                            clipper: _PillClipper(shape),
                            child: row(accent),
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }

  /// The lens the selected tab shows through: glass that softens and slightly
  /// magnifies whatever it covers, so the page under it reads as seen through a
  /// lens rather than as a painted pill. Its edge is barely there.
  Widget _lens(double w, double h) {
    final dark = P.dark;
    final radius = BorderRadius.circular(h / 2);
    // Sample the backdrop a touch larger than the lens, around its middle
    const zoom = 1.06;
    final zoomed = Float64List.fromList([
      zoom, 0, 0, 0, //
      0, zoom, 0, 0, //
      0, 0, 1, 0, //
      w / 2 * (1 - zoom), h / 2 * (1 - zoom), 0, 1, //
    ]);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: ba(dark ? 0.36 : 0.1),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ui.ImageFilter.compose(
            outer: ui.ImageFilter.blur(
              sigmaX: 5,
              sigmaY: 5,
              tileMode: ui.TileMode.clamp,
            ),
            inner: ui.ImageFilter.matrix(zoomed),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: dark ? [wa(0.1), wa(0.02)] : [wa(0.14), wa(0.04)],
              ),
              // Soft edge: a hard white rim reads as a sticker, not glass
              border: Border.all(color: dark ? wa(0.1) : wa(0.26), width: 0.8),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tab(
    BuildContext context,
    String icon,
    String label,
    Color color,
    VoidCallback? onTap,
  ) {
    final Widget column = SizedBox.expand(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: _iconBox,
            height: _iconH,
            child: Center(child: Ico(icon, size: 22, color: color)),
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: _labelH,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: tx(label, 10, w: w600, c: color),
              ),
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return Expanded(child: column);
    return Expanded(
      child: Tap(
        key: ValueKey('mnav-$icon'),
        semanticLabel: label,
        onTap: onTap,
        builder: (_, _, _) => column,
      ),
    );
  }
}

/// Clips the accent copy of the tab row to the glass pill.
class _PillClipper extends CustomClipper<Path> {
  _PillClipper(this.shape);

  final RRect shape;

  @override
  Path getClip(Size size) => Path()..addRRect(shape);

  @override
  bool shouldReclip(_PillClipper old) => old.shape != shape;
}

/// Compact player bar above the bottom navigation: cover, title and the
/// essential transport controls; tapping the song opens Now Playing.
class MobileMiniPlayer extends StatelessWidget {
  const MobileMiniPlayer({super.key});

  static const height = 64.0;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final l = context.l10n;
    final t = app.track;
    Widget ctl(String icon, double size, String tip, VoidCallback onTap) => Tap(
      key: ValueKey('mmini-$icon'),
      tip: tip,
      onTap: onTap,
      builder: (_, h, p) => SizedBox(
        width: 44,
        height: 44,
        child: Center(
          child: PressScale(
            pressed: p,
            down: 0.86,
            child: Ico(icon, size: size, color: P.ink),
          ),
        ),
      ),
    );
    return SizedBox(
      height: height,
      child: GlassPanel(
        radius: 22,
        sigma: 24,
        child: Stack(
          children: [
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.only(left: 4, right: 4, top: 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Tap(
                        key: const ValueKey('mmini-now'),
                        tip: l.miniOpenNowPlaying,
                        onTap: () => app.openNowPlaying(),
                        onMenu: (p) =>
                            showMenu(context, p, trackMenu(context, t)),
                        builder: (_, h, p) => Padding(
                          padding: const EdgeInsets.all(4),
                          child: Row(
                            children: [
                              // The played part of the song rings the cover
                              ValueListenableBuilder<double>(
                                valueListenable: app.pos,
                                builder: (context, _, _) => _CoverRing(
                                  cover: t.cover,
                                  progress: app.progress.clamp(0.0, 1.0),
                                  playing: app.playing,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    tx(t.title, 14, w: w700, c: P.ink),
                                    const SizedBox(height: 3),
                                    tx(t.artist, 12, w: w500, c: P.muted),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    ctl('previous', 22, l.actionPrev, app.prev),
                    ctl(
                      app.playing ? 'pause' : 'play',
                      28,
                      app.playing ? l.actionPause : l.actionPlay,
                      app.togglePlay,
                    ),
                    ctl('next', 22, l.actionNext, app.next),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────── Now Playing: rises from the bottom ─────────────

/// Cover with the played part of the song as a ring hugging its edge. The
/// artwork turns like a record while the song plays.
class _CoverRing extends StatefulWidget {
  const _CoverRing({
    required this.cover,
    required this.progress,
    required this.playing,
  });

  final String cover;
  final double progress;
  final bool playing;

  static const _side = 44.0;
  static const _ring = 4.0;

  @override
  State<_CoverRing> createState() => _CoverRingState();
}

class _CoverRingState extends State<_CoverRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 18),
  );

  @override
  void initState() {
    super.initState();
    if (widget.playing) _spin.repeat();
  }

  @override
  void didUpdateWidget(_CoverRing old) {
    super.didUpdateWidget(old);
    if (widget.playing != old.playing) {
      if (widget.playing) {
        _spin.repeat();
      } else {
        _spin.stop();
      }
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: _CoverRing._side + _CoverRing._ring * 2,
      height: _CoverRing._side + _CoverRing._ring * 2,
      child: Stack(
        alignment: Alignment.center,
        children: [
          ClipOval(
            child: RotationTransition(
              turns: _spin,
              child: Cover(
                widget.cover,
                w: _CoverRing._side,
                h: _CoverRing._side,
                r: 0,
              ),
            ),
          ),
          Positioned.fill(
            child: CustomPaint(
              painter: _RingPainter(progress: widget.progress),
            ),
          ),
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 2.5;
    // The ring hugs the round cover, which fills the box minus [_CoverRing._ring]
    final center = size.center(Offset.zero);
    final radius = _CoverRing._side / 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    // Track: the whole way round, faint
    canvas.drawCircle(
      center,
      radius,
      paint..color = P.dark ? wa(0.14) : ba(0.08),
    );
    final played = progress.clamp(0.0, 1.0);
    if (played <= 0) return;
    paint.color = accent;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * played,
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.progress != progress;
}

class NowPlayingHost extends StatefulWidget {
  const NowPlayingHost({super.key, required this.controller});

  final AnimationController controller;

  @override
  State<NowPlayingHost> createState() => _NowPlayingHostState();
}

class _NowPlayingHostState extends State<NowPlayingHost> {
  AnimationController get _c => widget.controller;

  /// Scopes the Now Playing page's focusables so opening it can hand the
  /// focus to its first control (the remote has no pointer to click with).
  final FocusScopeNode _scope = FocusScopeNode(debugLabel: 'now-playing');
  bool _wasOpen = false;
  Timer? _focusTimer;
  int _focusToken = 0;

  void _focusPage({int attempts = 15}) {
    if (!tvLayout) return;
    final token = ++_focusToken;
    var left = attempts;
    void attempt() {
      if (!mounted || token != _focusToken) return;
      // The page may focus a control of its own (autofocus); only fill in
      // when nothing inside it holds the focus yet.
      if (_scope.hasFocus) return;
      if (focusFirstInScope(_scope)) return;
      if (left-- <= 0) return;
      _focusTimer = Timer(const Duration(milliseconds: 100), attempt);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => attempt());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final open = context.app.npOpen;
    if (!reduceMotion) {
      if (open && _c.status != AnimationStatus.forward && _c.value < 1) {
        _c.forward();
      }
      if (!open && _c.status != AnimationStatus.reverse && _c.value > 0) {
        _c.reverse();
      }
    }
    if (open != _wasOpen) {
      _wasOpen = open;
      _focusToken++;
      _focusTimer?.cancel();
      if (open) _focusPage();
    }
  }

  @override
  void dispose() {
    _focusToken++;
    _focusTimer?.cancel();
    _scope.dispose();
    super.dispose();
  }

  Widget _page() => Shortcuts(
    shortcuts: const {
      SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
    },
    child: Actions(
      actions: {
        DismissIntent: CallbackAction<DismissIntent>(
          onInvoke: (_) => context.appRead.closeNowPlaying(),
        ),
      },
      child: FocusScope(node: _scope, child: const NowPlayingPage()),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final open = context.app.npOpen; // subscribe
    // Reduced motion: the page is simply there or not, with no slide and no
    // spring. The opaque page covers the browse layer completely.
    if (reduceMotion) {
      return open ? _page() : const SizedBox.shrink();
    }
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        if (_c.value == 0) return const SizedBox.shrink();
        final t = _c.status == AnimationStatus.reverse
            ? Curves.easeInCubic.transform(_c.value)
            : const SpringCurve(bounce: 0.04).transform(_c.value);
        return FractionalTranslation(
          translation: Offset(0, 1 - t),
          child: child,
        );
      },
      child: _page(),
    );
  }
}

// ───────────── Toast ─────────────

class ToastView extends StatelessWidget {
  const ToastView({super.key});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ValueListenableBuilder<String?>(
        valueListenable: toast,
        builder: (_, s, _) => Center(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            transitionBuilder: (c, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(
                position: Tween(
                  begin: const Offset(0, 0.5),
                  end: Offset.zero,
                ).animate(a),
                child: c,
              ),
            ),
            child: s == null
                ? const SizedBox.shrink()
                : Container(
                    key: ValueKey(s),
                    height: 36,
                    constraints: const BoxConstraints(maxWidth: 560),
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    decoration: squircle(
                      18,
                      color: const Color(0xFF2E2E33),
                      shadows: [
                        BoxShadow(
                          color: ba(0.4),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    // Shrink to the text: no alignment, or Container fills the whole row.
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: tx(s, 13, w: w700, c: const Color(0xFFF7F7F8)),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
