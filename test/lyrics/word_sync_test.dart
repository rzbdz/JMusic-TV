import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/lyrics/word_sync.dart';

const _ttmlZh = '''
<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata"
    xmlns:itunes="http://music.apple.com/lyric-ttml-internal">
 <head><metadata><ttm:agent type="person" xml:id="v1"/></metadata></head>
 <body dur="04:25.541"><div begin="00:29.231" end="04:25.541">
  <p begin="00:29.231" end="00:32.723" ttm:agent="v1" itunes:key="L1"><span begin="00:29.231" end="00:29.692">故</span><span begin="00:29.692" end="00:30.057">事</span><span begin="00:30.057" end="00:30.472">的</span><span begin="00:30.472" end="00:31.329">小</span><span begin="00:31.329" end="00:31.799">黄</span><span begin="00:31.799" end="00:32.723">花</span></p>
  <p begin="00:32.723" end="00:36.238" ttm:agent="v1" itunes:key="L2"><span begin="00:32.723" end="00:33.132">从</span><span begin="00:33.132" end="00:33.571">出</span><span begin="00:33.571" end="00:34.012">生</span><span begin="00:34.012" end="00:34.446">那</span><span begin="00:34.446" end="00:34.671">年</span><span begin="00:34.671" end="00:36.238">就</span></p>
  <p begin="00:50.000" end="00:52.000"/>
 </div></body>
</tt>
''';

const _ttmlEn = '''
<tt xmlns="http://www.w3.org/ns/ttml" xmlns:lrc="http://lrc.red/lyric-ttml-internal"
    xmlns:ttm="http://www.w3.org/ns/ttml#metadata" lrc:timing="Word" xml:lang="en">
 <body dur="3:51.833">
  <div begin="11.557" end="23.990">
   <p begin="11.557" end="14.009" lrc:key="L1" ttm:agent="v1">
<span begin="11.557" end="11.920">Fever</span> <span begin="11.920" end="12.301">dream</span> <span begin="12.301" end="12.685">high</span> <span ttm:role="x-bg"><span begin="12.685" end="12.861">(Oh</span> <span begin="12.861" end="13.002">yeah)</span></span></p>
   <p begin="14.051" end="17.245" lrc:key="L2" ttm:agent="v1">
<span begin="14.051" end="14.246">You</span> <span begin="14.246" end="14.628">know</span> <span begin="14.628" end="15.777">it</span> <span begin="15.121" end="15.380">win</span><span begin="15.380" end="15.670">dow</span></p>
   <p begin="17.245" end="19.663" lrc:key="L3" ttm:agent="v1"><span begin="17.245" end="17.567">Bad,</span> <span begin="17.567" end="17.930">bad</span></p>
  </div>
 </body>
</tt>
''';

const _lrcRedSearch = '''
{"results":[
 {"album_name":"Lover","artist_name":"Taylor Swift","duration":178,"id":"USUG11901472","isrc":"USUG11901472","lyricsUrl":"https://lrc.red/s/USUG11901472.ttml","timing_type":"line","track_name":"Cruel Summer"},
 {"album_name":"The Cruelest Summer - Single","artist_name":"Taylor Swift","duration":230,"id":"USUG12305720","isrc":"USUG12305720","lyricsUrl":"https://lrc.red/s/USUG12305720.ttml","timing_type":"word","track_name":"Cruel Summer (Live from TS  The Eras Tour)"},
 {"album_name":"Lover","artist_name":"Taylor Swift","duration":178,"id":"USUG11901473","isrc":"USUG11901473","lyricsUrl":"https://lrc.red/s/USUG11901473.ttml","timing_type":"word","track_name":"Cruel Summer"}
],"source":"HIT-LRC-RED","total":3}
''';

const _lrcMuxJson = '''
{"track":{"isrc":"USCJY1431309","title":"Blank Space","artist":"Taylor Swift","album":"1989 (Deluxe)","duration":232},
 "meta":{"source":{"id":"deezer"},"level":"word"},
 "lines":[
  {"text":"Nice to meet you, where you been?","start":5900,"end":8100,
   "words":[{"text":"Nice ","start":5900,"end":6087},{"text":"to ","start":6137,"end":6250},{"text":"meet ","start":6550,"end":6712},{"text":"you, ","start":6800,"end":7100},{"text":"where ","start":7100,"end":7400},{"text":"you ","start":7400,"end":7700},{"text":"been?","start":7700,"end":8100}]},
  {"text":"","start":8100,"end":8300},
  {"text":"I could show you incredible things","start":8300,"end":10650,
   "words":[{"text":"I ","start":8300,"end":8312},{"text":"could ","start":8600,"end":8712},{"text":"show ","start":8875,"end":8950},{"text":"you ","start":8950,"end":9100},{"text":"incredible ","start":9100,"end":9800},{"text":"things","start":9800,"end":10650}]}
 ]}
''';

