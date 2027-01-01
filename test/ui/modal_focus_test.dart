import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/l10n/l10n.dart';
import 'package:yesplaymusic/tv.dart';
import 'package:yesplaymusic/ui.dart';

Widget _app(
  void Function(BuildContext) onCtx, {
  required List<Widget> children,
}) {
  return WidgetsApp(
    color: const Color(0xFF0B0B0D),
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
    ],
    builder: (context, _) {
      syncGlobalL10n(context);
      return Overlay(
        initialEntries: [
          OverlayEntry(
            builder: (ctx) {
              onCtx(ctx);
              return Align(
                alignment: Alignment.topLeft,
                child: Column(children: children),
              );
            },
          ),
        ],
      );
    },
  );
}

Widget _item(String label, FocusNode node, VoidCallback onTap) => Tap(
  focusNode: node,
  onTap: onTap,
  builder: (_, h, _) => SizedBox(
    width: 160,
    height: 40,
    child: Text(label, textDirection: TextDirection.ltr),
  ),
);

Rect? _focusRect() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  final box = ctx?.findRenderObject();
  if (ctx == null || box is! RenderBox || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

void main() {
  setUp(() => tvLayout = true);
  tearDown(() {
    tvLayout = false;
    closeDialogCard();
    closeMenu();
  });

  testWidgets('dialog: body takes the initial focus, keeps it, Esc closes', (
    tester,
  ) async {
    final opener = FocusNode(debugLabel: 'opener');
    final behind = FocusNode(debugLabel: 'behind');
    final a = FocusNode(debugLabel: 'a');
    final b = FocusNode(debugLabel: 'b');
    late BuildContext ctx;
    await tester.pumpWidget(
      _app(
        (c) => ctx = c,
        children: [
          _item('open', opener, () {}),
          _item('behind', behind, () {}),
        ],
      ),
    );
    opener.requestFocus();
    await tester.pump();
    expect(opener.hasFocus, isTrue);

    showDialogCard(
      ctx,
      title: 'Title',
      body: (close) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [_item('A', a, () {}), _item('B', b, () {})],
      ),
    );
    await tester.pumpAndSettle();
    // The close button in the header comes first in the tree; the body wins.
    expect(a.hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(b.hasFocus, isTrue);

    // Directional moves never reach the page behind the dialog.
    for (var i = 0; i < 8; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
    }
    expect(opener.hasFocus, isFalse);
    expect(behind.hasFocus, isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('A'), findsNothing);
    expect(opener.hasFocus, isTrue);
  });

  testWidgets('menu: first row focused, D-pad moves, select activates', (
    tester,
  ) async {
    final opener = FocusNode(debugLabel: 'opener');
    final behind = FocusNode(debugLabel: 'behind');
    var tapped = '';
    late BuildContext ctx;
    await tester.pumpWidget(
      _app(
        (c) => ctx = c,
        children: [
          _item('open', opener, () {}),
          _item('behind', behind, () {}),
        ],
      ),
    );
    opener.requestFocus();
    await tester.pump();

    showMenu(
      ctx,
      const Offset(40, 120),
      MenuSpec(
        groups: [
          [
            MenuItem('play', 'One', onTap: () => tapped = 'one'),
            MenuItem('pause', 'Two', onTap: () => tapped = 'two'),
          ],
        ],
      ),
    );
    await tester.pumpAndSettle();

    var rect = _focusRect();
    expect(rect, isNotNull);
    expect(
      rect!.contains(tester.getCenter(find.text('One'))),
      isTrue,
      reason: 'first menu row takes the initial focus, got $rect',
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    rect = _focusRect();
    expect(rect!.contains(tester.getCenter(find.text('Two'))), isTrue);
    expect(behind.hasFocus, isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(tapped, 'two');
    expect(find.text('Two'), findsNothing);
    expect(opener.hasFocus, isTrue);
  });
}
