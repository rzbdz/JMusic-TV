import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/tv.dart';
import 'package:yesplaymusic/ui/tap.dart';

Widget _app(Widget home) => WidgetsApp(
  color: const Color(0xFF000000),
  builder: (_, _) =>
      Directionality(textDirection: TextDirection.ltr, child: home),
);

void main() {
  tearDown(() => tvLayout = false);

  testWidgets('D-pad arrows move focus between Taps, select activates', (
    tester,
  ) async {
    tvLayout = true;
    var a = 0, b = 0;
    await tester.pumpWidget(
      _app(
        Center(
          child: Column(
            children: [
              Tap(
                autofocus: true,
                onTap: () => a++,
                builder: (_, h, p) => SizedBox(
                  width: 120,
                  height: 40,
                  child: Text(h ? 'A focused' : 'A'),
                ),
              ),
              Tap(
                onTap: () => b++,
                builder: (_, h, p) => SizedBox(
                  width: 120,
                  height: 40,
                  child: Text(h ? 'B focused' : 'B'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('A focused'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.text('B focused'), findsOneWidget);
    expect(find.text('A'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(b, 1);
    expect(a, 0);
  });

  testWidgets('menu key opens the context menu of the focused Tap', (
    tester,
  ) async {
    tvLayout = true;
    Offset? opened;
    await tester.pumpWidget(
      _app(
        Center(
          child: Tap(
            autofocus: true,
            onTap: () {},
            onMenu: (p) => opened = p,
            builder: (_, h, p) => const SizedBox(width: 120, height: 40),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pump();
    expect(opened, isNotNull);
  });

  testWidgets('focus counts as hover only in the TV layout', (tester) async {
    Widget build() => _app(
      Center(
        child: Tap(
          key: const ValueKey('t'),
          autofocus: true,
          onTap: () {},
          builder: (_, h, p) =>
              SizedBox(width: 120, height: 40, child: Text(h ? 'on' : 'off')),
        ),
      ),
    );
    tvLayout = false;
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();
    expect(find.text('off'), findsOneWidget);

    tvLayout = true;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();
    expect(find.text('on'), findsOneWidget);
  });

  test('detectTelevision answers false off Android', () async {
    expect(await detectTelevision(), isFalse);
    expect(await initTvLayout('on'), isTrue);
    expect(tvLayout, isTrue);
    expect(await initTvLayout('off'), isFalse);
    expect(await initTvLayout('auto'), isFalse);
  });
}
