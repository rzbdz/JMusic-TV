// Online word-synced lyric enrichment.
//
// When the currently loaded lyrics have no per-word timing (plain LRC from
// the source plugin), this layer tries a few public word-synced lyric sources
// in priority order and attaches per-word timings to the lines that already
// match one of the loaded lines. It is strictly best-effort: failures are
// swallowed (logged as warnings), the UI never waits for it, and positive /
// negative results are cached on disk so each track is looked up once.
//
// Sources (all plain HTTPS GET, no auth):
//  1. AMLL TTML DB   (CC0)       raw.githubusercontent.com/amll-dev/amll-ttml-db
//                                 ncm-lyrics/{netease song id}.ttml
//  2. lrc.red        (credit: https://lrc.red)  /api/v1?q=title artist -> TTML
//  3. lrcmux         (MIT proxy, data from Deezer/KuGou)  /get?...&level=word
//                                 JSON words, strict duration validation.
//
// All parsing, URL building, line matching and cache bookkeeping are pure
// functions so they can be unit-tested without hitting the network.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../log.dart';
import '../music/models.dart' as m;

/// Global switch for online word-sync enrichment.
const bool kEnableOnlineWordSync = true;

/// Attribution for lrc.red (required by its terms: link back wherever its data is shown).
const kLrcRedCredit = 'Lyrics from lrc.red (https://lrc.red)';

/// A fetcher for HTTP GET: returns the body on success, null on any failure.
/// Tests inject a fake; production uses [httpWordSyncFetcher].
typedef WordSyncFetcher = Future<String?> Function(
  Uri url, {
  Map<String, String>? headers,
});

/// A fetched line with per-word timing, as returned by the parsers below.
class WordSyncLine {
  const WordSyncLine({
    required this.start,
    required this.end,
    required this.text,
    required this.words,
    this.id = '',
  });

  /// Milliseconds.
  final int start, end;
  final String text;
  final List<m.LyricWord> words;

  /// Optional TTML key (e.g. `L1`) used for translation lookup; not needed for matching.
  final String id;

  Map<String, dynamic> toJson() => {
    'start': start,
    'end': end,
    'text': text,
    'id': id,
    'words': [
      for (final w in words) {'s': w.start, 'e': w.end, 't': w.text},
    ],
  };

  static WordSyncLine? fromJson(Object? j) {
    if (j is! Map) return null;
    final start = _int(j['start']);
    final end = _int(j['end']);
    final text = '${j['text'] ?? ''}';
    final raw = j['words'];
    final words = <m.LyricWord>[];
    if (raw is List) {
      for (final w in raw) {
        if (w is! Map) continue;
        final t = '${w['t'] ?? ''}';
        if (t.isEmpty) continue;
        words.add(m.LyricWord(start: _int(w['s']), end: _int(w['e']), text: t));
      }
    }
    if (start < 0 || words.isEmpty) return null;
    return WordSyncLine(
      start: start,
      end: end,
      text: text,
      words: words,
      id: '${j['id'] ?? ''}',
    );
  }
}

int _int(Object? v) => v is num ? v.round() : int.tryParse('${v ?? ''}') ?? 0;

// ───────────────────────── URL building ─────────────────────────

const _amllBase =
    'https://raw.githubusercontent.com/amll-dev/amll-ttml-db/refs/heads/main/ncm-lyrics/';
const _lrcRedBase = 'https://lrc.red';
const _lrcMuxBase = 'https://api.lrcmux.dev';

/// The bundled NetEase plugin's source id contains `netease`
/// (see `bundled_plugins.dart`: `youradoptyd.netease`). Other plugins may too.
/// Only NetEase song ids can map to the AMLL DB.
bool isNeteaseSource(String? source) =>
    source != null && source.toLowerCase().contains('netease');

/// AMLL TTML DB URL for a NetEase song id, or null when not a plain numeric id.
Uri? amllTtmlUrl(String? source, String? songId) {
  if (!isNeteaseSource(source)) return null;
  final id = (songId ?? '').trim();
  if (!RegExp(r'^\d{1,15}$').hasMatch(id)) return null;
  return Uri.parse('$_amllBase$id.ttml');
}

/// lrc.red search URL (`/api/v1?q=title artist`).
Uri lrcRedSearchUrl(String title, String artist) {
  final q = [title.trim(), artist.trim()].where((s) => s.isNotEmpty).join(' ');
  return Uri.parse('$_lrcRedBase/api/v1').replace(queryParameters: {'q': q});
}

