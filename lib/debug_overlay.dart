// Diagnostics overlay for on-TV debugging.
//
// Wraps the app (installed in main.dart's WidgetsApp builder). It reads keys
// globally through HardwareKeyboard, so it never takes focus away from D-pad
// navigation, and the panel itself is IgnorePointer so it can be drawn over
// anything without blocking taps.
//
// Toggle keys (remote friendly):
//   • F12 or INFO                        — press once
//   • MENU (context menu key) twice      — double press within 600 ms
//   • MENU held for 900 ms               — long press
// A single short MENU press still reaches the app; only the toggling gesture
// is swallowed.
//
// While debug mode is off this widget only keeps one key handler registered
// and builds a plain Stack around the child: no timers, no frame callbacks.

import 'dart:async';
import 'dart:io';
import 'dart:ui' show FramePhase;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'debug.dart';
import 'state.dart';
import 'tv.dart';
import 'tv/tv_now_playing.dart' show tvNowPlayingActive;
import 'version.dart';

class _FrameSample {
  const _FrameSample(this.atUs, this.buildMs, this.rasterMs);
  final int atUs;
  final double buildMs, rasterMs;
}

class DebugOverlay extends StatefulWidget {
  const DebugOverlay({super.key, required this.state, required this.child});

  final AppState state;
  final Widget child;

  @override
  State<DebugOverlay> createState() => _DebugOverlayState();
}

class _DebugOverlayState extends State<DebugOverlay> {
  final List<_FrameSample> _frames = <_FrameSample>[];
  Timer? _tick;
  Timer? _holdTimer;
  bool _menuHeld = false;
  bool _swallowMenuUp = false;
  DateTime? _lastMenuUp;
  bool _on = false;
  bool _observing = false;

  // Sampled once a second for the panel.
  double _fps = 0, _buildAvg = 0, _buildMax = 0, _rasterAvg = 0, _rasterMax = 0;

  @override
  void initState() {
    super.initState();
    debugEnabledNotifier.addListener(_onDebugChanged);
    HardwareKeyboard.instance.addHandler(_onKey);
    _on = debugEnabled;
    if (_on) _start();
  }

  @override
  void dispose() {
    debugEnabledNotifier.removeListener(_onDebugChanged);
    HardwareKeyboard.instance.removeHandler(_onKey);
    _stop();
    super.dispose();
  }

  void _onDebugChanged() {
    final on = debugEnabled;
    if (on == _on) return;
    _on = on;
    if (on) {
      _start();
    } else {
      _stop();
    }
    if (mounted) setState(() {});
  }

