import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/music/eq.dart';
import 'package:yesplaymusic/music/player.dart';
import 'package:yesplaymusic/music/source.dart';
import 'package:yesplaymusic/state.dart';

/// Both `like` and `isLiked` replies are controlled by the test: every call
/// stays pending until resolved, so races (unlike still in flight when the
/// next song is checked, stale isLiked answers, failures) can be staged.
class _RaceSource extends Source {
  @override
  final info = const m.SourceInfo(id: 'race', name: 'Race');

  @override
  final ops = {Op.like, Op.isLiked, Op.stream};

  /// Playback URL so skipping tracks never fails (no audio is really played).
  @override
  Future<m.AudioStream> stream(String id, {String quality = 'high'}) async =>
      m.AudioStream(url: 'file:///music/$id.mp3', type: 'mp3');

  /// 'id:on' for every like() call, in order.
  final likeCalls = <String>[];

  /// Every id passed to isLiked, flattened in call order.
  final asked = <String>[];

  /// One entry per isLiked() call: the ids that call asked about.
  final askedBatches = <List<String>>[];

  final _likePending = <String, List<Completer<void>>>{};
  final _isLikedPending = <List<String>, Completer<Map<String, bool>>>{};

  /// Completes the oldest pending like() for [id] (optionally with an error).
  void resolveLike(String id, {Object? error}) {
    final c = _likePending[id]!.removeAt(0);
    error == null ? c.complete() : c.completeError(error);
  }

  bool hasPendingLike(String id) => _likePending[id]?.isNotEmpty ?? false;

  /// Completes every pending isLiked() call with the subset of [answer] it
  /// asked about (missing ids default to true).
  void answerAll(Map<String, bool> answer) {
    for (final entry in _isLikedPending.entries.toList()) {
      _isLikedPending.remove(entry.key);
      entry.value.complete({for (final id in entry.key) id: answer[id] ?? true});
    }
  }

  /// Completes the pending isLiked() call that asked for [id].
  void answerIsLiked(String id, Map<String, bool> answer) {
    final entry = _isLikedPending.entries.firstWhere(
      (e) => e.key.contains(id),
    );
    _isLikedPending.remove(entry.key);
    entry.value.complete(answer);
  }

  bool hasPendingIsLiked(String id) =>
      _isLikedPending.keys.any((ids) => ids.contains(id));

  @override
  Future<void> like(String id, bool on) {
    likeCalls.add('$id:$on');
    final c = Completer<void>();
    (_likePending[id] ??= []).add(c);
    return c.future;
  }

  @override
  Future<Map<String, bool>> isLiked(List<String> ids) {
    asked.addAll(ids);
    askedBatches.add(List.of(ids));
    final c = Completer<Map<String, bool>>();
    _isLikedPending[List.of(ids)] = c;
    return c.future;
  }
}

/// No-op playback engine: track switches never touch real audio or the
/// network, so a test only exercises the like / checkLiked logic.
class _NoopEngine implements PlaybackEngine {
  @override
  void Function(Duration)? onPosition, onDuration;
  @override
  void Function(bool)? onPlaying;
  @override
  void Function()? onCompleted;
  @override
  void Function(String)? onError;
  @override
  void Function(String key)? onAdvanced;
  @override
  String? queuedKey;
  @override
  Duration get duration => Duration.zero;

  @override
  Future<void> open(
    m.AudioStream s, {
    required String key,
    bool play = true,
    Duration? start,
    String rg = 'no',
    double gainDb = 0,
  }) async {}

  @override
  Future<Duration> readDuration() async => Duration.zero;
  @override
  Future<void> queueNext(
    m.AudioStream s, {
    required String key,
    String rg = 'no',
    double gainDb = 0,
  }) async {}
  @override
  Future<void> dropQueued() async {}
  @override
  Future<void> setReplayGain(String rg, double gainDb) async {}
  @override
  Future<void> setEq(EqSettings s) async {}
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> seek(Duration d) async {}
  @override
  Future<void> setVolume(double v) async {}
  @override
  Future<void> setFade(double f) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppState app;
  late _RaceSource src;
  late PlaybackEngine Function() prevEngineFactory;

