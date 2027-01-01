// TV browse pages: focus lands on a real control (not a text field), and the
// playlist filter only opens its keyboard after the user presses OK on it.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/pages/common.dart' show TvFilterButton;
import 'package:yesplaymusic/pages/playlist.dart';
import 'package:yesplaymusic/state.dart';
import 'package:yesplaymusic/tv.dart';
import 'package:yesplaymusic/ui.dart' show PlayPill, closeDialogCard;

import '../pages/pages_smoke_test.dart' show appFor, prepareEnv;

Track _track(String id) => Track(
  title: 'Song $id',
  artist: 'Artist',
  album: 'Album',
  cover: '',
  seconds: 180,
);

bool _focusIn<T extends Widget>() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null) return false;
  return ctx.findAncestorWidgetOfExactType<T>() != null || ctx.widget is T;
}

Future<void> _frames(WidgetTester t, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUpAll(prepareEnv);
  tearDown(() => tvLayout = false);

  testWidgets('TV playlist opens focused on Play, without a keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final app = AppState();
    addTearDown(app.dispose);
    // Let AppState's async TV-mode detection settle before forcing the flag.
    await tester.pumpWidget(const SizedBox());
    tvLayout = true;
    final data = PlaylistData(
      name: 'Long',
      owner: 'Tester',
      description: '',
      cover: '',
      rows: [for (var i = 0; i < 40; i++) (track: _track('$i'), added: '')],
    );
    await tester.pumpWidget(
      appFor(app, child: PlaylistPage(data: data)),
    );
    await _frames(tester);

    // The search field is not in the traversal, so no editable gets focus.
    expect(find.byType(EditableText), findsNothing);
    expect(_focusIn<PlayPill>(), isTrue);

    // Pressing OK on the filter button opens the dialog (and only then an input).
    await tester.tap(find.byType(TvFilterButton));
    await tester.pumpAndSettle();
    expect(find.byType(EditableText), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(EditableText), findsNothing);
  });

  testWidgets('TV filter dialog: only Confirm applies; Cancel, Esc and Back revert', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final app = AppState();
    addTearDown(app.dispose);
    await tester.pumpWidget(const SizedBox());
    tvLayout = true;
    final ctl = TextEditingController(text: 'orig');
    addTearDown(ctl.dispose);
    var changes = 0;
    await tester.pumpWidget(
      appFor(
        app,
        child: Center(
          child: TvFilterButton(
            controller: ctl,
            placeholder: 'Filter',
            width: 300,
            onChanged: () => changes++,
          ),
        ),
      ),
    );
    await _frames(tester);

    Future<void> open() async {
      await tester.tap(find.byType(TvFilterButton));
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsOneWidget);
    }

    Future<void> type(String text) async {
      await tester.enterText(find.byType(EditableText), text);
      await tester.pump();
      // Typing alone never touches the page behind the dialog.
      expect(ctl.text, isNot(text));
    }

    // Confirm (button) applies the typed text once.
    await open();
    await type('alpha');
    expect(changes, 0);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.byType(EditableText), findsNothing);
    expect(ctl.text, 'alpha');
    expect(changes, 1);

    // Cancel discards.
    await open();
    await type('beta');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(EditableText), findsNothing);
    expect(ctl.text, 'alpha');
    expect(changes, 1);

    // Esc (DismissIntent) discards like Cancel.
    await open();
    await type('gamma');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(EditableText), findsNothing);
    expect(ctl.text, 'alpha');
    expect(changes, 1);

    // Remote Back closes the dialog card: also discards like Cancel.
    await open();
    await type('delta');
    expect(closeDialogCard(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(EditableText), findsNothing);
    expect(ctl.text, 'alpha');
    expect(changes, 1);

    // Submitting from the keyboard (Enter / remote OK) confirms.
    await open();
    await tester.enterText(find.byType(EditableText), 'omega');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byType(EditableText), findsNothing);
    expect(ctl.text, 'omega');
    expect(changes, 2);

    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });
}
