import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'analytics.dart';
import 'binding.dart';
import 'bundled_plugins.dart';
import 'cover_color.dart';
import 'debug.dart';
import 'debug_net.dart';
import 'debug_overlay.dart';
import 'global_shortcuts.dart';
import 'l10n/l10n.dart';
import 'log.dart';
import 'mcp/tools_ui.dart' show mcpBackHandler;
import 'motion.dart';
import 'music/player.dart';
import 'media_session.dart';
import 'net/proxy.dart';
import 'pages/now_playing.dart' show closeQueueSheet;
import 'provision.dart';
import 'pages/plugin_ui.dart' show closePluginDialog;
import 'pages/source_switcher.dart' show closeSourceSwitcher;
import 'ui.dart' show closeMenu, closeDialogCard;
import 'shell.dart';
import 'shortcuts.dart';
import 'state.dart';
import 'storage_permission.dart';
import 'track_notification.dart';
import 'tv.dart';
import 'tv/tv_now_playing.dart'
    show hideTvControls, hideTvExitHint, showTvExitHint, tvExitHintShown;
import 'tv_input.dart';
import 'updater.dart';
import 'version.dart';
import 'theme.dart';

Future<void> main() async {
  AppBinding.init();
  // Android has no HOME/APPDATA, so resolve the app directories before AppLog or AppState touch them.
  if (Platform.isAndroid) {
    AppState.androidSupportDir = (await getApplicationSupportDirectory()).path;
    AppState.androidCacheDir = (await getApplicationCacheDirectory()).path;
  }
  // Open the log first so errors during later initialization are recorded too
  AppLog.init(p.join(AppState.supportDir(), 'logs'));
  AppLog.captureErrors();
  // Debug mode is off unless prefs.json says otherwise; see lib/debug.dart.
  initDebug(supportDir: AppState.supportDir());
  // TV defaults to reduced motion; the setting is stored in prefs.json.
  loadMotionPrefs(AppState.supportDir());
  AppLog.write(
    'I',
    'YesPlayMusic $appVersion starting (${Platform.operatingSystem} '
        '${Platform.operatingSystemVersion}）',
  );
  // Network covers etc. also use the system proxy (HttpClient doesn't read macOS proxy settings itself).
  HttpOverrides.global = _AppHttpOverrides(systemProxy());
  AudioEngine.init();
  // The home page date line is formatted with DateFormat for the UI language, so load date data for all locales first
  await initializeDateFormatting();
  // Hydrate previously extracted cover colors from disk so cached covers hit synchronously on launch.
  CoverColors.instance.initDiskCache(
    p.join(AppState.resolvedCacheRoot(), 'cover_colors.json'),
  );
  // Precompute the dominant color of every cover (48×48 thumbnails, tens of ms) so pages get colors synchronously without flicker
  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  await CoverColors.instance.preload(
    manifest
        .listAssets()
        .where((a) => a.startsWith('assets/covers/') && a.endsWith('.jpg'))
        .map((a) => a.substring('assets/covers/'.length, a.length - 4)),
  );
  // Install the plugins bundled in the APK (NetEase source + no-login fallback) before
  // the app state reads prefs.json, so a fresh TV install starts on the NetEase source
  // without needing GitHub access.
  // Resolve the TV layout early and seed TV-only plugin defaults (lossless audio).
  try {
    await seedTvPluginDefaults(supportDir: AppState.supportDir());
  } catch (e) {
    AppLog.write('E', 'tv plugin defaults: $e');
  }
  try {
    final bundled = await installBundledPlugins(
      supportDir: AppState.supportDir(),
    );
    if (bundled.installed.isNotEmpty || bundled.failed.isNotEmpty) {
      AppLog.write(
        bundled.failed.isEmpty ? 'I' : 'W',
        'bundled plugins: installed=${bundled.installed} kept=${bundled.kept} '
        'failed=${bundled.failed} default=${bundled.defaultSource}',
      );
    }
  } catch (e) {
    AppLog.write('E', 'bundled plugins: $e');
  }
  // Settings pushed over adb (e.g. the NetEase cookie) are applied before the plugins load.
  await applyProvisioning(supportDir: AppState.supportDir());
  // Provisioning may have forced the TV layout on a box that doesn't report
  // itself as a television; apply the TV defaults to it as well.
  try {
    await seedLosslessPluginDefault(supportDir: AppState.supportDir());
  } catch (e) {
    AppLog.write('E', 'tv plugin defaults: $e');
  }
  runApp(const YesPlayMusic());
}