/// Picks the best lrc.red search hit: `timing_type == "word"`, title matches,
/// artist overlaps (when known), and duration within [maxDurDiff] seconds
/// (preferring the closest tier: ≤3 s first). Returns the TTML URL, or null.
Uri? pickLrcRedResult(
  String body, {
  required String title,
  required String artist,
  int durationSec = 0,
  int maxDurDiff = 12,
}) {
  final rows = _decodeLrcRedResults(body);
  if (rows == null) return null;
  final wantTitle = normText(title);
  final wantArtists = _artistTokens(artist);
  Uri? best;
  var bestTier = 99;
  var bestDiff = 1 << 30;
  for (final r in rows) {
    final timing = '${r['timing_type'] ?? r['type'] ?? ''}'.toLowerCase();
    if (timing != 'word') continue;
    final rt = normText('${r['track_name'] ?? r['title'] ?? ''}');
    if (wantTitle.isNotEmpty && rt != wantTitle) continue;
    if (wantArtists.isNotEmpty) {
      final ra = _artistTokens('${r['artist_name'] ?? r['artist'] ?? ''}');
      if (!wantArtists.any(ra.contains)) continue;
    }
    final url = '${r['lyricsUrl'] ?? ''}'.trim();
    if (url.isEmpty) continue;
    final d = _int(r['duration']);
    var tier = 0;
    var diff = 0;
    if (durationSec > 0 && d > 0) {
      diff = (d - durationSec).abs();
      // Album/single versions often differ a little; the live version is off
      // by more. Prefer close matches, accept up to maxDurDiff.
      tier = diff <= 3 ? 0 : 1;
      if (diff > maxDurDiff) continue;
    }
    if (tier < bestTier || (tier == bestTier && diff < bestDiff)) {
      bestTier = tier;
      bestDiff = diff;
      best = Uri.tryParse(url);
    }
  }
  return best;
}

/// lrc.red `/api/v1` result rows; also tolerates the `/search.json` shape (`hits`,
/// `isrc`, `title`, `artist`, `sync` = word|line|none).
List<Map<String, dynamic>>? _decodeLrcRedResults(String body) {
  Object? j;
  try {
    j = jsonDecode(body);
  } catch (_) {
    return null;
  }
  List<dynamic>? list;
  if (j is Map) {
    if (j['results'] is List) list = j['results'] as List;
    if (list == null && j['hits'] is List) list = j['hits'] as List;
  } else if (j is List) {
    list = j;
  }
  if (list == null) return null;
  final out = <Map<String, dynamic>>[];
  for (final e in list) {
    if (e is! Map) continue;
    final map = <String, dynamic>{};
    e.forEach((k, v) => map['$k'] = v);
    if (map['lyricsUrl'] == null && map['isrc'] is String) {
      map['lyricsUrl'] = '$_lrcRedBase/s/${map['isrc']}.ttml';
    }
    if (map['timing_type'] == null && map['sync'] != null) {
      map['timing_type'] = map['sync'];
    }
    out.add(map);
  }
  return out;
}

/// lrcmux JSON URL asking for word-level lyrics strictly.
Uri lrcMuxUrl({
  required String title,
  required String artist,
  String album = '',
  int durationSec = 0,
}) {
  return Uri.parse('$_lrcMuxBase/get').replace(
    queryParameters: {
      'artist': artist.trim(),
      'title': title.trim(),
      if (album.trim().isNotEmpty) 'album': album.trim(),
      if (durationSec > 0) 'duration': '$durationSec',
      'level': 'word',
      'strict': 'true',
      'format': 'json',
    },
  );
}

// ───────────────────────── Text normalisation ─────────────────────────

/// Folds text for comparison: drops bracketed suffixes like `(Live)`,
/// `[Remastered]`, `(feat. X)`, case, punctuation and whitespace. Works for
/// English and CJK alike (keeps letters/digits of any script).
String normText(String s, {bool stripBrackets = true}) {
  var t = s;
  if (stripBrackets) {
    t = t.replaceAll(RegExp(r'\s*[\(\[（【][^\)\]）】]*[\)\]）】]\s*'), ' ');
  }
  t = t.replaceAll(
    RegExp(
      r'\s+(feat\.?|ft\.?|featuring|with|vs\.?)\s+.*$',
      caseSensitive: false,
    ),
    ' ',
  );
  t = t.replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
  return t.toLowerCase();
}

