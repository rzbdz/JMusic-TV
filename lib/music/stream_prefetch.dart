// Resolves the stream URLs of the next few queue entries ahead of time, in
// parallel, independently of the full-audio disk-cache downloads.
//
// Why: getting a playable URL means a round trip through the QuickJS plugin
// (a plugin API call, signature check, sometimes a mirror probe). Doing that when the
// user presses "next" adds that latency before libmpv even starts opening the
// stream. Resolving the next few URLs right after a track opens makes skipping
// and natural track changes open (almost) immediately.
//
// This class only holds URLs in memory (small) and forgets them after [ttl],
// because signed CDN URLs expire. Completed URLs are handed out once by
// [take]/[takeOrWait]; [peek] lets the disk-cache pump reuse one without
// consuming it. Failures are silent: the normal playback path resolves the URL
// again if it is really needed.

import 'dart:async';

import 'models.dart';

/// Resolves a playable stream for one queue entry (usually `sources.stream`).
typedef StreamResolver = Future<AudioStream> Function();

class PrefetchTarget {
  const PrefetchTarget({
    required this.key,
    required this.source,
    required this.resolve,
    this.gen = 0,
  });

  /// Track key (queue identity); also the lookup key for [StreamPrefetcher].
  final String key;

  /// Source id, so a source's entries can be dropped when its cache is cleared.
  final String source;

  /// Bumped by the app when a source's stream URLs are invalidated; entries
  /// with an older generation are discarded.
  final int gen;

  final StreamResolver resolve;
}

class PrefetchedStream {
  const PrefetchedStream({
    required this.stream,
    required this.source,
    required this.at,
    required this.gen,
  });

  final AudioStream stream;
  final String source;
  final DateTime at;
  final int gen;
}

class StreamPrefetcher {
  StreamPrefetcher({
    this.ttl = const Duration(minutes: 10),
    int concurrency = 2,
    DateTime Function()? now,
    this.maxTargets = 6,
  }) : _concurrency = concurrency.clamp(1, 8),
       _now = now ?? DateTime.now;

  /// How long a resolved URL stays usable. Signed CDN URLs typically live
  /// ~20 minutes; 10 keeps a safe margin.
  final Duration ttl;

  /// Upper bound on wanted entries kept per [update].
  final int maxTargets;

  final DateTime Function() _now;

  int _concurrency;

  /// How many resolutions may run at once.
  int get concurrency => _concurrency;
  set concurrency(int v) {
    final next = v.clamp(1, 8);
    if (next == _concurrency) return;
    _concurrency = next;
    _pump();
  }

  /// Wanted targets in priority order (insertion-ordered map).
  final Map<String, PrefetchTarget> _wanted = {};
  final Map<String, PrefetchedStream> _ready = {};
  final Map<String, _Pending> _pending = {};

  /// Keys (`key\u0000source\u0000gen`) whose resolution failed since the last
  /// [update], so the pump does not retry them in a tight loop.
  final Set<String> _failed = {};

  static String _id(PrefetchTarget t) =>
      '${t.key}\u0000${t.source}\u0000${t.gen}';

  /// Bumped by [clear]; completions from an older epoch are dropped.
  int _epoch = 0;

  int get readyCount => _ready.length;
  int get pendingCount => _pending.length;

  /// Lightweight counters for debugging; never used for decisions.
  int hits = 0, misses = 0, resolved = 0, failed = 0, discarded = 0;

  bool _expired(PrefetchedStream e) => _now().difference(e.at) >= ttl;

  /// Replaces the desired set with [targets] (highest priority first). Entries
  /// that are no longer wanted, belong to another source/generation or have
  /// expired are dropped immediately; missing ones start resolving up to
  /// [concurrency] at a time.
  void update(List<PrefetchTarget> targets) {
    final next = <String, PrefetchTarget>{};
    for (final t in targets) {
      if (next.length >= maxTargets) break;
      next.putIfAbsent(t.key, () => t);
    }
    _wanted
      ..clear()
      ..addAll(next);
    // A new wanted set is also the signal to retry whatever failed before.
    _failed.clear();
    _ready.removeWhere((key, e) {
      final w = _wanted[key];
      return w == null || w.source != e.source || w.gen != e.gen || _expired(e);
    });
    _pending.removeWhere((key, p) {
      final w = _wanted[key];
      return w == null || w.source != p.target.source || w.gen != p.target.gen;
    });
    _pump();
  }

  /// Drops everything (e.g. playback stopped or caches were cleared).
  void clear() {
    _epoch++;
    _wanted.clear();
    _ready.clear();
    _pending.clear();
    _failed.clear();
  }