  setUpAll(() {
    prevEngineFactory = AppState.engineFactory;
    AppState.engineFactory = _NoopEngine.new;
  });
  tearDownAll(() => AppState.engineFactory = prevEngineFactory);

  Track song(String id) => Track.of(
    m.Track(id: id, name: id.toUpperCase(), source: 'race', duration: 1000),
  );

  setUp(() {
    app = AppState();
    src = _RaceSource();
    app.sources.add(src);
  });
  tearDown(() async {
    // Let the fire-and-forget track load (_sync) settle before disposing.
    await Future<void>.delayed(const Duration(milliseconds: 400));
    app.dispose();
  });

  test('取消红心A后立刻切歌到B、C：在飞的旧 checkLiked 回包不把任何歌改成未喜欢', () async {
    final a = song('a');
    final b = song('b');
    final c = song('c');
    // 三首在源端都是喜欢的。
    app.liked.addAll([a.key, b.key, c.key]);
    app.playList([a, b, c]);
    // playList 进入时已为三首发了一次批量 isLiked（回包未到）。
    expect(src.askedBatches, [
      ['a', 'b', 'c'],
    ]);
    expect(src.hasPendingIsLiked('a'), isTrue);

    // 用户在 A 上取消红心：本地立刻变 false，源端请求慢。
    app.toggleLike(a);
    expect(app.liked.contains(a.key), isFalse);
    expect(src.likeCalls, ['a:false']);
    expect(src.hasPendingLike('a'), isTrue);

    // 取消红心还没回来就切到 B，再切到 C。
    app.next();
    expect(app.track.key, b.key);
    app.next();
    expect(app.track.key, c.key);

    // 取消红心之前发出的 isLiked 回包现在才到：源端当时说 a/b/c 都是喜欢的。
    src.answerIsLiked('a', {'a': true, 'b': true, 'c': true});
    await pumpEventQueue();

    // A 保持本地取消后的 false；B、C 保持喜欢。
    expect(app.liked.contains(a.key), isFalse);
    expect(app.liked.contains(b.key), isTrue);
    expect(app.liked.contains(c.key), isTrue);

    // 取消红心最终在源端成功。
    src.resolveLike('a');
    await pumpEventQueue();
    expect(app.liked.contains(a.key), isFalse);
    expect(app.liked.contains(b.key), isTrue);
    expect(app.liked.contains(c.key), isTrue);

    // 之后再问一次：A=false，B/C=true，状态稳定。
    final later = app.checkLiked([a, b, c]);
    await pumpEventQueue();
    src.answerAll({'a': false, 'b': true, 'c': true});
    await later;
    await pumpEventQueue();
    expect(app.liked.contains(a.key), isFalse);
    expect(app.liked.contains(b.key), isTrue);
    expect(app.liked.contains(c.key), isTrue);
  });

  test('同一首歌反复 like→unlike 切换时，在飞的 checkLiked 回包不覆盖最后一次本地操作', () async {
    final a = song('a');
    // A 源端原本不喜欢。
    final ask = app.checkLiked([a]);
    expect(src.hasPendingIsLiked('a'), isTrue);

    // 喜欢：源端很快成功。
    app.toggleLike(a);
    expect(app.liked.contains(a.key), isTrue);
    src.resolveLike('a');
    await pumpEventQueue();

    // 取消喜欢：源端还没回来。
    app.toggleLike(a);
    expect(app.liked.contains(a.key), isFalse);
    expect(src.likeCalls, ['a:true', 'a:false']);
    expect(src.hasPendingLike('a'), isTrue);

    // 取消红心在源端成功：最终状态 = 最后一次本地操作（本地不喜欢）。
    src.resolveLike('a');
    await pumpEventQueue();
    expect(app.liked.contains(a.key), isFalse);

    // 取消前发出的 checkLiked 回包现在才到（源端当时说喜欢）：过期回包不得把
    // 本地状态翻回 true。
    src.answerIsLiked('a', {'a': true});
    await ask;
    await pumpEventQueue();
    expect(app.liked.contains(a.key), isFalse);

    // 再来一轮：切回喜欢（源端在飞）；在飞期间的点击被忽略，checkLiked 也
    // 不会为刚改过的歌重发请求；回包到达后仍是最后一次操作的结果。
    app.toggleLike(a);
    expect(app.liked.contains(a.key), isTrue);
    final ask2 = app.checkLiked([a]);
    expect(src.hasPendingIsLiked('a'), isFalse);
    app.toggleLike(a); // 还在飞，这一次点击忽略
    expect(app.liked.contains(a.key), isTrue);
    expect(src.likeCalls, ['a:true', 'a:false', 'a:true']);
    await ask2;
    src.resolveLike('a');
    await pumpEventQueue();
    expect(app.liked.contains(a.key), isTrue);

    // 最后：取消喜欢（源端慢），期间 checkLiked 不重问，回包到达后仍是本地结果。
    app.toggleLike(a);
    expect(app.liked.contains(a.key), isFalse);
    final ask3 = app.checkLiked([a]);
    expect(src.hasPendingIsLiked('a'), isFalse);
    await ask3;
    await pumpEventQueue();
    expect(app.liked.contains(a.key), isFalse);
    src.resolveLike('a');
    await pumpEventQueue();
    expect(app.liked.contains(a.key), isFalse);
    expect(src.likeCalls, ['a:true', 'a:false', 'a:true', 'a:false']);
  });

