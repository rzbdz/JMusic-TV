// Audio pipeline tuning: how much libmpv buffers ahead while streaming, how
// many upcoming tracks get their stream URL resolved / audio downloaded early,
// and the reconnect behaviour for dropped CDN connections.
//
// The values live in prefs.json under "audioPerf" (a JSON object). Missing or
// invalid fields fall back to the platform defaults, so older prefs files and
// partially written objects always produce a usable tuning.

import 'dart:io' show Platform;

class AudioTuning {
  const AudioTuning({
    this.readAheadSecs = defaultReadAheadSecs,
    this.maxBufferMB = defaultMaxBufferMB,
    this.backBufferMB = defaultBackBufferMB,
    this.prefetchUrls = defaultPrefetchUrls,
    this.prefetchAudio = defaultPrefetchAudio,
    this.audioBufferMs = defaultAudioBufferMs,
    this.networkTimeoutSecs = defaultNetworkTimeoutSecs,
    this.reconnect = true,
  });

  /// mpv `--cache-secs`: how many seconds ahead the demuxer cache may grow
  /// while a track plays. (Playback still starts after ~1 s of audio thanks to
  /// `--demuxer-readahead-secs=1`; the cache fills up in the background, so a
  /// short network hiccup, CDN stall or Wi-Fi power-save gap never empties it.)
  final int readAheadSecs;

  /// mpv `--demuxer-max-bytes`, MiB: hard RAM cap for the forward cache.
  final int maxBufferMB;

  /// mpv `--demuxer-max-back-bytes`, MiB: how much already-played audio keeps
  /// the cache for instant small seeks.
  final int backBufferMB;

  /// How many upcoming queue entries get their stream URL resolved ahead of
  /// time (so "next" opens without waiting for the plugin's network round trip).
  final int prefetchUrls;

  /// How many upcoming queue entries are downloaded into the disk cache (the
  /// next one can then be queued in mpv for true gapless playback).
  final int prefetchAudio;

  /// mpv `--audio-buffer`, milliseconds. The audio output buffer absorbs short
  /// main-thread / decoder / scheduler stalls on the TV.
  final int audioBufferMs;

  /// mpv `--network-timeout`, seconds. media_kit's default of 5 s gives up on
  /// a slow CDN or proxy far too early.
  final int networkTimeoutSecs;

  /// ffmpeg HTTP reconnect for dropped connections
  /// (`--stream-lavf-o=reconnect=...`).
  final bool reconnect;

  static const int defaultReadAheadSecs = 60;
  static const int defaultMaxBufferMB = 48;
  static const int defaultBackBufferMB = 8;
  static const int defaultPrefetchUrls = 3;
  static const int defaultPrefetchAudio = 3;
  static const int defaultAudioBufferMs = 400;
  static const int defaultNetworkTimeoutSecs = 20;

  static const int minReadAheadSecs = 10, maxReadAheadSecs = 600;
  static const int minBufferMB = 8, maxBufferLimitMB = 256;
  static const int minBackBufferMB = 0, maxBackBufferMB = 128;
  static const int maxPrefetch = 6;
  static const int minAudioBufferMs = 0, maxAudioBufferMs = 2000;
  static const int minNetworkTimeoutSecs = 5, maxNetworkTimeoutSecs = 120;

  /// Platform defaults. Android (phones and TVs) gets a bigger cushion than
  /// desktop: the TV's network path and CPU are the weak links, and a minute
  /// of audio is only a few megabytes.
  factory AudioTuning.forPlatform({bool? android}) {
    final isAndroid = android ?? Platform.isAndroid;
    if (!isAndroid) return const AudioTuning();
    return const AudioTuning(
      readAheadSecs: 150,
      maxBufferMB: 48,
      backBufferMB: 8,
      prefetchUrls: 3,
      prefetchAudio: 3,
      audioBufferMs: 500,
      networkTimeoutSecs: 30,
    );
  }

  /// Reads a tuning from the `audioPerf` prefs object, falling back to
  /// [fallback] (platform defaults) for missing or invalid fields.
  factory AudioTuning.fromPrefs(
    Map<String, Object?>? raw, {
    AudioTuning? fallback,
  }) {
    final f = fallback ?? AudioTuning.forPlatform();
    if (raw == null) return f;
    int intOf(String key, int dflt, int lo, int hi) {
      final v = raw[key];
      if (v is num && v.isFinite) return v.round().clamp(lo, hi);
      if (v is String) {
        final n = int.tryParse(v);
        if (n != null) return n.clamp(lo, hi);
      }
      return dflt;
    }

    bool boolOf(String key, bool dflt) {
      final v = raw[key];
      return v is bool ? v : dflt;
    }

    return AudioTuning(
      readAheadSecs: intOf(
        'readAheadSecs',
        f.readAheadSecs,
        minReadAheadSecs,
        maxReadAheadSecs,
      ),
      maxBufferMB: intOf(
        'maxBufferMB',
        f.maxBufferMB,
        minBufferMB,
        maxBufferLimitMB,
      ),
      backBufferMB: intOf(
        'backBufferMB',
        f.backBufferMB,
        minBackBufferMB,
        maxBackBufferMB,
      ),
      prefetchUrls: intOf('prefetchUrls', f.prefetchUrls, 0, maxPrefetch),
      prefetchAudio: intOf('prefetchAudio', f.prefetchAudio, 0, maxPrefetch),
      audioBufferMs: intOf(
        'audioBufferMs',
        f.audioBufferMs,
        minAudioBufferMs,
        maxAudioBufferMs,
      ),
      networkTimeoutSecs: intOf(
        'networkTimeoutSecs',
        f.networkTimeoutSecs,
        minNetworkTimeoutSecs,
        maxNetworkTimeoutSecs,
      ),
      reconnect: boolOf('reconnect', f.reconnect),
    );
  }

