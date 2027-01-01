import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/music/stream_prefetch.dart';

m.AudioStream _stream(String url) => m.AudioStream(url: url, type: 'mp3');

void main() {
  PrefetchTarget target(
    String key,
    Future<m.AudioStream> Function() resolve, {
    String source = 'netease',
    int gen = 0,
  }) => PrefetchTarget(key: key, source: source, gen: gen, resolve: resolve);

  test('resolves wanted targets in priority order, up to concurrency', () async {
    final gates = <String, Completer<m.AudioStream>>{};
    final started = <String>[];
    final p = StreamPrefetcher(concurrency: 2);
    p.update([
      for (final k in ['b', 'c', 'd'])
        target(k, () {
          started.add(k);
          return (gates[k] = Completer<m.AudioStream>()).future;
        }),
    ]);
    expect(started, ['b', 'c']);
    expect(p.pendingCount, 2);

    gates['b']!.complete(_stream('http://x/b'));
    await pumpEventQueue();
    expect(started, ['b', 'c', 'd']);
    expect(p.peek('b')?.stream.url, 'http://x/b');
    expect(p.peek('c'), isNull);

    gates['c']!.complete(_stream('http://x/c'));
    gates['d']!.complete(_stream('http://x/d'));
    await pumpEventQueue();
    expect(p.readyCount, 3);
    expect(p.resolved, 3);
    expect(p.failed, 0);
  });

  test('take consumes once; peek does not consume', () async {
    final p = StreamPrefetcher();
    p.update([
      target('b', () async => _stream('http://x/b')),
    ]);
    await pumpEventQueue();
    expect(p.peek('b')?.stream.url, 'http://x/b');
    expect(p.peek('b')?.stream.url, 'http://x/b');
    expect(p.take('b')?.url, 'http://x/b');
    expect(p.peek('b'), isNull);
    expect(p.take('b'), isNull);
    expect(p.hits, 1);
    expect(p.misses, 1);
  });

  test('takeOrWait reuses an in-flight resolution without a second call',
      () async {
    var calls = 0;
    final gate = Completer<m.AudioStream>();
    final p = StreamPrefetcher();
    p.update([
      target('b', () {
        calls++;
        return gate.future;
      }),
    ]);
    final waiting = p.takeOrWait('b');
    expect(p.isLoading('b'), isTrue);
    gate.complete(_stream('http://x/b'));
    expect((await waiting)?.url, 'http://x/b');
    expect(calls, 1);
    expect(p.hits, 1);
    // Not in flight any more: no second wait
    expect(await p.takeOrWait('b'), isNull);
    expect(p.misses, 1);
  });

  test('takeOrWait returns null immediately for unknown keys', () async {
    final p = StreamPrefetcher();
    expect(await p.takeOrWait('nope'), isNull);
    expect(p.misses, 1);
  });

  test('update drops entries that left the queue, changed source or gen',
      () async {
    var calls = 0;
    final p = StreamPrefetcher();
    p.update([
      target('b', () async {
        calls++;
        return _stream('http://x/b1');
      }),
      target('c', () async => _stream('http://x/c'), source: 'other'),
    ]);
    await pumpEventQueue();
    expect(p.readyCount, 2);

    // b stays, c leaves, d enters
    p.update([
      target('b', () async {
        calls++;
        return _stream('http://x/b2');
      }),
      target('d', () async => _stream('http://x/d')),
    ]);
    await pumpEventQueue();
    expect(p.peek('c'), isNull);
    expect(p.peek('d')?.stream.url, 'http://x/d');
    expect(p.peek('b')?.stream.url, 'http://x/b1');
    expect(calls, 1, reason: 'ready entry is reused, not resolved again');

    // A new stream generation invalidates b
    p.update([
      target('b', () async {
        calls++;
        return _stream('http://x/b3');
      }, gen: 1),
      target('d', () async => _stream('http://x/d')),
    ]);
    await pumpEventQueue();
    expect(p.peek('b')?.stream.url, 'http://x/b3');
    expect(calls, 2);
  });

  test('clear discards late completions', () async {
    final gate = Completer<m.AudioStream>();
    final p = StreamPrefetcher();
    p.update([target('b', () => gate.future)]);
    p.clear();
    gate.complete(_stream('http://x/b'));
    await pumpEventQueue();
    expect(p.peek('b'), isNull);
    expect(p.readyCount, 0);
    expect(p.discarded, 1);
  });

  test('failures are silent and never retried until the next update',
      () async {
    var calls = 0;
    final p = StreamPrefetcher();
    p.update([
      target('b', () async {
        calls++;
        throw StateError('offline');
      }),
    ]);
    await pumpEventQueue();
    expect(p.failed, 1);
    expect(p.peek('b'), isNull);
    expect(calls, 1);

    p.update([
      target('b', () async {
        calls++;
        return _stream('http://x/b');
      }),
    ]);
    await pumpEventQueue();
    expect(p.peek('b')?.stream.url, 'http://x/b');
    expect(calls, 2);
  });

  test('expired entries are dropped and re-resolved', () async {
    var now = DateTime(2027, 1, 1, 12);
    var calls = 0;
    final p = StreamPrefetcher(ttl: const Duration(minutes: 10), now: () => now);
    p.update([
      target('b', () async {
        calls++;
        return _stream('http://x/b$calls');
      }),
    ]);
    await pumpEventQueue();
    expect(p.peek('b')?.stream.url, 'http://x/b1');

    now = now.add(const Duration(minutes: 11));
    expect(p.peek('b'), isNull);
    expect(p.take('b'), isNull);

    p.update([
      target('b', () async {
        calls++;
        return _stream('http://x/b$calls');
      }),
    ]);
    await pumpEventQueue();
    expect(p.peek('b')?.stream.url, 'http://x/b2');
  });

  test('resolve reuses ready and in-flight results, and dedupes callers',
      () async {
    var calls = 0;
    final gate = Completer<m.AudioStream>();
    final p = StreamPrefetcher(concurrency: 1);
    final t = target('b', () {
      calls++;
      return gate.future;
    });
    final a = p.resolve(t);
    final b = p.resolve(t);
    expect(calls, 1);
    gate.complete(_stream('http://x/b'));
    expect((await a)?.url, 'http://x/b');
    expect((await b)?.url, 'http://x/b');
    // Kept so a later prefetch pass / playback reuses it
    expect((await p.resolve(t))?.url, 'http://x/b');
    expect(calls, 1);
    expect(p.peek('b')?.stream.url, 'http://x/b');
  });

  test('resolve failure returns null', () async {
    final p = StreamPrefetcher();
    expect(
      await p.resolve(target('b', () async => throw StateError('x'))),
      isNull,
    );
    expect(p.failed, 1);
  });

  test('removeWhere drops ready entries by source or key', () async {
    final p = StreamPrefetcher();
    p.update([
      target('b', () async => _stream('http://x/b')),
      target('c', () async => _stream('http://x/c'), source: 'other'),
    ]);
    await pumpEventQueue();
    p.removeWhere((key, source) => source == 'other');
    expect(p.peek('b'), isNotNull);
    expect(p.peek('c'), isNull);
    p.removeWhere((key, source) => key == 'b');
    expect(p.peek('b'), isNull);
    expect(p.readyCount, 0);
  });

  test('update keeps only maxTargets and an empty update clears wanted', () async {
    final p = StreamPrefetcher(maxTargets: 2);
    var started = <String>[];
    p.update([
      for (final k in ['a', 'b', 'c'])
        target(k, () async {
          started.add(k);
          return _stream('http://x/$k');
        }),
    ]);
    await pumpEventQueue();
    expect(started, ['a', 'b']);
    expect(p.peek('c'), isNull);

    p.update([]);
    expect(p.readyCount, 0);
    expect(p.pendingCount, 0);
  });
}