  test('toggleLike 抛出异常：状态回滚，过期的 checkLiked 回包不翻动其他歌', () async {
    final a = song('a');
    final b = song('b');
    final c = song('c');
    // A 原本不喜欢，B、C 原本喜欢。
    app.liked.addAll([b.key, c.key]);
    // 启动/加载时发出的旧 checkLiked（回包慢；回包里还带着不在本次请求里的 A，
    // 说 A 是喜欢的——这是 A 点红心之前的旧状态）。
    final stale = app.checkLiked([c]);
    expect(src.hasPendingIsLiked('c'), isTrue);

    // 用户给 A 点红心，源端失败。
    app.toggleLike(a);
    expect(app.liked.contains(a.key), isTrue);
    src.resolveLike(
      'a',
      error: SourceError(SourceErrorKind.failed, 'like failed'),
    );
    await pumpEventQueue();
    // 回滚到点之前。
    expect(app.liked.contains(a.key), isFalse);
    expect(app.liked.contains(b.key), isTrue);
    expect(app.liked.contains(c.key), isTrue);

    // 回包现在才到：里面关于 A 的“喜欢”是 A 点红心之前的旧状态，必须被丢弃
    // （A 的 toggle 失败已回滚为不喜欢）；B、C 保持喜欢。
    src.answerIsLiked('c', {'a': true, 'b': true, 'c': true});
    await stale;
    await pumpEventQueue();
    expect(app.liked.contains(a.key), isFalse);
    expect(app.liked.contains(b.key), isTrue);
    expect(app.liked.contains(c.key), isTrue);

    // 回滚后还可以再点，成功则生效。
    app.toggleLike(a);
    expect(app.liked.contains(a.key), isTrue);
    src.resolveLike('a');
    await pumpEventQueue();
    expect(app.liked.contains(a.key), isTrue);
    expect(app.liked.contains(b.key), isTrue);
    expect(app.liked.contains(c.key), isTrue);

    // B 的取消红心失败：B 回滚成喜欢，A、C 不受影响。
    app.toggleLike(b);
    expect(app.liked.contains(b.key), isFalse);
    src.resolveLike(
      'b',
      error: SourceError(SourceErrorKind.failed, 'unlike failed'),
    );
    await pumpEventQueue();
    expect(app.liked.contains(a.key), isTrue);
    expect(app.liked.contains(b.key), isTrue);
    expect(app.liked.contains(c.key), isTrue);
  });