/// Keeps the process alive when the back gesture reaches the root page.
const _window = MethodChannel('yesplaymusic/window');

/// Android sends the back gesture here because the app has no Navigator routes.
const _back = MethodChannel('yesplaymusic/back');

class _AppHttpOverrides extends HttpOverrides {
  _AppHttpOverrides(this.proxy);
  final HttpProxy? proxy;

  // Some image hosts reject requests with "Dart" in the UA and return 403. Adding
  // User-Agent in the headers only appends to the default value, so replace the client's userAgent instead.
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final c = super.createHttpClient(context)..userAgent = 'YesPlayMusic';
    if (proxy != null) c.findProxy = proxy!.findProxy;
    // Reports requests to debug mode; a pass-through when it is off.
    return debugWrapHttpClient(c);
  }
}

class YesPlayMusic extends StatefulWidget {
  const YesPlayMusic({super.key});

  @override
  State<YesPlayMusic> createState() => _YesPlayMusicState();
}

class _YesPlayMusicState extends State<YesPlayMusic>
    with WidgetsBindingObserver {
  final state = AppState();
  late int _swatch = state.swatch;
  late String _lang = state.lang;
  late final _keys = ShortcutHandler(state);
  late final _globalKeys = GlobalShortcutService(state);
  late final _media = MediaSession(state);
  late final _notifications = TrackNotificationService(state);
  late final TvInput _tvInput;
  late final AppLifecycleListener _lifecycle;

  /// Deadline of the TV "press Back again to exit" window set when Back
  /// from the home page opens Now Playing (see [handleBack]).
  DateTime? _tvExitDeadline;

  /// Hides the exit hint when its 3 s window ends, so the text never promises
  /// an exit that Back no longer performs.
  Timer? _tvExitTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    state.addListener(_onState);
    _keys.attach();
    _globalKeys.attach();
    _media.attach();
    _notifications.attach();
    // TV remote: D-pad navigation plus long-press prev / next / play-pause.
    _tvInput = installTvInput(
      onPrev: () => state.prev(restart: false),
      onNext: () => state.next(),
      onTogglePlay: state.togglePlay,
    );
    // The back gesture arrives from MainActivity and is answered by handleBack()
    _back.setMethodCallHandler((call) async {
      if (call.method != 'back') return null;
      return handleBack();
    });
    // MCP press_key("back") runs the same handler as the remote's Back button.
    mcpBackHandler = handleBack;
    // Android 13+ hides the playback notification until notifications are allowed
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => ensureNotificationPermission(),
    );
    // Refetch the library when the window comes back to the front (a song may have just been liked in the official client)
    _lifecycle = AppLifecycleListener(
      onResume: state.onAppResume,
      onExitRequested: () async {
        await _globalKeys.detach();
        await state.flushPlayerState().timeout(
          const Duration(seconds: 2),
          onTimeout: () {},
        );
        await Analytics.instance.flush(timeout: const Duration(seconds: 2));
        return AppExitResponse.exit;
      },
    );
    state.initLocalLibrary();
    state.loadPlugins();
    state.startMcpIfEnabled();
    Updater.instance.start();
    Analytics.instance.start(snapshot: state.analyticsSnapshot);
  }

  /// Theme colors are globals; const widgets don't rebuild on their own.
  /// We used to remount the whole tree with a key, which replayed the pages' entrance animations;
  /// now every element is marked for rebuild in place, keeping state and animations.
  void _onState() {
    final swatchChanged = state.swatch != _swatch;
    final langChanged = state.lang != _lang;
    if (!swatchChanged && !langChanged) return;
    _swatch = state.swatch;
    _lang = state.lang;
    if (swatchChanged) state.applyTheme();
    if (langChanged) setState(() {});
    void mark(Element e) {
      e.markNeedsBuild();
      e.visitChildren(mark);
    }

    (context as Element).visitChildren(mark);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    state.removeListener(_onState);
    _keys.detach();
    _globalKeys.detach();
    _media.detach();
    _notifications.detach();
    _tvInput.dispose();
    _tvExitTimer?.cancel();
    if (mcpBackHandler == handleBack) mcpBackHandler = null;
    _lifecycle.dispose();
    state.dispose();
    super.dispose();
  }

  /// The app keeps its own page stack instead of Navigator routes: close Now
  /// Playing, then walk the stack. Returns false when already at the root, which
  /// lets Android send the task to the background instead of finishing it.
  Future<bool> handleBack() async {
    if (closePluginDialog()) return true;
    if (closeSourceSwitcher()) return true;
    if (closeMenu()) return true;
    if (closeDialogCard()) return true;
    if (closeQueueSheet()) return true;
    // TV exit hint: it is only raised when Back from the home page opened Now
    // Playing, and the page drops it as soon as the user does anything else.
    // A second Back inside the window leaves the app (return false → task to
    // background); after the window it just closes Now Playing.
    if (tvExitHintShown) {
      final deadline = _tvExitDeadline;
      _tvExitDeadline = null;
      _tvExitTimer?.cancel();
      _tvExitTimer = null;
      hideTvExitHint();
      if (deadline != null && DateTime.now().isBefore(deadline)) {
        hideTvControls();
        return false;
      }
      if (state.npOpen) {
        state.closeNowPlaying();
        return true;
      }
    }
    // TV Now Playing: Back hides the controls overlay (or drops a lyric pick) before closing the page.
    if (hideTvControls()) return true;
    if (state.npOpen) {
      state.closeNowPlaying();
      return true;
    }
    if (state.canBack) {
      state.back();
      return true;
    }
    // TV home root: Back does not leave the app right away. It opens Now
    // Playing with a gray "press Back again to exit" hint (3 s window).
    if (tvLayout && state.path == '/home' && state.hasQueue) {
      _tvExitDeadline = DateTime.now().add(const Duration(seconds: 3));
      _tvExitTimer?.cancel();
      _tvExitTimer = Timer(const Duration(seconds: 3), () {
        _tvExitTimer = null;
        _tvExitDeadline = null;
        hideTvExitHint();
      });
      showTvExitHint();
      state.openNowPlaying();
      return true;
    }
    _tvExitDeadline = null;
    hideTvExitHint();
    return false;
  }

  @override
  Future<bool> didPopRoute() async {
    if (await handleBack()) return true;
    if (mobileLayout) {
      await _window.invokeMethod<void>('moveToBack');
      return true;
    }
    return false;
  }

  @override
  void didChangePlatformBrightness() {
    state.setSystemDark(
      WidgetsBinding.instance.platformDispatcher.platformBrightness ==
          Brightness.dark,
    );
  }

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      title: 'JMusic',
      color: const Color(0xFF0B0B0D),
      debugShowCheckedModeBanner: false,
      locale: state.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localeListResolutionCallback: resolveAppLocale,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      builder: (context, _) {
        syncGlobalL10n(context);
        return ListenableBuilder(
          listenable: state,
          builder: (context, _) {
            state.applyTheme();
            return KeyedSubtree(
              child: AppScope(
                state: state,
                child: DebugOverlay(
                  state: state,
                  child: DefaultTextStyle(
                    style: ts(14),
                    child: AppMenuBar(
                      app: state,
                      child: Overlay(
                        initialEntries: [
                          OverlayEntry(builder: (_) => const Shell()),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