Set<String> _artistTokens(String artist) {
  final out = <String>{};
  for (final part in artist.split(
    RegExp(
      r'[,&/、;]|(?:\s+(?:feat\.?|ft\.?|featuring|x)\s+)',
      caseSensitive: false,
    ),
  )) {
    final n = normText(part);
    if (n.length >= 2) out.add(n);
  }
  final whole = normText(artist);
  if (whole.isNotEmpty) out.add(whole);
  return out;
}

// ───────────────────────── TTML parsing ─────────────────────────

/// Parses a TTML timestamp: `mm:ss.sss`, `hh:mm:ss.sss`, seconds (`29.188`),
/// or `1234ms` → milliseconds; -1 when unparseable/empty.
int parseTtmlTime(String? raw) {
  final s = (raw ?? '').trim();
  if (s.isEmpty) return -1;
  final unit = RegExp(r'^([0-9.]+)(ms|s)$').firstMatch(s);
  if (unit != null) {
    final v = double.tryParse(unit.group(1)!);
    if (v == null) return -1;
    return (unit.group(2) == 'ms' ? v : v * 1000).round();
  }
  final parts = s.split(':');
  if (parts.length > 3) return -1;
  var totalMs = 0.0;
  for (var i = 0; i < parts.length; i++) {
    final v = double.tryParse(parts[i]);
    if (v == null || v < 0) return -1;
    totalMs += i == parts.length - 1
        ? v * 1000
        : i == parts.length - 2
        ? v * 60000
        : v * 3600000;
  }
  return totalMs.round();
}

final _pBlock = RegExp(
  r'<p\b([^>]*)>(.*?)</p>',
  dotAll: true,
  caseSensitive: false,
);

final _attrBegin = RegExp(r'\bbegin\s*=\s*"([^"]*)"');
final _attrEnd = RegExp(r'\bend\s*=\s*"([^"]*)"');
final _attrKey = RegExp(r'(?:lrc|itunes):key\s*=\s*"([^"]*)"');
final _spanOpen = RegExp(r'<span\b([^>]*)>', caseSensitive: false);
final _spanTag = RegExp(r'<span\b|</span>', caseSensitive: false);
final _roleAttr = RegExp(r'\bttm:role\s*=\s*"([^"]*)"');

/// Parses TTML (AMLL / Apple / lrc.red variants) into lines with per-word
/// timings. Lines without any timed word are skipped (instrumental gaps).
/// Works on text anywhere in the document (the `<body>` wrapper is not required).
List<WordSyncLine> parseTtml(String ttml) {
  final out = <WordSyncLine>[];
  for (final pm in _pBlock.allMatches(ttml)) {
    final attrs = pm.group(1) ?? '';
    final inner = pm.group(2) ?? '';
    final pBegin = parseTtmlTime(_attrBegin.firstMatch(attrs)?.group(1));
    final pEnd = parseTtmlTime(_attrEnd.firstMatch(attrs)?.group(1));
    final key = _attrKey.firstMatch(attrs)?.group(1) ?? '';
    final words = _parseTtmlSpans(inner);
    if (words.isEmpty) continue;
    final start = pBegin >= 0 ? pBegin : words.first.start;
    var end = pEnd > start ? pEnd : words.last.end;
    if (end < start) end = start;
    out.add(
      WordSyncLine(
        start: start,
        end: end,
        text: _assemble(words),
        words: words,
        id: key,
      ),
    );
  }
  out.sort((a, b) => a.start.compareTo(b.start));
  return out;
}

int _findClosingSpan(String s, int openStart) {
  var depth = 0;
  var i = openStart;
  while (i < s.length) {
    final m = _spanTag.firstMatch(s.substring(i));
    if (m == null) return s.length;
    final at = i + m.start;
    final len = m.end - m.start;
    if (m.group(0)!.startsWith('</')) {
      depth--;
      if (depth == 0) return at + len;
    } else {
      depth++;
    }
    i = at + len;
  }
  return s.length;
}