  test('checkLiked 在飞去重：并发两次只发一次 isLiked，每个 key 一次', () async {
    final a = song('a');
    final b = song('b');
    final c = song('c');

    // 同一批并发问两次。
    final first = app.checkLiked([a, b]);
    final second = app.checkLiked([a, b]);
    await second; // 第二次没有新歌可问，立即返回
    expect(src.askedBatches, [
      ['a', 'b'],
    ]);

    // 请求还在飞时，重叠但不完全相同的一批：a、b 不重复问，只问新的 c。
    final third = app.checkLiked([b, c]);
    expect(src.askedBatches, [
      ['a', 'b'],
      ['c'],
    ]);
    // 再问一遍正在飞的 c：也不重复。
    await app.checkLiked([c, a, b]);
    expect(src.askedBatches, [
      ['a', 'b'],
      ['c'],
    ]);
    expect(src.asked.where((id) => id == 'a').length, 1);
    expect(src.asked.where((id) => id == 'b').length, 1);
    expect(src.asked.where((id) => id == 'c').length, 1);

    src.answerIsLiked('a', {'a': true, 'b': false});
    await first;
    await pumpEventQueue();
    expect(app.liked.contains(a.key), isTrue);
    expect(app.liked.contains(b.key), isFalse);
    expect(src.hasPendingIsLiked('c'), isTrue);

    // a/b 的请求结束后，再次 checkLiked 可以重问（去重只针对在飞的）。
    final fourth = app.checkLiked([a]);
    expect(src.askedBatches, [
      ['a', 'b'],
      ['c'],
      ['a'],
    ]);
    src.answerIsLiked('c', {'c': true});
    src.answerIsLiked('a', {'a': true});
    await third;
    await fourth;
    await pumpEventQueue();
    expect(app.liked.contains(a.key), isTrue);
    expect(app.liked.contains(b.key), isFalse);
    expect(app.liked.contains(c.key), isTrue);
  });

  test('like 在飞时切歌：不会破坏其他歌的已喜欢状态', () async {
    final a = song('a');
    final b = song('b');
    final c = song('c');
    // 三首都已喜欢（之前确认过，源端也是喜欢）。
    app.liked.addAll([a.key, b.key, c.key]);
    // 单独问过 B 与 C：它们已确认喜欢。
    final first = app.checkLiked([b, c]);
    src.answerAll({'b': true, 'c': true});
    await first;
    await pumpEventQueue();
    expect(app.liked.containsAll([a.key, b.key, c.key]), isTrue);

    // 进入列表：playList 会整队 checkLiked（B、C 的快路径由另一个测试覆盖）。
    app.playList([a, b, c]);
    expect(src.askedBatches, [
      ['b', 'c'],
      ['a', 'b', 'c'],
    ]);
    expect(src.hasPendingIsLiked('a'), isTrue);

    // A 的 isLiked 还在飞时切到 B、C（切歌不会把 B、C 变成未喜欢）。
    app.next();
    expect(app.track.key, b.key);
    app.next();
    expect(app.track.key, c.key);
    await pumpEventQueue();
    expect(app.liked.containsAll([a.key, b.key, c.key]), isTrue);

    // 此时用户在 C 上取消红心（源端慢），再切回 A、B：B 的喜欢不能被破坏。
    app.toggleLike(c);
    expect(app.liked.contains(c.key), isFalse);
    expect(src.hasPendingLike('c'), isTrue);
    app.prev();
    expect(app.track.key, b.key);
    expect(app.liked.contains(b.key), isTrue);
    app.prev();
    expect(app.track.key, a.key);

    // A 的旧 isLiked 回包现在才到：说三首都是喜欢的。
    src.answerIsLiked('a', {'a': true, 'b': true, 'c': true});
    await pumpEventQueue();
    expect(app.liked.containsAll([a.key, b.key]), isTrue);
    expect(app.liked.contains(c.key), isFalse); // 本地取消优先，旧回包不翻回

    // 取消红心最终成功：A、B 仍在，C 不在。
    src.resolveLike('c');
    await pumpEventQueue();
    expect(app.liked.containsAll([a.key, b.key]), isTrue);
    expect(app.liked.contains(c.key), isFalse);

    // 切回 C 再 checkLiked：C 刚被本地取消过，不会重问，本地取消仍成立；
    // A、B 按服务端答案（喜欢），保持不变。
    app.next();
    app.next();
    expect(app.track.key, c.key);
    final again = app.checkLiked([a, b, c]);
    expect(src.askedBatches.last, ['a', 'b']);
    await pumpEventQueue();
    src.answerAll({'a': true, 'b': true, 'c': false});
    await again;
    await pumpEventQueue();
    expect(app.liked.containsAll([a.key, b.key]), isTrue);
    expect(app.liked.contains(c.key), isFalse);
  });
}
