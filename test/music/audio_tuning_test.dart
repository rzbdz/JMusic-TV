import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/music/audio_tuning.dart';

void main() {
  test('platform defaults: Android/TV gets a bigger cushion than desktop', () {
    final tv = AudioTuning.forPlatform(android: true);
    final desktop = AudioTuning.forPlatform(android: false);
    expect(tv.readAheadSecs, 150);
    expect(tv.audioBufferMs, 500);
    expect(tv.networkTimeoutSecs, 30);
    expect(desktop.readAheadSecs, AudioTuning.defaultReadAheadSecs);
    expect(desktop.audioBufferMs, AudioTuning.defaultAudioBufferMs);
    expect(tv.maxBufferMB, desktop.maxBufferMB);
    expect(tv.reconnect, isTrue);
    expect(tv.prefetchUrls, 3);
  });

  test('mpv properties encode the tuning', () {
    const t = AudioTuning(
      readAheadSecs: 120,
      maxBufferMB: 32,
      backBufferMB: 4,
      audioBufferMs: 250,
      networkTimeoutSecs: 25,
    );
    final p = t.mpvProperties();
    expect(p['cache'], 'yes');
    expect(p['cache-on-disk'], 'no');
    expect(p['cache-secs'], '120');
    // Short time-to-first-audio; the cushion comes from cache-secs.
    expect(p['demuxer-readahead-secs'], '1');
    expect(p['demuxer-max-bytes'], '${32 << 20}');
    expect(p['demuxer-max-back-bytes'], '${4 << 20}');
    expect(p['network-timeout'], '25');
    expect(p['audio-buffer'], '0.25');
    expect(p['prefetch-playlist'], 'yes');
    expect(p['audio-exclusive'], 'no');
    expect(p['gapless-audio'], 'weak');
    expect(
      p['stream-lavf-o'],
      'reconnect=1,reconnect_streamed=1,'
      'reconnect_on_network_error=1,reconnect_delay_max=5',
    );
  });

  test('reconnect can be turned off', () {
    const t = AudioTuning(reconnect: false);
    expect(t.mpvProperties().containsKey('stream-lavf-o'), isFalse);
  });

  test('fromPrefs: null or garbage falls back to platform defaults', () {
    final f = AudioTuning.forPlatform(android: true);
    expect(AudioTuning.fromPrefs(null, fallback: f), f);
    expect(AudioTuning.fromPrefs({}, fallback: f), f);
    expect(
      AudioTuning.fromPrefs({
        'readAheadSecs': 'nope',
        'maxBufferMB': true,
        'reconnect': 'yes',
      }, fallback: f),
      f,
    );
  });

  test('fromPrefs: reads, coerces and clamps values', () {
    final t = AudioTuning.fromPrefs({
      'readAheadSecs': 9999,
      'maxBufferMB': '64',
      'backBufferMB': 4.4,
      'prefetchUrls': -3,
      'prefetchAudio': 99,
      'audioBufferMs': 0,
      'networkTimeoutSecs': 2,
      'reconnect': false,
    });
    expect(t.readAheadSecs, AudioTuning.maxReadAheadSecs);
    expect(t.maxBufferMB, 64);
    expect(t.backBufferMB, 4);
    expect(t.prefetchUrls, 0);
    expect(t.prefetchAudio, AudioTuning.maxPrefetch);
    expect(t.audioBufferMs, AudioTuning.minAudioBufferMs);
    expect(t.networkTimeoutSecs, AudioTuning.minNetworkTimeoutSecs);
    expect(t.reconnect, isFalse);
  });

  test('toJson round-trips through fromPrefs', () {
    const t = AudioTuning(
      readAheadSecs: 240,
      maxBufferMB: 96,
      backBufferMB: 16,
      prefetchUrls: 4,
      prefetchAudio: 2,
      audioBufferMs: 750,
      networkTimeoutSecs: 45,
      reconnect: false,
    );
    expect(AudioTuning.fromPrefs(t.toJson()), t);
  });

  test('copyWith clamps into range', () {
    const t = AudioTuning();
    final u = t.copyWith(
      readAheadSecs: 1,
      maxBufferMB: 100000,
      prefetchUrls: 100,
      audioBufferMs: -5,
    );
    expect(u.readAheadSecs, AudioTuning.minReadAheadSecs);
    expect(u.maxBufferMB, AudioTuning.maxBufferLimitMB);
    expect(u.prefetchUrls, AudioTuning.maxPrefetch);
    expect(u.audioBufferMs, AudioTuning.minAudioBufferMs);
    expect(u.networkTimeoutSecs, t.networkTimeoutSecs);
  });
}
