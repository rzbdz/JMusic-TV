import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/music/models.dart' as m;
import 'package:yesplaymusic/music/source.dart';
import 'package:yesplaymusic/state.dart';

/// When like returns is decided by the test.
class _LikeSource extends Source {
  @override
  final info = const m.SourceInfo(id: 'likes', name: 'Likes');

  @override
  final ops = {Op.like};

  final calls = <bool>[];
  final pending = <Completer<void>>[];

  @override
  Future<void> like(String id, bool on) {
    calls.add(on);
    final c = Completer<void>();
    pending.add(c);
    return c.future;
  }
}

/// A streaming-style source whose library is its liked songs.
class _LikedLibrarySource extends Source {
  @override
  final info = const m.SourceInfo(id: 'library-likes', name: 'Library Likes');

  @override
  final ops = {Op.liked, Op.savedAlbums, Op.isLiked};

  final asked = <String>[];

  @override
  Future<m.TrackPage> liked({int offset = 0}) async => m.TrackPage(
    tracks: const [
      m.Track(id: 's1', name: 'Song 1', duration: 1000),
      m.Track(id: 's2', name: 'Song 2', duration: 1000),
    ],
    more: false,
  );

  @override
  Future<List<m.Album>> savedAlbums({int offset = 0}) async => const [];

  @override
  Future<Map<String, bool>> isLiked(List<String> ids) async {
    asked.addAll(ids);
    return {for (final id in ids) id: true};
  }
}

/// isLiked 的回包由测试决定何时完成；like 立即成功并记录调用。
class _SlowIsLikedSource extends Source {
  @override
  final info = const m.SourceInfo(id: 'slow', name: 'Slow');

  @override
  final ops = {Op.like, Op.isLiked};

  final likeCalls = <String>[];
  final asked = <String>[];
  final _pending = <Completer<Map<String, bool>>>[];

  /// The answer the next [isLiked] call returns (complete it whenever).
  Completer<Map<String, bool>> nextAnswer() {
    final c = Completer<Map<String, bool>>();
    _pending.add(c);
    return c;
  }

  @override
  Future<void> like(String id, bool on) async {
    likeCalls.add('$id:$on');
  }

  @override
  Future<Map<String, bool>> isLiked(List<String> ids) {
    asked.addAll(ids);
    if (_pending.isNotEmpty) return _pending.removeAt(0).future;
    return Future.value({for (final id in ids) id: true});
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppState app;
  late _LikeSource src;
  final t = Track.of(
    const m.Track(id: 's1', name: 'Song', source: 'likes', duration: 1000),
  );

  setUp(() {
    app = AppState();
    src = _LikeSource();
    app.sources.add(src);
  });
  tearDown(() => app.dispose());

  test('toggleLike: 请求没回来时再点不理', () async {
    app.toggleLike(t);
    expect(app.liked, contains(t.key));
    app.toggleLike(t);
    app.toggleLike(t);
    expect(src.calls, [true]);
    expect(app.liked, contains(t.key));

    src.pending.single.complete();
    await pumpEventQueue();
    app.toggleLike(t);
    expect(src.calls, [true, false]);
    expect(app.liked, isNot(contains(t.key)));
    src.pending.last.complete();
    await pumpEventQueue();
  });

  test('toggleLike: 失败回滚后可以再点', () async {
    app.toggleLike(t);
    src.pending.single.completeError(SourceError(SourceErrorKind.failed, 'x'));
    await pumpEventQueue();
    expect(app.liked, isNot(contains(t.key)));
    app.toggleLike(t);
    expect(src.calls, [true, true]);
    src.pending.last.complete();
    await pumpEventQueue();
  });

  test('切歌路径：取消喜欢后 checkLiked 的旧回包不会把整组歌改成未喜欢', () async {
    final slow = _SlowIsLikedSource();
    app.sources.add(slow);
    final a = Track.of(
      const m.Track(id: 'a', name: 'A', source: 'slow', duration: 1000),
    );
    final b = Track.of(
      const m.Track(id: 'b', name: 'B', source: 'slow', duration: 1000),
    );
    final c = Track.of(
      const m.Track(id: 'c', name: 'C', source: 'slow', duration: 1000),
    );
    app.liked.addAll([a.key, b.key, c.key]); // 实际都是喜欢的
    app.playList([a, b, c]);

    // 播放第 1 首时发出 isLiked（回包慢）。
    final pendingA = slow.nextAnswer();
    final askA = app.checkLiked([a]);
    // 用户在播放页取消喜欢（本地立即变 false，源端成功）。
    app.toggleLike(a);
    expect(app.liked.contains(a.key), isFalse);
    // 切到下一首：checkLiked 同一首不会重复问正在飞的。
    app.next();
    final pendingB = slow.nextAnswer();
    final askB = app.checkLiked([b]);
    // 旧回包现在才到：不得把 a 改回喜欢，也不得影响 b。
    pendingA.complete({'a': true});
    await askA;
    await pumpEventQueue();
    expect(app.liked.contains(a.key), isFalse);
    expect(app.liked.contains(b.key), isTrue);
    pendingB.complete({'b': true});
    await askB;
    await pumpEventQueue();
    expect(app.liked.contains(a.key), isFalse);
    expect(app.liked.contains(b.key), isTrue);
    expect(app.liked.contains(c.key), isTrue);
    expect(slow.asked.take(2).toList(), ['a', 'b']); // a、b 各问一次，正在飞的 a 不重复问
    expect(slow.asked.where((x) => x == 'a').length, 1);
  });

  test('源端回包与取消喜欢交错：取消喜欢成功之后的 isLiked 回包以本地为准', () async {
    final slow = _SlowIsLikedSource();
    app.sources.add(slow);
    final a = Track.of(
      const m.Track(id: 'x', name: 'X', source: 'slow', duration: 1000),
    );
    app.liked.add(a.key);
    final pending = slow.nextAnswer();
    final ask = app.checkLiked([a]);
    app.toggleLike(a); // 取消喜欢，源端立即成功
    expect(app.liked.contains(a.key), isFalse);
    pending.complete({'x': true}); // 过期回包
    await ask;
    await pumpEventQueue();
    expect(app.liked.contains(a.key), isFalse);
    expect(slow.likeCalls, ['x:false']);
  });

  test('服务端才是准的：本地没改过的歌，isLiked 结果正常写入（喜欢 / 不喜欢）', () async {
    final slow = _SlowIsLikedSource();
    app.sources.add(slow);
    final a = Track.of(
      const m.Track(id: 'p', name: 'P', source: 'slow', duration: 1000),
    );
    final b = Track.of(
      const m.Track(id: 'q', name: 'Q', source: 'slow', duration: 1000),
    );
    app.liked.add(a.key);
    final pending = slow.nextAnswer();
    final ask = app.checkLiked([a, b]);
    pending.complete({'p': false, 'q': true});
    await ask;
    await pumpEventQueue();
    expect(app.liked.contains(a.key), isFalse);
    expect(app.liked.contains(b.key), isTrue);
  });

  test('加载音乐库时向音源询问收藏状态', () async {
    final source = _LikedLibrarySource();
    app.sources.add(source);
    app.clearQueue();
    app.setSource('library-likes');
    final lib = app.library!;
    await pumpEventQueue();

    expect(lib.tracks.map((t) => t.ref!.id), ['s1', 's2']);
    expect(app.liked, containsAll(lib.tracks.map((t) => t.key)));
    expect(source.asked, ['s1', 's2']);
  });
}