void main() {
  group('URL building', () {
    test('AMLL TTML DB uses the NetEase song id via ncm-lyrics/{id}.ttml', () {
      final u = amllTtmlUrl('youradoptyd.netease', '186016');
      expect(
        u.toString(),
        'https://raw.githubusercontent.com/amll-dev/amll-ttml-db/refs/heads/main/ncm-lyrics/186016.ttml',
      );
    });

    test('AMLL URL is only built for NetEase sources with a numeric id', () {
      expect(amllTtmlUrl('zhuzhengjun.jm-plugin-all-music', '186016'), isNull);
      expect(amllTtmlUrl(null, '186016'), isNull);
      expect(amllTtmlUrl('youradoptyd.netease', 'abc'), isNull);
      expect(amllTtmlUrl('youradoptyd.netease', '../x'), isNull);
      expect(isNeteaseSource('youradoptyd.netease'), isTrue);
      expect(isNeteaseSource('local'), isFalse);
    });

    test('lrc.red search URL encodes title and artist', () {
      final u = lrcRedSearchUrl('晴天', '周杰伦');
      expect(u.host, 'lrc.red');
      expect(u.path, '/api/v1');
      expect(u.queryParameters['q'], '晴天 周杰伦');
      expect(
        lrcRedSearchUrl('Cruel Summer', 'Taylor Swift').toString(),
        'https://lrc.red/api/v1?q=Cruel+Summer+Taylor+Swift',
      );
    });

    test('lrcmux URL asks for strict word-level JSON with duration', () {
      final u = lrcMuxUrl(
        title: 'Blank Space',
        artist: 'Taylor Swift',
        album: '1989',
        durationSec: 232,
      );
      expect(
        u.toString(),
        'https://api.lrcmux.dev/get?artist=Taylor+Swift&title=Blank+Space&album=1989&duration=232&level=word&strict=true&format=json',
      );
      final u2 = lrcMuxUrl(title: 'A', artist: 'B');
      expect(u2.queryParameters.containsKey('duration'), isFalse);
      expect(u2.queryParameters.containsKey('album'), isFalse);
    });
  });

  group('TTML parsing', () {
    test('parses CMN lines and per-character spans, skips wordless <p>', () {
      final lines = parseTtml(_ttmlZh);
      expect(lines, hasLength(2));
      expect(lines[0].start, 29231);
      expect(lines[0].end, 32723);
      expect(lines[0].text, '故事的小黄花');
      expect(lines[0].id, 'L1');
      expect(lines[0].words.map((w) => w.text).toList(), [
        '故',
        '事',
        '的',
        '小',
        '黄',
        '花',
      ]);
      expect(lines[0].words.first.start, 29231);
      expect(lines[0].words.first.end, 29692);
      expect(lines[0].words.last.end, 32723);
      expect(lines[1].start, 32723);
      expect(lines[1].text, '从出生那年就');
    });

    test('parses English spans: inter-span spaces, bg voices, splits', () {
      final lines = parseTtml(_ttmlEn);
      expect(lines, hasLength(3));
      final l0 = lines[0];
      expect(l0.text, 'Fever dream high (Oh yeah)');
      expect(l0.words.map((w) => w.text).toList(), [
        'Fever ',
        'dream ',
        'high ',
        '(Oh ',
        'yeah)',
      ]);
      expect(l0.words[1].start, 11920);
      expect(l0.words[1].end, 12301);
      // Background voice spans are kept as words with their own timing.
      expect(l0.words[3].start, 12685);
      expect(l0.words[4].end, 13002);
      // Split word without a space stays in one joined text.
      expect(lines[1].text, 'You know it window');
      expect(lines[1].words.map((w) => w.text).join(), 'You know it window');
      expect(lines[2].text, 'Bad, bad');
      expect(lines[2].words.map((w) => w.text).toList(), ['Bad, ', 'bad']);
    });

    test('translation/romanization spans (non x-bg roles) are ignored', () {
      const ttml = '''
<tt><body><p begin="1.0" end="2.0"><span begin="1.0" end="1.5">Hi</span> <span begin="1.5" end="2.0">there</span><span ttm:role="x-translation" xml:lang="zh">你好</span></p></body></tt>''';
      final lines = parseTtml(ttml);
      expect(lines, hasLength(1));
      expect(lines[0].text, 'Hi there');
      expect(lines[0].words, hasLength(2));
    });

    test('parseTtmlTime handles mm:ss.sss, hh:mm:ss, seconds, ms', () {
      expect(parseTtmlTime('00:29.231'), 29231);
      expect(parseTtmlTime('1:03.505'), 63505);
      expect(parseTtmlTime('1:02:03.5'), 3723500);
      expect(parseTtmlTime('29.188'), 29188);
      expect(parseTtmlTime('1234ms'), 1234);
      expect(parseTtmlTime(''), -1);
      expect(parseTtmlTime('abc'), -1);
    });

    test('malformed TTML yields no lines instead of throwing', () {
      expect(
        parseTtml('<tt><body><p begin="x">no spans</p></body></tt>'),
        isEmpty,
      );
      expect(parseTtml('not xml at all'), isEmpty);
    });
  });

  group('Enhanced LRC parsing', () {
    test('parses per-word tags with closing tags and prefix text', () {
      const e = '''
[ti:Song]
[00:37.25]<00:37.25>风<00:37.56>到<00:37.90>这里<00:39.02>就是粘
[00:40.00]plain line without word tags
[00:41.00]Intro <00:41.00>Hello <00:41.50>world<00:42.00>
''';
      final lines = parseEnhancedLrc(e);
      expect(lines, hasLength(2));
      expect(lines[0].start, 37250);
      expect(lines[0].text, '风到这里就是粘');
      expect(lines[0].words.map((w) => w.text).toList(), [
        '风',
        '到',
        '这里',
        '就是粘',
      ]);
      expect(lines[0].words[0].start, 37250);
      expect(lines[0].words[0].end, 37560);
      expect(lines[0].words[1].end, 37900);
      expect(lines[0].words[3].start, 39020);
      expect(lines[1].start, 41000);
      expect(lines[1].text, 'Intro Hello world');
      expect(lines[1].words.map((w) => w.text).toList(), [
        'Intro ',
        'Hello ',
        'world',
      ]);
      expect(lines[1].words[2].start, 41500);
      expect(lines[1].words[2].end, 42000);
    });
  });

  group('lrc.red result selection', () {
    test('picks a word-synced hit whose title/artist/duration match', () {
      final u = pickLrcRedResult(
        _lrcRedSearch,
        title: 'Cruel Summer',
        artist: 'Taylor Swift',
        durationSec: 178,
      );
      // Same title + closest timing (178s) wins over the live version.
      expect(u.toString(), 'https://lrc.red/s/USUG11901473.ttml');
    });

    test('falls back to a close-enough word hit and rejects far/line hits', () {
      final u = pickLrcRedResult(
        _lrcRedSearch,
        title: 'Cruel Summer',
        artist: 'Taylor Swift',
        durationSec: 230,
      );
      expect(u.toString(), 'https://lrc.red/s/USUG12305720.ttml');
      expect(
        pickLrcRedResult(
          _lrcRedSearch,
          title: 'Cruel Summer',
          artist: 'Taylor Swift',
          durationSec: 400,
        ),
        isNull,
      );
      expect(
        pickLrcRedResult(
          _lrcRedSearch,
          title: 'Cruel Summer',
          artist: 'Somebody Else',
          durationSec: 178,
        ),
        isNull,
      );
      expect(pickLrcRedResult('not json', title: 'x', artist: 'y'), isNull);
    });

    test('tolerates /search.json shape (hits + sync + isrc)', () {
      const hits = '''
{"hits":[{"isrc":"TWK970300503","title":"晴天","artist":"周杰伦","duration":269.7,"sync":"word"},{"isrc":"X","title":"晴天","artist":"周杰伦","duration":270,"sync":"line"}],"next":null}''';
      final u = pickLrcRedResult(
        hits,
        title: '晴天',
        artist: '周杰伦',
        durationSec: 270,
      );
      expect(u.toString(), 'https://lrc.red/s/TWK970300503.ttml');
    });

    test('bracketed suffixes in the local title do not block a match', () {
      const res = '''
{"results":[{"track_name":"晴天","artist_name":"周杰伦","duration":270,"lyricsUrl":"https://lrc.red/s/TWK970300503.ttml","timing_type":"word"}]}''';
      final u = pickLrcRedResult(
        res,
        title: '晴天 (Live)',
        artist: '周杰伦',
        durationSec: 269,
      );
      expect(u.toString(), 'https://lrc.red/s/TWK970300503.ttml');
    });
  });

  group('lrcmux JSON parsing', () {
    test('maps lines and words, drops empty lines, keeps trailing spaces', () {
      final lines = parseLrcMuxJson(
        _lrcMuxJson,
        title: 'Blank Space',
        artist: 'Taylor Swift',
        durationSec: 232,
      );
      expect(lines, isNotNull);
      expect(lines, hasLength(2));
      final ls = lines!;
      expect(ls[0].start, 5900);
      expect(ls[0].end, 8100);
      expect(ls[0].text, 'Nice to meet you, where you been?');
      expect(ls[0].words, hasLength(7));
      expect(ls[0].words.first.text, 'Nice ');
      expect(ls[0].words.first.end, 6087);
      expect(lines[1].start, 8300);
    });

    test('rejects non-word level, wrong duration or wrong title/artist', () {
      final notWord = _lrcMuxJson.replaceFirst(
        '"level":"word"',
        '"level":"line"',
      );
      expect(
        parseLrcMuxJson(
          notWord,
          title: 'Blank Space',
          artist: 'Taylor Swift',
          durationSec: 232,
        ),
        isNull,
      );
      expect(
        parseLrcMuxJson(
          _lrcMuxJson,
          title: 'Blank Space',
          artist: 'Taylor Swift',
          durationSec: 306,
        ),
        isNull,
      );
      expect(
        parseLrcMuxJson(
          _lrcMuxJson,
          title: 'Ten Years',
          artist: 'Eason Chan',
          durationSec: 232,
        ),
        isNull,
      );
      expect(
        parseLrcMuxJson(
          _lrcMuxJson,
          title: 'Blank Space',
          artist: 'Other',
          durationSec: 232,
        ),
        isNull,
      );
      expect(parseLrcMuxJson('garbage', title: 'a', artist: 'b'), isNull);
    });
  });

  group('matching and re-fitting', () {
    final fetched = parseTtml(_ttmlZh).map((l) => l).toList();

    test('matches by start time ±300 ms and by normalized text', () {
      final texts = ['故事的小黄花', '从出生那年就', 'unrelated line'];
      // Second line is 500 ms late → falls back to text matching.
      final starts = [29300, 40000, 60000];
      final m = matchWordSyncLines(texts, starts, fetched);
      expect(m, isNotNull);
      expect(m![0]!.text, '故事的小黄花');
      expect(m[1]!.text, '从出生那年就');
      expect(m.containsKey(2), isFalse);
    });

    test('discards results when fewer than half the lines match', () {
      final texts = ['totally different', 'nothing alike', '故事的小黄花'];
      final starts = [1000, 2000, 29231];
      // 1 of 3 lines matches.
      expect(matchWordSyncLines(texts, starts, fetched), isNull);
      // Half (1 of 2) is enough.
      expect(
        matchWordSyncLines(
          ['totally different', '故事的小黄花'],
          [1000, 29231],
          fetched,
        ),
        isNotNull,
      );
    });

    test(
      'refitWords keeps exact words and re-spaces whitespace-only diffs',
      () {
        final l = fetched[0];
        // Exact match (Chinese no spaces).
        final exact = refitWords('故事的小黄花', l);
        expect(exact, isNotNull);
        expect(exact!.map((w) => w.text).join(), '故事的小黄花');
        expect(exact.first.start, 29231);

        // English: loaded line uses different spacing than the source words.
        final en = parseTtml(_ttmlEn)[0]; // 'Fever dream high (Oh yeah)'
        final refit = refitWords('Fever  dream high (Oh yeah)', en);
        expect(refit, isNotNull);
        expect(refit!.map((w) => w.text).join(), 'Fever  dream high (Oh yeah)');
        expect(refit.first.text, 'Fever  ');
        expect(refit[1].text, 'dream ');
        expect(refit[1].start, 11920);

        // Text differs beyond whitespace → no word timing for that line.
        expect(refitWords('Different words entirely', en), isNull);
      },
    );

    test('applyWordSync returns per-line words aligned with loaded lines', () {
      final r = WordSyncResult('amll', fetched);
      final out = applyWordSync(['故事的小黄花', '从出生那年就'], [29231, 32723], r);
      expect(out, isNotNull);
      expect(out![0]!.map((w) => w.text).join(), '故事的小黄花');
      expect(out[1]!.last.text, '就');
      // Too few matching lines → null.
      expect(
        applyWordSync(['nope', 'nope2', '故事的小黄花'], [1, 2, 29231], r),
        isNull,
      );
    });
  });

  group('fetch orchestration (injected fetcher)', () {
    test('tries AMLL first for NetEase ids and stops on success', () async {
      final calls = <String>[];
      final r = await fetchWordSync(
        const WordSyncQuery(
          key: 'youradoptyd.netease:186016',
          source: 'youradoptyd.netease',
          songId: '186016',
          title: '晴天',
          artist: '周杰伦',
          durationSec: 270,
        ),
        (url, {headers}) async {
          calls.add(url.toString());
          expect(headers?['User-Agent'], contains('JMusic-TV'));
          return _ttmlZh;
        },
      );
      expect(r, isNotNull);
      expect(r!.source, 'amll');
      expect(calls, hasLength(1));
      expect(calls.single, contains('/ncm-lyrics/186016.ttml'));
    });

    test('falls back AMLL 404 → lrc.red → lrcmux', () async {
      final calls = <String>[];
      final r = await fetchWordSync(
        const WordSyncQuery(
          key: 'x:1',
          source: 'zhuzhengjun.jm-plugin-all-music',
          songId: '1',
          title: 'Cruel Summer',
          artist: 'Taylor Swift',
          durationSec: 178,
        ),
        (url, {headers}) async {
          calls.add(url.toString());
          if (url.host == 'lrc.red') {
            return url.path == '/api/v1' ? _lrcRedSearch : _ttmlEn;
          }
          return null;
        },
      );
      expect(r!.source, 'lrc.red');
      expect(calls.first, contains('lrc.red/api/v1'));
      expect(calls.last, 'https://lrc.red/s/USUG11901473.ttml');
      expect(calls.any((c) => c.contains('lrcmux')), isFalse);
    });

    test(
      'uses lrcmux when the earlier sources miss, and returns null if all miss',
      () async {
        const q = WordSyncQuery(
          key: 'x:2',
          title: 'Blank Space',
          artist: 'Taylor Swift',
          durationSec: 232,
        );
        var r = await fetchWordSync(q, (url, {headers}) async {
          if (url.host == 'api.lrcmux.dev') return _lrcMuxJson;
          return null; // lrc.red search fails
        });
        expect(r!.source, 'lrcmux');
        expect(r.lines, hasLength(2));

        r = await fetchWordSync(q, (url, {headers}) async => null);
        expect(r, isNull);
      },
    );

    test(
      'a throwing fetcher is swallowed and the next source is tried',
      () async {
        final r = await fetchWordSync(
          const WordSyncQuery(
            key: 'k',
            title: 'Blank Space',
            artist: 'Taylor Swift',
            durationSec: 232,
          ),
          (url, {headers}) async {
            if (url.host == 'lrc.red') throw const SocketException('offline');
            if (url.host == 'api.lrcmux.dev') return _lrcMuxJson;
            return null;
          },
        );
        expect(r!.source, 'lrcmux');
      },
    );

    test('lrc.red word hit that does not align with loaded lines is discarded by applyWordSync', () async {
      final r = await fetchWordSync(
        const WordSyncQuery(
          key: 'k',
          title: 'Cruel Summer',
          artist: 'Taylor Swift',
          durationSec: 178,
        ),
        (url, {headers}) async =>
            url.path == '/api/v1' ? _lrcRedSearch : _ttmlEn,
      );
      // Loaded lyrics are completely different → fewer than half the lines match.
      expect(
        applyWordSync(
          ['one', 'two', 'three', 'four'],
          [0, 1000, 2000, 3000],
          r!,
        ),
        isNull,
      );
    });
  });

  group('cache', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('word_sync_test_'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('persists positive and negative entries and reloads them', () async {
      final path = '${dir.path}/word_sync_cache.json';
      final cache = WordSyncCache(path, cap: 3);
      final lines = parseTtml(_ttmlZh);
      cache.putLines('a:1', lines, source: 'amll');
      cache.putMiss('a:2');
      cache.flush();
      expect(File(path).existsSync(), isTrue);

      final reloaded = WordSyncCache(path, cap: 3);
      final hit = reloaded.get('a:1');
      expect(hit, isNotNull);
      expect(hit!['source'], 'amll');
      expect(hit['lines'], hasLength(2));
      expect(reloaded.get('a:2')!['miss'], isTrue);
      expect(reloaded.get('a:3'), isNull);
    });

    test(
      'resolveWordSync caches hits and misses: one network round per track',
      () async {
        final cache = WordSyncCache('${dir.path}/word_sync_cache.json');
        var calls = 0;
        Future<String?> fetcher(Uri url, {Map<String, String>? headers}) async {
          calls++;
          return _lrcMuxJson;
        }

        const q = WordSyncQuery(
          key: 's:1',
          title: 'Blank Space',
          artist: 'Taylor Swift',
          durationSec: 232,
        );
        final r1 = await resolveWordSync(
          q,
          fetcher,
          cache,
          enableLrcRed: false,
        );
        expect(r1!.source, 'lrcmux');
        final c1 = calls;
        expect(c1, 1);
        // Second call is served from the cache without network.
        final r2 = await resolveWordSync(
          q,
          fetcher,
          cache,
          enableLrcRed: false,
        );
        expect(r2!.lines, hasLength(2));
        expect(calls, c1);

        // Negative cache: a miss is not retried.
        const q2 = WordSyncQuery(
          key: 's:2',
          title: 'Nope',
          artist: 'Nobody',
          durationSec: 100,
        );
        var missCalls = 0;
        Future<String?> missFetcher(
          Uri url, {
          Map<String, String>? headers,
        }) async {
          missCalls++;
          return '{"lines":[]}';
        }

        expect(await resolveWordSync(q2, missFetcher, cache), isNull);
        final m1 = missCalls;
        expect(await resolveWordSync(q2, missFetcher, cache), isNull);
        expect(missCalls, m1);
      },
    );

    test('evicts oldest entries past cap (LRU cap)', () {
      final cache = WordSyncCache('${dir.path}/c.json', cap: 3);
      cache.putMiss('k1');
      cache.putMiss('k2');
      cache.putMiss('k3');
      cache.putMiss('k4');
      expect(cache.get('k1'), isNull);
      expect(cache.get('k2'), isNotNull);
      expect(cache.get('k4'), isNotNull);
    });

    test('corrupt cache file is ignored and rewritten', () {
      final path = '${dir.path}/bad.json';
      File(path).writeAsStringSync('{not json');
      final cache = WordSyncCache(path);
      expect(cache.get('x'), isNull);
      cache.putMiss('x');
      cache.flush();
      expect(
        jsonDecode(File(path).readAsStringSync())['entries']['x']['miss'],
        isTrue,
      );
    });

    test('expired entries are treated as missing', () {
      final path = '${dir.path}/ttl.json';
      final old = DateTime.now()
          .subtract(const Duration(days: 40))
          .millisecondsSinceEpoch;
      File(path).writeAsStringSync(
        jsonEncode({
          'version': 1,
          'entries': {
            'old': {'miss': true, 'at': old},
          },
        }),
      );
      final cache = WordSyncCache(path);
      expect(cache.get('old'), isNull);
    });
  });

  group('normText', () {
    test('folds case, punctuation, brackets and CJK', () {
      expect(
        normText('Cruel Summer (Live from TS  The Eras Tour)'),
        'cruelsummer',
      );
      expect(normText('Blank Space'), normText('blank space'));
      expect(normText('晴天'), '晴天');
      expect(
        normText('Nice to meet you, where you been?'),
        'nicetomeetyouwhereyoubeen',
      );
      expect(normText('Hello [Remastered 2011]'), 'hello');
      expect(normText('爱情转移 (feat. 陈奕迅)'), normText('爱情转移'));
    });
  });
}