  void _start() {
    _frames.clear();
    if (!_observing) {
      _observing = true;
      SchedulerBinding.instance.addTimingsCallback(_onTimings);
    }
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !debugEnabled) return;
      _sample();
      setState(() {});
    });
  }

  void _stop() {
    if (_observing) {
      _observing = false;
      SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    }
    _tick?.cancel();
    _tick = null;
    _holdTimer?.cancel();
    _holdTimer = null;
    _menuHeld = false;
    _frames.clear();
    _fps = _buildAvg = _buildMax = _rasterAvg = _rasterMax = 0;
  }

  void _onTimings(List<FrameTiming> timings) {
    for (final t in timings) {
      _frames.add(
        _FrameSample(
          t.timestampInMicroseconds(FramePhase.vsyncStart),
          t.buildDuration.inMicroseconds / 1000.0,
          t.rasterDuration.inMicroseconds / 1000.0,
        ),
      );
    }
    // Keep two seconds at most so a paused timer can't grow the list.
    final cutoff = DateTime.now().microsecondsSinceEpoch - 3000000;
    while (_frames.isNotEmpty && _frames.first.atUs < cutoff) {
      _frames.removeAt(0);
    }
  }

  void _sample() {
    final nowUs = DateTime.now().microsecondsSinceEpoch;
    final from = nowUs - 1000000;
    var n = 0;
    var buildSum = 0.0, buildMax = 0.0, rasterSum = 0.0, rasterMax = 0.0;
    for (final f in _frames) {
      if (f.atUs < from) continue;
      n++;
      buildSum += f.buildMs;
      rasterSum += f.rasterMs;
      if (f.buildMs > buildMax) buildMax = f.buildMs;
      if (f.rasterMs > rasterMax) rasterMax = f.rasterMs;
    }
    _fps = n.toDouble();
    if (n > 0) {
      _buildAvg = buildSum / n;
      _rasterAvg = rasterSum / n;
      _buildMax = buildMax;
      _rasterMax = rasterMax;
    }
  }

  /// Global key handler. Returns true only for keys it consumed.
  bool _onKey(KeyEvent e) {
    final key = e.logicalKey;
    if (key == LogicalKeyboardKey.f12 || key == LogicalKeyboardKey.info) {
      // TV Now Playing: INFO is the remote's info/menu key and closes Now
      // Playing (handled by TvInput) — it must not toggle debug mode there.
      // F12 stays the debug toggle everywhere.
      if (key == LogicalKeyboardKey.info && tvLayout && tvNowPlayingActive) {
        return false;
      }
      if (e is KeyDownEvent) {
        toggleDebug(supportDir: AppState.supportDir());
        return true;
      }
      return e is KeyUpEvent;
    }
    if (key != LogicalKeyboardKey.contextMenu) return false;
    if (e is KeyDownEvent) {
      _menuHeld = true;
      _holdTimer?.cancel();
      _holdTimer = Timer(const Duration(milliseconds: 900), () {
        if (!_menuHeld) return;
        _menuHeld = false;
        _swallowMenuUp = true;
        toggleDebug(supportDir: AppState.supportDir());
      });
      return false;
    }
    if (e is KeyUpEvent) {
      _holdTimer?.cancel();
      final held = _menuHeld;
      _menuHeld = false;
      if (_swallowMenuUp) {
        _swallowMenuUp = false;
        return true;
      }
      if (held) {
        final now = DateTime.now();
        if (_lastMenuUp != null &&
            now.difference(_lastMenuUp!) < const Duration(milliseconds: 600)) {
          _lastMenuUp = null;
          toggleDebug(supportDir: AppState.supportDir());
          return true;
        }
        _lastMenuUp = now;
      }
    }
    return false;
  }

  List<String> _lines() {
    final s = widget.state;
    final out = <String>[];
    try {
      out.add(
        'DEBUG  JMusic $appVersion  ${Platform.operatingSystem} '
        '${Platform.operatingSystemVersion}',
      );
      out.add('keys   F12 / INFO · MENU×2 · hold MENU = toggle');
      out.add(
        'frame  ${_fps.toStringAsFixed(0)} fps  build '
        '${_buildAvg.toStringAsFixed(1)}/${_buildMax.toStringAsFixed(1)} ms  '
        'raster ${_rasterAvg.toStringAsFixed(1)}/${_rasterMax.toStringAsFixed(1)} ms',
      );
      final pi = ProcessInfo.currentRss;
      final peak = ProcessInfo.maxRss;
      out.add(
        'mem    rss ${(pi / (1 << 20)).toStringAsFixed(0)} MB  '
        'peak ${(peak / (1 << 20)).toStringAsFixed(0)} MB  '
        'frames ${_frames.length}',
      );
      final src = s.sources[s.sourceId];
      out.add(
        'page   ${s.path}${s.npOpen ? '  NP:${s.npTab.name}' : ''}  '
        'source=${s.sourceId}${src == null ? '' : ' (${src.info.name} '
                  '${src.info.version})'}',
      );
      if (s.hasQueue && s.track.ref != null) {
        final t = s.track;
        final d = s.playbackDuration;
        String fmt(double sec) {
          final v = sec.isFinite ? sec.clamp(0, 86400).toInt() : 0;
          return '${(v ~/ 60).toString().padLeft(2, '0')}:'
              '${(v % 60).toString().padLeft(2, '0')}';
        }

        out.add(
          'play   ${s.playing ? '▶' : '❚❚'} ${t.title} — ${t.artist} '
          '[${t.ref?.source}:${t.ref?.id}]  ${fmt(s.position)}/${fmt(d)}  '
          'q ${s.index + 1}/${s.queue.length}',
        );
      } else {
        out.add('play   (nothing queued)');
      }
      final cfg = s.mcpConfig.toJson();
      final endpoint =
          '${cfg['lan'] == true ? 'LAN' : 'local'} '
          '${s.mcpConfig.endpointUrl}';
      out.add(
        'mcp    ${s.mcp.running ? 'running' : 'stopped'}  $endpoint  '
        '${s.mcp.error == null ? '' : 'err=${s.mcp.error} '}'
        'sessions=${s.mcp.sessionCount}  '
        'lazy=${cfg['lazyLoading']} ro=${cfg['readOnly']} '
        'auth=${cfg['requireAuth']}',
      );
      final names = <String>[
        for (final p in s.plugins) '${p.info.id}@${p.info.version}',
      ];
      out.add(
        'plugin ${s.plugins.length} on / ${s.disabledPlugins.length} off'
        '${s.pluginsLoaded ? '' : ' (loading)'}'
        '${s.pluginErrors.isEmpty ? '' : ' / ${s.pluginErrors.length} failed'}  '
        '${names.isEmpty ? '' : names.join(', ')}',
      );
      final net = debugNetRecent;
      out.add(
        'net    inflight $debugInflight${net.isEmpty ? '' : '  last: ${net.last}'}',
      );
      if (lastError != null) {
        final at = lastErrorAt?.toIso8601String() ?? '';
        out.add('error  [$at] $lastError');
      }
      final path = debugLogFilePath;
      out.add(
        'log    ${debugRing.length}/$debugRingCapacity  file: ${path ?? '-'}',
      );
      final ring = debugRing;
      final from = ring.length > 10 ? ring.length - 10 : 0;
      for (var i = from; i < ring.length; i++) {
        out.add('  ${ring[i].line}');
      }
    } catch (e) {
      out.add('debug overlay error: $e');
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (_on)
          Positioned(
            left: 10,
            top: 10,
            child: IgnorePointer(
              child: MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.noScaling),
                child: DebugPanel(lines: _lines()),
              ),
            ),
          ),
      ],
    );
  }
}

/// The overlay panel itself: a compact, translucent, non-interactive block of
/// monospace lines. Public so it can be widget-tested without an AppState.
class DebugPanel extends StatelessWidget {
  const DebugPanel({super.key, required this.lines});

  final List<String> lines;

  static const _bg = Color(0xB3000000);
  static const _fg = Color(0xFFE8E8E8);

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: _bg,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: DefaultTextStyle(
            style: const TextStyle(
              color: _fg,
              fontSize: 11,
              height: 1.28,
              fontFamily: 'monospace',
              fontFamilyFallback: ['RobotoMono', 'DroidSansMono', 'sans-serif'],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final line in lines)
                  Text(
                    line,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
