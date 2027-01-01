// Tests for the TV Now Playing blurred-cover backdrop (port of am_atv
// ArtworkBackdropImage.kt::rememberBlurredBackdrop + BrowseBackdrop.kt).

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/motion.dart';
import 'package:yesplaymusic/tv.dart' as tv;
import 'package:yesplaymusic/tv/np/np_backdrop.dart';

/// Reference tone-map for a solid colour (lo == hi → luma maps to the middle
/// of the range), mirroring npBlurBackdropRgba.
int toned(int r, int g, int b, int channel) {
  final gray = r * 0.2126 + g * 0.7152 + b * 0.0722;
  const lt = (npBackdropLumaMin + npBackdropLumaMax) / 2;
  return (lt + (channel - gray) * npBackdropChroma).round().clamp(0, 255);
}

Uint8List solidRgba(int size, int r, int g, int b, {int a = 255}) {
  final out = Uint8List(size * size * 4);
  for (var i = 0; i < size * size; i++) {
    out[i * 4] = r;
    out[i * 4 + 1] = g;
    out[i * 4 + 2] = b;
    out[i * 4 + 3] = a;
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('npBlurBackdropRgba', () {
    test('solid mid-grey stays uniform (blur is a no-op) and maps to mid-range', () {
      const size = npBackdropSize;
      final input = solidRgba(size, 128, 128, 128);
      final out = npBlurBackdropRgba(input, size);
      expect(out.length, size * size * 4);
      final expected = ((npBackdropLumaMin + npBackdropLumaMax) / 2).round();
      expect(expected, 90);
      for (var i = 0; i < size * size; i++) {
        expect(out[i * 4], expected, reason: 'pixel $i R');
        expect(out[i * 4 + 1], expected, reason: 'pixel $i G');
        expect(out[i * 4 + 2], expected, reason: 'pixel $i B');
        expect(out[i * 4 + 3], 255, reason: 'pixel $i A');
      }
      // Input is not modified.
      expect(input[0], 128);
    });

    test('a black/white split blurs across the seam; edges keep the tone-curve ends', () {
      const size = npBackdropSize;
      final input = Uint8List(size * size * 4);
      for (var y = 0; y < size; y++) {
        for (var x = 0; x < size; x++) {
          final v = x >= size ~/ 2 ? 255 : 0;
          final o = (y * size + x) * 4;
          input[o] = v;
          input[o + 1] = v;
          input[o + 2] = v;
          input[o + 3] = 255;
        }
      }
      final out = npBlurBackdropRgba(input, size);
      int channelAt(int x, int y) => out[(y * size + x) * 4];

      // Auto-level: the darkest corner lands near LumaMin, the brightest near
      // LumaMax (the blurred extremes are a little off 0 / 255).
      expect(channelAt(0, 0), lessThan(60));
      expect(channelAt(0, 48), lessThan(60));
      expect(channelAt(95, 95), greaterThan(125));
      expect(channelAt(95, 48), greaterThan(125));
      // The seam sits around the middle of the range (~90).
      final seamL = channelAt(47, 48);
      final seamR = channelAt(48, 48);
      expect(seamL, greaterThan(70));
      expect(seamL, lessThan(112));
      expect(seamR, greaterThan(70));
      expect(seamR, lessThan(112));
      expect((seamL - seamR).abs(), lessThanOrEqualTo(6));

      // Blur spreads monotonically out from the seam.
      expect(channelAt(20, 48), lessThan(seamL));
      expect(channelAt(75, 48), greaterThan(seamR));
      // Rows away from the seam are identical (vertical pass on columns).
      expect(channelAt(47, 0), seamL);
      expect(channelAt(47, 95), seamL);
      // Every pixel is neutral grey and opaque.
      for (var i = 0; i < size * size; i++) {
        expect(out[i * 4], out[i * 4 + 1]);
        expect(out[i * 4], out[i * 4 + 2]);
        expect(out[i * 4 + 3], 255);
      }
    });

    test('vivid red keeps its chroma (no grey wash)', () {
      const size = npBackdropSize;
      final input = solidRgba(size, 255, 0, 0);
      final out = npBlurBackdropRgba(input, size);
      final r = toned(255, 0, 0, 255);
      final g = toned(255, 0, 0, 0);
      final b = toned(255, 0, 0, 0);
      expect(r, 255);
      expect(g, closeTo(28, 1));
      expect(b, closeTo(28, 1));
      expect(r, greaterThan(g));
      // The cover's chroma survives: red stays strongly red.
      expect(r - g, greaterThan(180));
      for (var i = 0; i < size * size; i++) {
        expect(out[i * 4], r);
        expect(out[i * 4 + 1], g);
        expect(out[i * 4 + 2], b);
        expect(out[i * 4 + 3], 255);
      }
    });

    test('neutral white and black (flat luma) both map to the mid-range', () {
      const size = npBackdropSize;
      final white = npBlurBackdropRgba(solidRgba(size, 255, 255, 255), size);
      final black = npBlurBackdropRgba(solidRgba(size, 0, 0, 0), size);
      expect(white[0], 90);
      expect(white[1], 90);
      expect(white[2], 90);
      expect(black[0], 90);
      expect(black[1], 90);
      expect(black[2], 90);
    });

    test('a dim, low-contrast cover with colour gets lifted and saturated', () {
      const size = npBackdropSize;
      // 60..100 luma, slightly orange (r 100 → g 80 → b 60 across the row).
      final input = Uint8List(size * size * 4);
      for (var y = 0; y < size; y++) {
        for (var x = 0; x < size; x++) {
          final k = x / (size - 1); // 0 → 1 left to right
          final o = (y * size + x) * 4;
          input[o] = (60 + 40 * k).round();
          input[o + 1] = (48 + 32 * k).round();
          input[o + 2] = (36 + 24 * k).round();
          input[o + 3] = 255;
        }
      }
      final out = npBlurBackdropRgba(input, size);
      int ch(int x, int y, int c) => out[(y * size + x) * 4 + c];
      // Left and right extremes spread across the full output range.
      expect(ch(0, 48, 0), lessThan(80));
      expect(ch(95, 48, 0), greaterThan(120));
      // R > G > B everywhere (warm hue preserved).
      for (final x in [0, 48, 95]) {
        expect(ch(x, 48, 0), greaterThan(ch(x, 48, 1)));
        expect(ch(x, 48, 1), greaterThan(ch(x, 48, 2)));
      }
    });
  });

  group('npDownsampleRgba / npPrepareBackdropRgba', () {
    test('bilinearly rescales a 192×96 red/blue split to 96×96', () {
      final src = Uint8List(192 * 96 * 4);
      for (var y = 0; y < 96; y++) {
        for (var x = 0; x < 192; x++) {
          final o = (y * 192 + x) * 4;
          final red = x < 96;
          src[o] = red ? 255 : 0;
          src[o + 1] = 0;
          src[o + 2] = red ? 0 : 255;
          src[o + 3] = 255;
        }
      }
      final out = npDownsampleRgba(src, 192, 96, 96);
      expect(out.length, 96 * 96 * 4);
      expect([out[0], out[1], out[2], out[3]], [255, 0, 0, 255]);
      final right = (95) * 4;
      expect([out[right], out[right + 1], out[right + 2], out[right + 3]], [0, 0, 255, 255]);
      // The two halves stay separated at the centre columns (47 red, 48 blue).
      final leftMid = (47) * 4;
      final rightMid = (48) * 4;
      expect(out[leftMid], greaterThan(100));
      expect(out[leftMid + 2], 0);
      expect(out[rightMid], 0);
      expect(out[rightMid + 2], greaterThan(100));
    });

    test('npPrepareBackdropRgba handles a non-square source', () {
      final src = solidRgba(96, 255, 255, 255); // 96×96 white
      final srcTall = Uint8List(48 * 96 * 4);
      for (var i = 0; i < 48 * 96; i++) {
        srcTall[i * 4] = src[i * 4];
        srcTall[i * 4 + 1] = src[i * 4 + 1];
        srcTall[i * 4 + 2] = src[i * 4 + 2];
        srcTall[i * 4 + 3] = 255;
      }
      final out = npPrepareBackdropRgba(srcTall, 96, 48);
      expect(out.length, 96 * 96 * 4);
      expect(out[0], 90);
      expect(out[1], 90);
      expect(out[2], 90);
      expect(out[3], 255);
    });
  });

  group('NpBackdrop widget', () {
    late ui.Image imageA;
    late ui.Image imageB;

    setUp(() async {
      debugSetReduceMotionPref(kReduceMotionAuto);
      tv.tvLayout = false;
      imageA = await createTestImage(width: 8, height: 8);
      imageB = await createTestImage(width: 8, height: 8);
    });

    tearDown(() {
      debugSetReduceMotionPref(kReduceMotionAuto);
      tv.tvLayout = false;
      debugClearNpBackdropCache();
    });

    testWidgets('placeholder is shown for an empty coverId', (tester) async {
      await tester.pumpWidget(const NpBackdrop(coverId: ''));
      await tester.pump();
      expect(find.byKey(const ValueKey('np-backdrop')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-backdrop-placeholder')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-backdrop-img')), findsNothing);
      expect(find.byKey(const ValueKey('np-backdrop-vignette')), findsOneWidget);
      expect(find.byType(RawImage), findsNothing);
    });

    testWidgets('placeholder is shown when the cover fails to load', (tester) async {
      await tester.pumpWidget(NpBackdrop(coverId: 'x', loader: (_) async => null));
      await tester.pump();
      expect(find.byKey(const ValueKey('np-backdrop-placeholder')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-backdrop-img')), findsNothing);

      await tester.pumpWidget(
        NpBackdrop(
          key: const ValueKey('throwing'),
          coverId: 'y',
          loader: (_) => Future<ui.Image?>.error(StateError('no cover')),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('np-backdrop-placeholder')), findsOneWidget);
      expect(find.byKey(const ValueKey('np-backdrop-img')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('bottomVignette can be disabled', (tester) async {
      await tester.pumpWidget(
        const NpBackdrop(coverId: '', bottomVignette: false),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('np-backdrop-vignette')), findsNothing);
      expect(find.byKey(const ValueKey('np-backdrop-placeholder')), findsOneWidget);
    });

    testWidgets('injected loader shows a full-screen RawImage and no tickers at rest', (tester) async {
      ui.Image? loaded;
      await tester.pumpWidget(
        NpBackdrop(
          coverId: 'a',
          loader: (id) async {
            expect(id, 'a');
            loaded = imageA.clone();
            return loaded;
          },
        ),
      );
      await tester.pumpAndSettle();
      final finder = find.byKey(const ValueKey('np-backdrop-img'));
      expect(finder, findsOneWidget);
      final raw = tester.widget<RawImage>(finder);
      expect(identical(raw.image, loaded), isTrue);
      expect(raw.fit, BoxFit.cover);
      expect(raw.filterQuality, FilterQuality.low);
      expect(find.byKey(const ValueKey('np-backdrop-placeholder')), findsNothing);
      expect(find.byType(FadeTransition), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('switching coverId debounces 300 ms, keeps the old image, then crossfades 700 ms', (tester) async {
      final calls = <String>[];
      final loaded = <String, ui.Image>{};
      Future<ui.Image?> loader(String id) async {
        calls.add(id);
        final src = id == 'a' ? imageA : (id == 'b' ? imageB : null);
        if (src == null) return null;
        final clone = src.clone();
        loaded[id] = clone;
        return clone;
      }

      await tester.pumpWidget(NpBackdrop(coverId: 'a', loader: loader));
      await tester.pumpAndSettle();
      expect(calls, ['a']);
      expect(
        identical(tester.widget<RawImage>(find.byKey(const ValueKey('np-backdrop-img'))).image, loaded['a']),
        isTrue,
      );

      await tester.pumpWidget(NpBackdrop(coverId: 'b', loader: loader));
      expect(calls, ['a'], reason: 'no load before the debounce');
      await tester.pump(const Duration(milliseconds: 299));
      expect(calls, ['a']);
      expect(find.byType(RawImage), findsOneWidget);
      expect(
        identical(tester.widget<RawImage>(find.byKey(const ValueKey('np-backdrop-img'))).image, loaded['a']),
        isTrue,
      );

      // Debounce fires at 300 ms; the loader resolves on a microtask.
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(calls, ['a', 'b']);
      expect(find.byType(RawImage), findsNWidgets(2));
      final top = tester.widget<RawImage>(find.byKey(const ValueKey('np-backdrop-img')));
      expect(identical(top.image, loaded['b']), isTrue);
      final raws = tester.widgetList<RawImage>(find.byType(RawImage)).toList();
      expect(raws.any((r) => identical(r.image, loaded['a'])), isTrue,
          reason: 'old image stays underneath during the fade');
      final startOpacity = tester.widget<FadeTransition>(find.byType(FadeTransition)).opacity.value;
      expect(startOpacity, lessThan(0.05));

      await tester.pump(const Duration(milliseconds: 350));
      final midOpacity = tester.widget<FadeTransition>(find.byType(FadeTransition)).opacity.value;
      expect(midOpacity, greaterThan(0.1));
      expect(midOpacity, lessThan(1));
      expect(find.byType(RawImage), findsNWidgets(2));

      await tester.pump(const Duration(milliseconds: 360));
      await tester.pump();
      expect(find.byType(FadeTransition), findsNothing);
      expect(find.byType(RawImage), findsOneWidget);
      expect(
        identical(tester.widget<RawImage>(find.byKey(const ValueKey('np-backdrop-img'))).image, loaded['b']),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('switching to an empty coverId falls back to the placeholder after debounce', (tester) async {
      final loaded = <String, ui.Image>{};
      Future<ui.Image?> loader(String id) async {
        if (id != 'a') return null;
        final clone = imageA.clone();
        loaded['a'] = clone;
        return clone;
      }

      await tester.pumpWidget(NpBackdrop(coverId: 'a', loader: loader));
      await tester.pumpAndSettle();
      expect(find.byType(RawImage), findsOneWidget);

      await tester.pumpWidget(NpBackdrop(coverId: '', loader: loader));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(RawImage), findsOneWidget, reason: 'old cover kept during debounce');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(find.byType(RawImage), findsNothing);
      expect(find.byKey(const ValueKey('np-backdrop-placeholder')), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('a failing switch keeps the last complete backdrop', (tester) async {
      await tester.pumpWidget(
        NpBackdrop(
          coverId: 'a',
          loader: (id) async => id == 'a' ? imageA.clone() : null,
        ),
      );
      await tester.pumpAndSettle();
      final first = tester.widget<RawImage>(find.byKey(const ValueKey('np-backdrop-img'))).image;

      await tester.pumpWidget(
        NpBackdrop(
          coverId: 'broken',
          loader: (id) async => id == 'a' ? imageA.clone() : null,
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.byKey(const ValueKey('np-backdrop-placeholder')), findsNothing);
      expect(find.byType(RawImage), findsOneWidget);
      expect(
        identical(tester.widget<RawImage>(find.byKey(const ValueKey('np-backdrop-img'))).image, first),
        isTrue,
      );
    });

    testWidgets('reduceMotion swaps instantly with no fade and no tickers', (tester) async {
      debugSetReduceMotionPref(kReduceMotionOn);
      final loaded = <String, ui.Image>{};
      Future<ui.Image?> loader(String id) async {
        final src = id == 'a' ? imageA : imageB;
        final clone = src.clone();
        loaded[id] = clone;
        return clone;
      }

      await tester.pumpWidget(NpBackdrop(coverId: 'a', loader: loader));
      await tester.pump();
      await tester.pump();
      expect(
        identical(tester.widget<RawImage>(find.byKey(const ValueKey('np-backdrop-img'))).image, loaded['a']),
        isTrue,
      );

      await tester.pumpWidget(NpBackdrop(coverId: 'b', loader: loader));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.byType(FadeTransition), findsNothing);
      expect(find.byType(RawImage), findsOneWidget);
      expect(
        identical(tester.widget<RawImage>(find.byKey(const ValueKey('np-backdrop-img'))).image, loaded['b']),
        isTrue,
      );
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('default path: resolves a real cover file, blurs/tone-maps it to 96×96', (tester) async {
      late Directory dir;
      late File file;
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('np_backdrop_test');
        file = File('${dir.path}/cover.png');
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawRect(
          const Rect.fromLTWH(0, 0, 48, 32),
          Paint()..color = const Color(0xFFFF0000),
        );
        final picture = recorder.endRecording();
        final image = await picture.toImage(48, 32);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        picture.dispose();
        image.dispose();
        await file.writeAsBytes(data!.buffer.asUint8List());
      });
      addTearDown(() async {
        await tester.runAsync(() => dir.delete(recursive: true));
      });

      await tester.pumpWidget(NpBackdrop(coverId: file.path));
      // Real async work (file read, decode, isolate pixel pass, image decode).
      for (var i = 0; i < 50; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
        if (find.byKey(const ValueKey('np-backdrop-img')).evaluate().isNotEmpty) break;
      }
      final finder = find.byKey(const ValueKey('np-backdrop-img'));
      expect(finder, findsOneWidget);
      final raw = tester.widget<RawImage>(finder);
      expect(raw.image!.width, npBackdropSize);
      expect(raw.image!.height, npBackdropSize);
      expect(tester.takeException(), isNull);
    });

    testWidgets('disposing during debounce, fade or a pending load does not throw', (tester) async {
      final loaded = <String, ui.Image>{};
      Future<ui.Image?> loader(String id) async {
        final src = id == 'a' ? imageA : imageB;
        final clone = src.clone();
        loaded[id] = clone;
        return clone;
      }

      // Dispose while the 300 ms debounce is pending.
      await tester.pumpWidget(NpBackdrop(coverId: 'a', loader: loader));
      await tester.pumpAndSettle();
      await tester.pumpWidget(NpBackdrop(coverId: 'b', loader: loader));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);

      // Dispose mid-crossfade.
      await tester.pumpWidget(NpBackdrop(coverId: 'a', loader: loader));
      await tester.pumpAndSettle();
      await tester.pumpWidget(NpBackdrop(coverId: 'b', loader: loader));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(FadeTransition), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);

      // Dispose while the loader is still pending, then complete it.
      final completer = Completer<ui.Image?>();
      await tester.pumpWidget(
        NpBackdrop(coverId: 'pending', loader: (_) => completer.future),
      );
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      completer.complete(imageA.clone());
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });
}