  /// Drops entries (ready and pending) whose key and source match [test].
  void removeWhere(bool Function(String key, String source) test) {
    _ready.removeWhere((key, e) => test(key, e.source));
    _pending.removeWhere((key, p) => test(key, p.target.source));
    _wanted.removeWhere((key, t) => test(key, t.source));
    _failed.removeWhere((id) {
      final parts = id.split('\u0000');
      return parts.length == 3 && test(parts[0], parts[1]);
    });
  }

  /// A ready URL without consuming it; null when missing, expired or stale.
  PrefetchedStream? peek(String key) {
    final e = _ready[key];
    if (e == null) return null;
    final w = _wanted[key];
    if (_expired(e) ||
        (w != null && (w.source != e.source || w.gen != e.gen))) {
      _ready.remove(key);
      return null;
    }
    return e;
  }

  /// Consumes a ready URL. Returns null (and counts a miss) when none is ready.
  AudioStream? take(String key) {
    final e = peek(key);
    if (e == null) {
      misses++;
      return null;
    }
    _ready.remove(key);
    hits++;
    return e.stream;
  }

  /// Consumes a ready URL, or waits for one that is currently being resolved.
  /// Returns null right away when the key is neither ready nor in flight.
  Future<AudioStream?> takeOrWait(String key) async {
    final e = peek(key);
    if (e != null) {
      _ready.remove(key);
      hits++;
      return e.stream;
    }
    final p = _pending[key];
    if (p == null) {
      misses++;
      return null;
    }
    final s = await p.future;
    if (s == null) {
      misses++;
      return null;
    }
    _ready.remove(key);
    hits++;
    return s;
  }

  /// Returns a stream URL for [target], reusing a ready or in-flight
  /// resolution, or starting one right away (not subject to [concurrency];
  /// callers that need a URL now use this). The result is kept in the ready
  /// set so later prefetch passes and playback reuse the same URL; failures
  /// return null.
  Future<AudioStream?> resolve(PrefetchTarget target) {
    final e = _ready[target.key];
    if (e != null &&
        e.source == target.source &&
        e.gen == target.gen &&
        !_expired(e)) {
      return Future.value(e.stream);
    }
    final p = _pending[target.key];
    if (p != null &&
        p.target.source == target.source &&
        p.target.gen == target.gen) {
      return p.future;
    }
    _wanted[target.key] = target;
    _failed.remove(_id(target));
    _start(target);
    return _pending[target.key]!.future;
  }

  /// Whether [key] is currently being resolved.
  bool isLoading(String key) => _pending.containsKey(key);

  /// Completes when any in-flight resolution for [key] finishes (for tests and
  /// diagnostics). Empty future when nothing is running for it.
  Future<void>? pending(String key) => _pending[key]?.future.then((_) {});

  void _pump() {
    if (_pending.length >= _concurrency) return;
    for (final t in _wanted.values.toList(growable: false)) {
      if (_pending.length >= _concurrency) break;
      if (_pending.containsKey(t.key)) continue;
      if (_failed.contains(_id(t))) continue;
      final ready = _ready[t.key];
      if (ready != null &&
          ready.source == t.source &&
          ready.gen == t.gen &&
          !_expired(ready)) {
        continue;
      }
      _start(t);
    }
  }

  void _start(PrefetchTarget t) {
    final epoch = _epoch;
    final p = _Pending(t);
    _pending[t.key] = p;
    Future<AudioStream>.sync(t.resolve)
        .then(
          (s) {
            resolved++;
            if (epoch == _epoch && _isCurrent(t)) {
              _ready[t.key] = PrefetchedStream(
                stream: s,
                source: t.source,
                at: _now(),
                gen: t.gen,
              );
            } else {
              discarded++;
            }
            p.complete(s);
          },
          onError: (Object _) {
            failed++;
            _failed.add(_id(t));
            p.complete(null);
          },
        )
        .whenComplete(() {
          if (identical(_pending[t.key], p)) _pending.remove(t.key);
          if (epoch == _epoch) _pump();
        });
  }

  bool _isCurrent(PrefetchTarget t) {
    final w = _wanted[t.key];
    return w != null && w.source == t.source && w.gen == t.gen;
  }
}

class _Pending {
  _Pending(this.target);

  final PrefetchTarget target;
  final Completer<AudioStream?> _c = Completer<AudioStream?>();

  Future<AudioStream?> get future => _c.future;

  void complete(AudioStream? v) {
    if (!_c.isCompleted) _c.complete(v);
  }
}