/// Walks the children of a `<p>`: timed `<span>`s are words; a wrapper such as
/// `<span ttm:role="x-bg">` (background vocal) is recursed into and its inner
/// spans become words in place. Untimed spans (translations/romanization) and
/// text outside spans are ignored except for the whitespace between words
/// (TTML separates word spans with a single space).
List<m.LyricWord> _parseTtmlSpans(String inner) {
  final words = <m.LyricWord>[];
  var i = 0;
  while (i < inner.length) {
    final sm = _spanOpen.firstMatch(inner.substring(i));
    if (sm == null) break;
    final openStart = i + sm.start;
    final attrs = sm.group(1) ?? '';
    final openEnd = i + sm.end;
    final role = _roleAttr.firstMatch(attrs)?.group(1)?.toLowerCase();
    final between = inner.substring(i, openStart);
    final hadSpace = between.isNotEmpty && between.trim().isEmpty;
    final closeEnd = _findClosingSpan(inner, openStart);
    final closed = closeEnd - 7 >= openEnd;
    final body = closed ? inner.substring(openEnd, closeEnd - 7) : '';
    i = closed ? closeEnd : openEnd;
    if (role != null && role != 'x-bg') continue; // x-translation / x-roman
    final b = parseTtmlTime(_attrBegin.firstMatch(attrs)?.group(1));
    final e = parseTtmlTime(_attrEnd.firstMatch(attrs)?.group(1));
    // A separating space belongs before this word: attach it to the end of
    // the previous word so the joined word text equals the display line.
    void spaceBefore() {
      if (!hadSpace || words.isEmpty || words.last.text.endsWith(' ')) return;
      final prev = words.removeLast();
      words.add(
        m.LyricWord(start: prev.start, end: prev.end, text: '${prev.text} '),
      );
    }

    if (body.contains('<span')) {
      // Wrapper span (e.g. x-bg): recurse for its timed children.
      final nested = _parseTtmlSpans(body);
      if (nested.isEmpty) continue;
      spaceBefore();
      words.addAll(nested);
      continue;
    }
    if (b < 0 || e < 0) continue;
    final text = _unescapeXml(_stripTags(body));
    if (text.trim().isEmpty) continue;
    spaceBefore();
    words.add(m.LyricWord(start: b, end: e < b ? b : e, text: text));
  }
  return words;
}

String _stripTags(String s) => s.replaceAll(RegExp(r'<[^>]*>'), '');

String _unescapeXml(String s) => s
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&#39;', "'")
    .replaceAll('&amp;', '&');

String _assemble(List<m.LyricWord> words) =>
    words.map((w) => w.text).join().replaceAll(RegExp(r'\s+'), ' ').trim();

// ───────────────────────── Enhanced LRC parsing ─────────────────────────