  Map<String, Object?> toJson() => {
    'readAheadSecs': readAheadSecs,
    'maxBufferMB': maxBufferMB,
    'backBufferMB': backBufferMB,
    'prefetchUrls': prefetchUrls,
    'prefetchAudio': prefetchAudio,
    'audioBufferMs': audioBufferMs,
    'networkTimeoutSecs': networkTimeoutSecs,
    'reconnect': reconnect,
  };

  AudioTuning copyWith({
    int? readAheadSecs,
    int? maxBufferMB,
    int? backBufferMB,
    int? prefetchUrls,
    int? prefetchAudio,
    int? audioBufferMs,
    int? networkTimeoutSecs,
    bool? reconnect,
  }) => AudioTuning(
    readAheadSecs: (readAheadSecs ?? this.readAheadSecs).clamp(
      minReadAheadSecs,
      maxReadAheadSecs,
    ),
    maxBufferMB: (maxBufferMB ?? this.maxBufferMB).clamp(
      minBufferMB,
      maxBufferLimitMB,
    ),
    backBufferMB: (backBufferMB ?? this.backBufferMB).clamp(
      minBackBufferMB,
      maxBackBufferMB,
    ),
    prefetchUrls: (prefetchUrls ?? this.prefetchUrls).clamp(0, maxPrefetch),
    prefetchAudio: (prefetchAudio ?? this.prefetchAudio).clamp(0, maxPrefetch),
    audioBufferMs: (audioBufferMs ?? this.audioBufferMs).clamp(
      minAudioBufferMs,
      maxAudioBufferMs,
    ),
    networkTimeoutSecs: (networkTimeoutSecs ?? this.networkTimeoutSecs).clamp(
      minNetworkTimeoutSecs,
      maxNetworkTimeoutSecs,
    ),
    reconnect: reconnect ?? this.reconnect,
  );

  /// mpv options applied before the first stream opens (all are runtime
  /// properties, so `setProperty` takes effect for the next opened file).
  ///
  /// Notes:
  /// - `cache-on-disk=no`: media_kit turns it on; on Android it writes into a
  ///   cache dir picked by mpv (often not writable inside the app sandbox) and
  ///   adds disk I/O. We only need RAM here; whole files are cached separately
  ///   by the app's own disk cache.
  /// - `demuxer-readahead-secs=1`: keep time-to-first-audio short; the bigger
  ///   window comes from `cache-secs`, which mpv fills while playing.
  /// - `prefetch-playlist=yes`: mpv pre-opens the gapless next entry too.
  Map<String, String> mpvProperties() => {
    'cache': 'yes',
    'cache-on-disk': 'no',
    'cache-secs': '$readAheadSecs',
    'demuxer-readahead-secs': '1',
    'demuxer-max-bytes': '${maxBufferMB << 20}',
    'demuxer-max-back-bytes': '${backBufferMB << 20}',
    'network-timeout': '$networkTimeoutSecs',
    'audio-buffer': (audioBufferMs / 1000).toStringAsFixed(2),
    'prefetch-playlist': 'yes',
    'audio-exclusive': 'no',
    'gapless-audio': 'weak',
    if (reconnect)
      'stream-lavf-o':
          'reconnect=1,reconnect_streamed=1,'
          'reconnect_on_network_error=1,reconnect_delay_max=5',
  };

  @override
  bool operator ==(Object other) =>
      other is AudioTuning &&
      other.readAheadSecs == readAheadSecs &&
      other.maxBufferMB == maxBufferMB &&
      other.backBufferMB == backBufferMB &&
      other.prefetchUrls == prefetchUrls &&
      other.prefetchAudio == prefetchAudio &&
      other.audioBufferMs == audioBufferMs &&
      other.networkTimeoutSecs == networkTimeoutSecs &&
      other.reconnect == reconnect;

  @override
  int get hashCode => Object.hash(
    readAheadSecs,
    maxBufferMB,
    backBufferMB,
    prefetchUrls,
    prefetchAudio,
    audioBufferMs,
    networkTimeoutSecs,
    reconnect,
  );
}
