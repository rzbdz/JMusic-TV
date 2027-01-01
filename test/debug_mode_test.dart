import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/debug.dart';
import 'package:yesplaymusic/debug_net.dart';
import 'package:yesplaymusic/debug_overlay.dart';
import 'package:yesplaymusic/log.dart';
import 'package:yesplaymusic/state.dart';

/// A real HttpClient even when flutter_test installed its 400-returning mock.
class _RealOverrides extends HttpOverrides {}

void main() {
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('ypm_debug_');
    resetDebugForTest();
  });
  tearDown(() {
    setDebugEnabled(false, supportDir: tmp.path);
    AppLog.close();
    resetDebugForTest();
    tmp.deleteSync(recursive: true);
  });

  test('off by default: debugLog does nothing and nothing is printed', () {
    initDebug(supportDir: tmp.path);
    expect(debugEnabled, isFalse);
    debugLog('T', 'ignored');
    debugNetStart('GET', Uri.parse('http://example.com/a'));
    debugNetEnd('GET', Uri.parse('http://example.com/a'), 5, status: 200);
    expect(debugRing, isEmpty);
    expect(debugNetRecent, isEmpty);
    expect(debugInflight, 0);
    expect(debugLogFilePath, isNotNull);
  });

  test('toggle persists in prefs.json and is restored by initDebug', () {
    initDebug(supportDir: tmp.path);
    setDebugEnabled(true, supportDir: tmp.path);
    expect(debugEnabled, isTrue);
    expect(debugEnabledNotifier.value, isTrue);
    final prefs = jsonDecode(
      File(p.join(tmp.path, 'prefs.json')).readAsStringSync(),
    ) as Map;
    expect(prefs['debug_enabled'], isTrue);
    // Keeps unrelated keys already in prefs.json.
    setDebugEnabled(false, supportDir: tmp.path);
    expect(debugEnabled, isFalse);
    resetDebugForTest();
    initDebug(supportDir: tmp.path);
    expect(debugEnabled, isFalse);

    setDebugEnabled(true, supportDir: tmp.path);
    resetDebugForTest();
    initDebug(supportDir: tmp.path);
    expect(debugEnabled, isTrue);
  });

  test('ring keeps the last 500 lines and redacts secrets', () {
    initDebug(supportDir: tmp.path);
    setDebugEnabled(true, supportDir: tmp.path);
    debugLog('T', 'hello token=secretvalue');
    expect(debugRing.last.message, 'hello token=***');
    for (var i = 0; i < 600; i++) {
      debugLog('T', 'line $i');
    }
    final ring = debugRing;
    expect(ring.length, debugRingCapacity);
    expect(ring.first.message, 'line 100');
    expect(ring.last.message, 'line 599');
  });

  test('on: logs are exported to debug-log.txt', () {
    initDebug(supportDir: tmp.path);
    setDebugEnabled(true, supportDir: tmp.path);
    debugLog('NET', '← GET http://x/y 200 3ms');
    exportDebugLog();
    final f = File(p.join(tmp.path, 'debug-log.txt'));
    expect(f.existsSync(), isTrue);
    expect(f.readAsStringSync(), contains('[NET] ← GET http://x/y 200 3ms'));
  });

  test('errors are kept even when debug mode is off', () {
    initDebug(supportDir: tmp.path);
    debugRecordError(StateError('boom'), stack: StackTrace.current);
    expect(lastError, contains('boom'));
    expect(lastErrorAt, isNotNull);
    expect(debugRing.single.tag, 'ERR');
    debugLog('T', 'still ignored');
    expect(debugRing.length, 1);
  });

  test('network counters track in-flight requests only while on', () {
    debugNetStart('GET', Uri.parse('http://x/a'));
    expect(debugInflight, 0);
    initDebug(supportDir: tmp.path);
    setDebugEnabled(true, supportDir: tmp.path);
    debugNetStart('GET', Uri.parse('http://x/a?token=abc'));
    debugNetStart('POST', Uri.parse('http://x/b'));
    expect(debugInflight, 2);
    debugNetEnd('GET', Uri.parse('http://x/a'), 12, status: 200, bytes: 34);
    expect(debugInflight, 1);
    debugNetEnd('POST', Uri.parse('http://x/b'), 40, error: 'timeout');
    expect(debugInflight, 0);
    expect(debugNetRecent.length, 2);
    expect(debugNetRecent.first, contains('200 12ms 34 B'));
    expect(debugNetRecent.last, contains('ERR timeout 40ms'));
    expect(debugRing.any((e) => e.message.contains('token=***')), isTrue);
  });

  test('AppLog errors reach the debug buffer regardless of the switch', () {
    AppLog.init(tmp.path);
    AppLog.captureErrors();
    PlatformDispatcher.instance.onError!(
      StateError('late'),
      StackTrace.current,
    );
    expect(lastError, contains('late'));
    expect(debugEnabled, isFalse);
  });

  test('AppLog debugPrint lines land in the ring while on', () {
    AppLog.init(tmp.path);
    AppLog.captureErrors();
    initDebug(supportDir: tmp.path);
    debugPrint('[plugin demo] info: hello');
    expect(debugRing, isEmpty); // off
    setDebugEnabled(true, supportDir: tmp.path);
    debugPrint('[plugin demo] warn: careful');
    expect(debugRing.last.tag, 'PLUGIN');
    expect(debugRing.last.message, contains('careful'));
  });

  test(
    'debugWrapHttpClient logs requests when on and passes through when off',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((req) {
        req.response
          ..write('ok')
          ..close();
      });
      final url = Uri.parse('http://127.0.0.1:${server.port}/hello?x=1');
      Future<void> fetch() async {
        final client = HttpOverrides.runZoned(
          () => debugWrapHttpClient(HttpClient()),
          createHttpClient: (ctx) => _RealOverrides().createHttpClient(ctx),
        );
        final req = await client.getUrl(url);
        final res = await req.close();
        await res.drain<void>();
        expect(res.statusCode, 200);
        client.close();
      }

      initDebug(supportDir: tmp.path);
      await fetch();
      expect(debugRing, isEmpty);
      setDebugEnabled(true, supportDir: tmp.path);
      await fetch();
      expect(debugRing.any((e) => e.message.contains('→ GET $url')), isTrue);
      expect(
        debugRing.any((e) => e.tag == 'NET' && e.message.contains('200')),
        isTrue,
      );
      expect(debugInflight, 0);
    },
  );

  testWidgets('DebugPanel shows the lines it is given', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: DebugPanel(lines: ['frame 60 fps', 'mcp running']),
      ),
    );
    expect(find.text('frame 60 fps'), findsOneWidget);
    expect(find.text('mcp running'), findsOneWidget);
  });

  testWidgets('F12 toggles the overlay and it does not take focus', (
    tester,
  ) async {
    final app = AppState();
    addTearDown(app.dispose);
    final node = FocusNode();
    addTearDown(node.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: DebugOverlay(
          state: app,
          child: Focus(
            focusNode: node,
            autofocus: true,
            child: const SizedBox(width: 10, height: 10),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(node.hasFocus, isTrue);
    expect(find.byType(DebugPanel), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.f12);
    await tester.pump();
    expect(debugEnabled, isTrue);
    expect(find.byType(DebugPanel), findsOneWidget);
    expect(node.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.f12);
    await tester.pump();
    expect(debugEnabled, isFalse);
    expect(find.byType(DebugPanel), findsNothing);
  });
}