final _lrcLineStart = RegExp(r'^\s*\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
final _lrcWordTag = RegExp(r'<(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?>');

int _lrcStamp(String? min, String? sec, String? frac) {
  final f = (frac ?? '0').padRight(3, '0').substring(0, 3);
  return (int.parse(min!) * 60 + int.parse(sec!)) * 1000 + int.parse(f);
}

int _lrcTagMs(Match m) => _lrcStamp(m.group(1), m.group(2), m.group(3));

/// Parses enhanced LRC (`[mm:ss.xx]<mm:ss.xx>word<mm:ss.xx>word...`) into
/// lines with per-word timings. Lines without `<...>` word tags are skipped.
/// A trailing `<time>` tag with no text after it closes the last word.
List<WordSyncLine> parseEnhancedLrc(String lrc) {
  final out = <WordSyncLine>[];
  for (final raw in lrc.split(RegExp(r"\r?\n"))) {
    final line = raw.trim();
    final lm = _lrcLineStart.firstMatch(line);
    if (lm == null) continue;
    final lineStart = _lrcStamp(lm.group(1), lm.group(2), lm.group(3));
    final rest = line.substring(lm.end);
    final tags = _lrcWordTag.allMatches(rest).toList();
    if (tags.isEmpty) continue;
    final words = <m.LyricWord>[];
    final prefix = rest.substring(0, tags.first.start);
    if (prefix.trim().isNotEmpty) {
      words.add(
        m.LyricWord(start: lineStart, end: _lrcTagMs(tags.first), text: prefix),
      );
    }
    for (var i = 0; i < tags.length; i++) {
      final start = _lrcTagMs(tags[i]);
      final textEnd = i + 1 < tags.length ? tags[i + 1].start : rest.length;
      final text = _unescapeXml(rest.substring(tags[i].end, textEnd));
      // Empty text after a tag: that tag only closes the previous word.
      if (text.isEmpty) continue;
      final end = i + 1 < tags.length ? _lrcTagMs(tags[i + 1]) : start;
      words.add(
        m.LyricWord(start: start, end: end < start ? start : end, text: text),
      );
    }
    final text = _assemble(words);
    if (text.isEmpty) continue;
    final end = words.last.end > lineStart ? words.last.end : lineStart;
    out.add(WordSyncLine(start: lineStart, end: end, text: text, words: words));
  }
  out.sort((a, b) => a.start.compareTo(b.start));
  return out;
}

// ───────────────────────── lrcmux JSON parsing ─────────────────────────

/// Parses lrcmux `format=json`: `{track:{title,artist,duration,...}, meta:{level},
/// lines:[{text,start,end,words:[{text,start,end}]}]}`. Validated against the
/// local track: `meta.level == "word"`, title/artist match (when known) and
/// duration within [maxDurDiff] seconds. Returns null if it doesn't match.
List<WordSyncLine>? parseLrcMuxJson(
  String body, {
  required String title,
  required String artist,
  int durationSec = 0,
  int maxDurDiff = 3,
}) {
  Object? j;
  try {
    j = jsonDecode(body);
  } catch (_) {
    return null;
  }
  if (j is! Map) return null;
  final meta = j['meta'];
  if (meta is Map) {
    final level = '${meta['level'] ?? ''}'.toLowerCase();
    if (level.isNotEmpty && level != 'word') return null;
  }
  final track = j['track'];
  if (track is Map) {
    final rt = normText('${track['title'] ?? ''}');
    final wt = normText(title);
    if (wt.isNotEmpty && rt.isNotEmpty && rt != wt) return null;
    final ra = _artistTokens('${track['artist'] ?? ''}');
    final wa = _artistTokens(artist);
    if (wa.isNotEmpty && ra.isNotEmpty && !wa.any(ra.contains)) return null;
    final d = _int(track['duration']);
    if (durationSec > 0 && d > 0 && (d - durationSec).abs() > maxDurDiff) {
      return null;
    }
  }
  final lines = j['lines'];
  if (lines is! List) return null;
  final out = <WordSyncLine>[];
  for (final l in lines) {
    if (l is! Map) continue;
    final start = _int(l['start']);
    final end = _int(l['end']);
    final rawWords = l['words'];
    final words = <m.LyricWord>[];
    if (rawWords is List) {
      for (final w in rawWords) {
        if (w is! Map) continue;
        final t = '${w['text'] ?? ''}';
        if (t.isEmpty) continue;
        final s = _int(w['start']);
        final e = _int(w['end']);
        words.add(m.LyricWord(start: s, end: e < s ? s : e, text: t));
      }
    }
    if (words.isEmpty) continue;
    final rawText = '${l['text'] ?? ''}'.trim();
    out.add(
      WordSyncLine(
        start: start,
        end: end,
        text: rawText.isEmpty ? _assemble(words) : rawText,
        words: words,
      ),
    );
  }
  out.sort((a, b) => a.start.compareTo(b.start));
  return out;
}

// ───────────────────────── Matching to loaded lines ─────────────────────────

/// Matches fetched word-synced lines to the currently loaded lyric lines.
///
/// A fetched line attaches to a loaded line by start time (±[toleranceMs],
/// preferring the same text) or, when timing doesn't line up, by normalized
/// text. Each fetched line is used at most once. Returns loaded line index →
/// fetched line, or null when fewer than half of the loaded (non-empty) lines
/// matched (the fetched source is for a different recording / timing).
Map<int, WordSyncLine>? matchWordSyncLines(
  List<String> loadedTexts,
  List<int> loadedStarts,
  List<WordSyncLine> fetched, {
  int toleranceMs = 300,
}) {
  if (loadedTexts.length != loadedStarts.length || fetched.isEmpty) return null;
  final byText = <String, List<int>>{};
  for (var i = 0; i < fetched.length; i++) {
    byText.putIfAbsent(normText(fetched[i].text), () => []).add(i);
  }
  final used = List<bool>.filled(fetched.length, false);
  final result = <int, WordSyncLine>{};
  final pending = <int>[];

  bool textMatches(int i, WordSyncLine f) {
    final a = normText(loadedTexts[i]);
    if (a.isEmpty) return false;
    final b = normText(f.text);
    return a == b || (b.isNotEmpty && (a.contains(b) || b.contains(a)));
  }

  // Pass 1: start time within tolerance (prefer same text, then smallest delta).
  for (var i = 0; i < loadedTexts.length; i++) {
    final ls = loadedStarts[i];
    if (ls < 0 || loadedTexts[i].trim().isEmpty) continue;
    int? best;
    var bestScore = toleranceMs + 1;
    for (var k = 0; k < fetched.length; k++) {
      if (used[k]) continue;
      final d = (fetched[k].start - ls).abs();
      if (d > toleranceMs) continue;
      final score = d - (textMatches(i, fetched[k]) ? toleranceMs : 0);
      if (score < bestScore) {
        bestScore = score;
        best = k;
      }
    }
    if (best != null) {
      used[best] = true;
      result[i] = fetched[best];
    } else {
      pending.add(i);
    }
  }
  // Pass 2: by normalized text (exact first, then substring) for the rest.
  for (final i in pending) {
    final a = normText(loadedTexts[i]);
    if (a.isEmpty) continue;
    var found = false;
    for (final k in byText[a] ?? const <int>[]) {
      if (!used[k]) {
        used[k] = true;
        result[i] = fetched[k];
        found = true;
        break;
      }
    }
    if (found) continue;
    for (var k = 0; k < fetched.length; k++) {
      if (used[k]) continue;
      if (textMatches(i, fetched[k])) {
        used[k] = true;
        result[i] = fetched[k];
        break;
      }
    }
  }
  final nonEmpty = loadedTexts.where((t) => t.trim().isNotEmpty).length;
  if (nonEmpty == 0) return null;
  if (result.length * 2 < nonEmpty) return null;
  return result;
}

/// Re-fits word texts to the loaded line's display text so the karaoke sweep can
/// map words onto glyphs (see `np_lyrics.dart` `_wordTargets`): the words must
/// join to exactly the line text (modulo surrounding whitespace).
///
/// Returns null when the texts differ beyond whitespace — the caller then
/// drops the word timing for that line rather than show a sweep that doesn't
/// track the text.
List<m.LyricWord>? refitWords(String lineText, WordSyncLine synced) {
  final target = lineText.trim();
  if (target.isEmpty) return null;
  final joined = synced.words.map((w) => w.text).join();
  if (joined == lineText || joined.trim() == target) {
    return [
      for (final w in synced.words)
        m.LyricWord(
          start: w.start,
          end: w.end < w.start ? w.start : w.end,
          text: w.text,
        ),
    ];
  }
  // Must be the same text modulo whitespace and punctuation folding.
  if (normText(lineText) != normText(synced.text)) return null;
  // Walk both texts: assign each original character to the word it belongs to.
  final out = <m.LyricWord>[];
  var t = 0;
  for (final w in synced.words) {
    final want = w.text.replaceAll(RegExp(r'\s+'), '');
    final buf = StringBuffer();
    var taken = 0;
    while (t < lineText.length) {
      final ch = lineText[t];
      if (ch.trim().isEmpty) {
        buf.write(ch);
        t++;
        continue;
      }
      if (taken >= want.length) break;
      if (normText(ch) != normText(want[taken])) return null;
      buf.write(ch);
      t++;
      taken++;
    }
    if (taken < want.length) return null;
    if (buf.isEmpty) continue;
    out.add(
      m.LyricWord(
        start: w.start,
        end: w.end < w.start ? w.start : w.end,
        text: buf.toString(),
      ),
    );
  }
  if (lineText.substring(t).trim().isNotEmpty) return null;
  if (out.isEmpty) return null;
  if (out.map((w) => w.text).join() != lineText) return null;
  return out;
}

// ───────────────────────── Cache ─────────────────────────

/// Disk cache stored as JSON (`word_sync_cache.json` under the app support dir).
/// Positive entries store the fetched lines; negative entries mark a miss so a
/// track is only looked up once. Oldest entries are evicted past [cap].
class WordSyncCache {
  WordSyncCache(
    this.path, {
    this.cap = 200,
    this.ttl = const Duration(days: 30),
  });

  static const fileName = 'word_sync_cache.json';
  final String path;
  final int cap;
  final Duration ttl;

  Map<String, dynamic>? _entries;
  bool _dirty = false;

  Map<String, dynamic> _load() {
    if (_entries != null) return _entries!;
    try {
      final f = File(path);
      if (f.existsSync()) {
        final j = jsonDecode(f.readAsStringSync());
        if (j is Map && j['entries'] is Map) {
          final m = <String, dynamic>{};
          (j['entries'] as Map).forEach((k, v) {
            if (k is String && v is Map) m[k] = Map<String, dynamic>.from(v);
          });
          _entries = m;
          return m;
        }
      }
    } catch (_) {
      // Corrupt cache: start over.
    }
    _entries = <String, dynamic>{};
    return _entries!;
  }

  bool _fresh(Map entry) {
    final at = _int(entry['at']);
    if (at <= 0) return false;
    final age = DateTime.now().millisecondsSinceEpoch - at;
    return age >= 0 && age <= ttl.inMilliseconds;
  }

  /// Returns the cached entry for [key] (positive: `{'lines': [...]}`;
  /// negative: `{'miss': true}`), or null when missing/expired.
  Map<String, dynamic>? get(String key) {
    final m = _load();
    final e = m[key];
    if (e is! Map) return null;
    if (!_fresh(e)) {
      m.remove(key);
      _dirty = true;
      return null;
    }
    return Map<String, dynamic>.from(e);
  }

  void put(String key, Map<String, dynamic> value) {
    final m = _load();
    m.remove(key);
    m[key] = {...value, 'at': DateTime.now().millisecondsSinceEpoch};
    while (m.length > cap) {
      String? oldest;
      var oldestAt = 1 << 62;
      for (final e in m.entries) {
        final at = e.value is Map ? _int((e.value as Map)['at']) : 0;
        if (at < oldestAt) {
          oldestAt = at;
          oldest = e.key;
        }
      }
      if (oldest == null) break;
      m.remove(oldest);
    }
    _dirty = true;
  }

  void putLines(String key, List<WordSyncLine> lines, {String source = ''}) {
    put(key, {
      'source': source,
      'lines': [for (final l in lines) l.toJson()],
    });
  }

  void putMiss(String key) => put(key, {'miss': true});

  /// Writes the cache to disk when changed.
  void flush() {
    if (!_dirty || _entries == null) return;
    try {
      final f = File(path);
      f.parent.createSync(recursive: true);
      final tmp = File('$path.tmp');
      tmp.writeAsStringSync(jsonEncode({'version': 1, 'entries': _entries}));
      tmp.renameSync(path);
      _dirty = false;
    } catch (e) {
      AppLog.write('W', 'word_sync: cache write failed: $e');
    }
  }
}

// ───────────────────────── Orchestration ─────────────────────────

/// The track metadata the enrichment needs.
class WordSyncQuery {
  const WordSyncQuery({
    required this.key,
    this.source = '',
    this.songId = '',
    required this.title,
    required this.artist,
    this.album = '',
    this.durationSec = 0,
  });

  /// Cache key (Track.key: `source:id`).
  final String key;
  final String source;
  final String songId;
  final String title, artist, album;
  final int durationSec;
}

/// A fetch result: parsed lines plus the source name (for attribution/logs).
class WordSyncResult {
  const WordSyncResult(this.source, this.lines);
  final String source;
  final List<WordSyncLine> lines;
}

/// Fetcher used in production; tests may swap it for a fake.
WordSyncFetcher wordSyncFetcher = httpWordSyncFetcher;

/// Request headers: a User-Agent naming the app (lrc.red and lrcmux require it).
const wordSyncHeaders = <String, String>{
  'User-Agent': 'JMusic-TV/1.0 (https://github.com/zhuzhengjundev/JMusic) word-sync-lyrics',
  'Accept': 'application/json, application/ttml+xml, text/xml, */*',
};

/// Runs the enabled sources in priority order until one yields word-synced
/// lines. Never throws (network errors are logged and skipped).
Future<WordSyncResult?> fetchWordSync(
  WordSyncQuery q,
  WordSyncFetcher fetcher, {
  bool enableAmll = true,
  bool enableLrcRed = true,
  bool enableLrcMux = true,
}) async {
  Future<String?> get(Uri url) async {
    try {
      return await fetcher(
        url,
        headers: wordSyncHeaders,
      ).timeout(const Duration(seconds: 10));
    } catch (e) {
      AppLog.write('W', 'word_sync: ${url.host} failed: $e');
      return null;
    }
  }

  // 1. AMLL TTML DB (NetEase id, CC0).
  if (enableAmll) {
    final url = amllTtmlUrl(q.source, q.songId);
    if (url != null) {
      final body = await get(url);
      if (body != null && body.isNotEmpty) {
        final lines = parseTtml(body);
        if (lines.isNotEmpty) return WordSyncResult('amll', lines);
      }
    }
  }

  final hasText = q.title.trim().isNotEmpty && q.artist.trim().isNotEmpty;

  // 2. lrc.red: search by title+artist, pick a word-synced hit, fetch TTML.
  if (enableLrcRed && hasText) {
    final search = await get(lrcRedSearchUrl(q.title, q.artist));
    if (search != null && search.isNotEmpty) {
      final ttmlUrl = pickLrcRedResult(
        search,
        title: q.title,
        artist: q.artist,
        durationSec: q.durationSec,
      );
      if (ttmlUrl != null && ttmlUrl.scheme == 'https') {
        final body = await get(ttmlUrl);
        if (body != null && body.isNotEmpty) {
          final lines = parseTtml(body);
          if (lines.isNotEmpty) return WordSyncResult('lrc.red', lines);
        }
      }
    }
  }

  // 3. lrcmux: strict word-level JSON, duration validated.
  if (enableLrcMux && hasText) {
    final body = await get(
      lrcMuxUrl(
        title: q.title,
        artist: q.artist,
        album: q.album,
        durationSec: q.durationSec,
      ),
    );
    if (body != null && body.isNotEmpty) {
      final lines = parseLrcMuxJson(
        body,
        title: q.title,
        artist: q.artist,
        durationSec: q.durationSec,
      );
      if (lines != null && lines.isNotEmpty) {
        return WordSyncResult('lrcmux', lines);
      }
    }
  }
  return null;
}

/// Production fetcher: plain HTTPS GET via [HttpClient] (system proxy applies
/// through the app's HttpOverrides). Returns the body on HTTP 200, null otherwise.
/// Never throws.
Future<String?> httpWordSyncFetcher(
  Uri url, {
  Map<String, String>? headers,
}) async {
  final http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..userAgent = wordSyncHeaders['User-Agent'];
  try {
    final req = await http.getUrl(url);
    headers?.forEach((k, v) {
      if (k.toLowerCase() != 'user-agent') req.headers.set(k, v);
    });
    final res = await req.close().timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) {
      await res.drain<void>();
      AppLog.write('W', 'word_sync: ${url.host} HTTP ${res.statusCode}');
      return null;
    }
    return await utf8.decodeStream(res).timeout(const Duration(seconds: 10));
  } catch (e) {
    AppLog.write('W', 'word_sync: ${url.host} error: $e');
    return null;
  } finally {
    http.close(force: true);
  }
}

/// Loads word-synced lines for [q] from the cache or the network.
/// Returns the lines or null (negative cache / no match).
Future<WordSyncResult?> resolveWordSync(
  WordSyncQuery q,
  WordSyncFetcher fetcher,
  WordSyncCache cache, {
  bool enableAmll = true,
  bool enableLrcRed = true,
  bool enableLrcMux = true,
}) async {
  final hit = cache.get(q.key);
  if (hit != null) {
    if (hit['miss'] == true) return null;
    final raw = hit['lines'];
    if (raw is List) {
      final lines = <WordSyncLine>[];
      for (final e in raw) {
        final l = WordSyncLine.fromJson(e);
        if (l != null) lines.add(l);
      }
      if (lines.isNotEmpty) {
        return WordSyncResult('${hit['source'] ?? ''}', lines);
      }
    }
    return null;
  }
  final r = await fetchWordSync(
    q,
    fetcher,
    enableAmll: enableAmll,
    enableLrcRed: enableLrcRed,
    enableLrcMux: enableLrcMux,
  );
  if (r == null) {
    cache.putMiss(q.key);
  } else {
    cache.putLines(q.key, r.lines, source: r.source);
  }
  cache.flush();
  return r;
}

/// Applies [result] to the currently loaded lines ([texts]/[starts]) and
/// returns the per-line word lists (null = no words for that line), or null
/// when the result doesn't align with the loaded lyrics (fewer than half of
/// the lines match, or too few lines keep their word timing after re-fitting).
List<List<m.LyricWord>?>? applyWordSync(
  List<String> texts,
  List<int> starts,
  WordSyncResult result, {
  int toleranceMs = 300,
}) {
  final matched = matchWordSyncLines(
    texts,
    starts,
    result.lines,
    toleranceMs: toleranceMs,
  );
  if (matched == null) return null;
  final out = List<List<m.LyricWord>?>.filled(texts.length, null);
  for (final e in matched.entries) {
    final words = refitWords(texts[e.key], e.value);
    if (words != null && words.isNotEmpty) out[e.key] = words;
  }
  final nonEmpty = texts.where((t) => t.trim().isNotEmpty).length;
  if (out.where((w) => w != null).length * 2 < nonEmpty) return null;
  return out;
}
