// TV gamepad-style Navigation bars (focus = select): Segmented, TextTabs and
// LineTabs become ONE focus stop in the TV layout; LEFT / RIGHT change the
// selection immediately without OK, OK is a no-op, UP / DOWN pass through to
// the normal row traversal, and the whole bar shows the focus. At the ends of
// a bar the key falls through to the TV shell's row routing (LEFT -> rail,
// RIGHT -> next control of the row, row end -> stays).
//
// Desktop / phone layouts keep the per-item Taps (focus ring + OK to select).
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/pages/common.dart' show LineTabs;
import 'package:yesplaymusic/theme.dart';
import 'package:yesplaymusic/tv.dart';
import 'package:yesplaymusic/tv/tv_shell_focus.dart';
import 'package:yesplaymusic/ui/focus_select.dart';
import 'package:yesplaymusic/ui/tags.dart';
import 'package:yesplaymusic/ui/tap.dart';
import 'package:yesplaymusic/ui/toggle.dart';

Widget _app(Widget home) => WidgetsApp(
  color: const Color(0xFF0B0B0D),
  builder: (_, _) =>
      Directionality(textDirection: TextDirection.ltr, child: home),
);

FocusNode? get _focused => FocusManager.instance.primaryFocus;

bool _focusIn<T extends Widget>() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null) return false;
  return ctx.widget is T || ctx.findAncestorWidgetOfExactType<T>() != null;
}

/// The [TextTabs] that currently holds the focus (if any).
TextTabs? _focusedTextTabs() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null) return null;
  return ctx.findAncestorWidgetOfExactType<TextTabs>();
}

Future<void> _frames(WidgetTester t, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _press(WidgetTester t, LogicalKeyboardKey key) async {
  await t.sendKeyEvent(key);
  await _frames(t);
}

/// A small focusable action above/below the bars under test (row neighbours).
Widget _neighbour(String label, {bool autofocus = false}) => Tap(
  autofocus: autofocus,
  onTap: () {},
  builder: (_, _, _) => SizedBox(
    width: 100,
    height: 32,
    child: Text(label),
  ),
);

void main() {
  tearDown(() => tvLayout = false);

  testWidgets('TV LineTabs: one focus stop, LEFT/RIGHT switch tabs without OK', (
    tester,
  ) async {
    tvLayout = true;
    var selected = 0;
    final changes = <int>[];
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _neighbour('above', autofocus: true),
              LineTabs(
                items: const [('歌曲', '10'), ('专辑', '20'), ('歌单', '30')],
                selected: selected,
                onChanged: (i) {
                  changes.add(i);
                  setState(() => selected = i);
                },
              ),
              _neighbour('below'),
            ],
          ),
        ),
      ),
    );
    await _frames(tester);

    // The bar has no per-tab Taps in TV mode: no per-tab focus ring.
    final bar = find.descendant(
      of: find.byType(LineTabs),
      matching: find.byType(Tap),
    );
    expect(bar, findsNothing);
    expect(
      tester.widget<TvFocusSelectHighlight>(find.byType(TvFocusSelectHighlight)).focused,
      isFalse,
    );

    // Traversal finds the bar as one stop.
    expect(_focusIn<Tap>(), isTrue);
    expect(_focusIn<LineTabs>(), isFalse);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focusIn<LineTabs>(), isTrue, reason: 'DOWN lands on the bar');
    expect(_focusIn<Tap>(), isFalse, reason: 'the bar is its own stop');
    expect(
      tester.widget<TvFocusSelectHighlight>(find.byType(TvFocusSelectHighlight)).focused,
      isTrue,
      reason: 'whole bar highlighted while focused',
    );

    // LEFT / RIGHT switch the tab immediately; focus stays on the bar while
    // the page rebuilds with the new selection.
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(selected, 1);
    expect(changes, [1]);
    expect(_focusIn<LineTabs>(), isTrue, reason: 'rebuild keeps focus');
    expect(
      tester.widget<TvFocusSelectHighlight>(find.byType(TvFocusSelectHighlight)).focused,
      isTrue,
    );

    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(selected, 2);

    // Clamped at the last tab: no change, no onChanged, focus stays, and the
    // highlighted state is kept.
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(selected, 2);
    expect(changes, [1, 2]);
    expect(_focusIn<LineTabs>(), isTrue);
    expect(
      tester.widget<TvFocusSelectHighlight>(find.byType(TvFocusSelectHighlight)).focused,
      isTrue,
    );

    // OK (remote select & keyboard enter) is a no-op on a Navigation bar.
    await _press(tester, LogicalKeyboardKey.select);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(selected, 2);
    expect(changes, [1, 2]);
    expect(_focusIn<LineTabs>(), isTrue);

    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(selected, 1);

    // DOWN passes through, leaving the bar for the row below.
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focusIn<LineTabs>(), isFalse);
    expect(_focusIn<Tap>(), isTrue);
  });

  testWidgets('TV LineTabs: pointer taps still pick a tab directly', (
    tester,
  ) async {
    tvLayout = true;
    var selected = 0;
    final changes = <int>[];
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) => Center(
            child: LineTabs(
              items: const [('歌曲', '10'), ('专辑', '20'), ('歌单', '30')],
              selected: selected,
              onChanged: (i) {
                changes.add(i);
                setState(() => selected = i);
              },
            ),
          ),
        ),
      ),
    );
    await _frames(tester);
    await tester.tap(find.text('专辑'));
    await _frames(tester);
    expect(selected, 1);
    expect(changes, [1]);
    await tester.tap(find.text('歌单'));
    await _frames(tester);
    expect(selected, 2);
    expect(changes, [1, 2]);
  });

  testWidgets('TV TextTabs: whole-bar focus, LEFT/RIGHT step, OK no-op', (
    tester,
  ) async {
    tvLayout = true;
    var selected = 0;
    final changes = <int>[];
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _neighbour('above', autofocus: true),
              TextTabs(
                labels: const ['标题 A-Z', '发行时间', '加入时间'],
                selected: selected,
                onChanged: (i) {
                  changes.add(i);
                  setState(() => selected = i);
                },
              ),
              _neighbour('below'),
            ],
          ),
        ),
      ),
    );
    await _frames(tester);

    expect(
      find.descendant(
        of: find.byType(TextTabs),
        matching: find.byType(Tap),
      ),
      findsNothing,
    );
    // Selected label: P.ink unfocused, accent when the bar has focus.
    Color? selectedColor() => tester
        .widget<AnimatedDefaultTextStyle>(
          find.ancestor(
            of: find.text('标题 A-Z'),
            matching: find.byType(AnimatedDefaultTextStyle),
          ),
        )
        .style
        .color;
    expect(selectedColor(), P.ink);
    expect(
      tester.widget<TvFocusSelectHighlight>(find.byType(TvFocusSelectHighlight)).focused,
      isFalse,
    );

    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focusIn<TextTabs>(), isTrue);
    expect(_focusIn<Tap>(), isFalse);
    expect(
      tester.widget<TvFocusSelectHighlight>(find.byType(TvFocusSelectHighlight)).focused,
      isTrue,
    );
    expect(selectedColor(), accent, reason: 'accent-tinted selected label');

    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(selected, 1);
    expect(changes, [1]);
    expect(_focusIn<TextTabs>(), isTrue);
    expect(
      tester
          .widget<AnimatedDefaultTextStyle>(
            find.ancestor(
              of: find.text('发行时间'),
              matching: find.byType(AnimatedDefaultTextStyle),
            ),
          )
          .style
          .color,
      accent,
    );

    // Clamped at the end.
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(selected, 2);
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(selected, 2);
    expect(changes, [1, 2]);
    expect(_focusIn<TextTabs>(), isTrue);

    // Clamped at the start.
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(selected, 0);
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(selected, 0);
    expect(changes, [1, 2, 1, 0]);
    expect(_focusIn<TextTabs>(), isTrue);

    // OK does nothing.
    await _press(tester, LogicalKeyboardKey.select);
    expect(selected, 0);
    expect(changes, [1, 2, 1, 0]);

    // Pointer tap still works in TV mode.
    await tester.tap(find.text('加入时间'));
    await _frames(tester);
    expect(selected, 2);
    expect(_focusIn<TextTabs>(), isTrue, reason: 'pointer tap keeps bar focus');
  });

  testWidgets('TV TextTabs: OK runs onActivate for a sort bar, stays a no-op without it', (
    tester,
  ) async {
    tvLayout = true;
    var selected = 0;
    var flips = 0;
    final changes = <int>[];
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _neighbour('above', autofocus: true),
              // A sort bar: LEFT/RIGHT pick the key, OK flips its direction.
              TextTabs(
                key: const Key('sort'),
                labels: ['标题 ${flips.isEven ? 'A-Z' : 'Z-A'}', '发行时间'],
                selected: selected,
                onChanged: (i) {
                  changes.add(i);
                  setState(() => selected = i);
                },
                onActivate: () => setState(() => flips++),
              ),
              // A plain tab bar: no onActivate, OK does nothing.
              TextTabs(
                key: const Key('tabs'),
                labels: const ['单曲', '歌单', '专辑'],
                selected: 0,
                onChanged: (_) {},
              ),
              _neighbour('below'),
            ],
          ),
        ),
      ),
    );
    await _frames(tester);

    await _press(tester, LogicalKeyboardKey.arrowDown);
    TextTabs? focused() {
      final ctx = _focused?.context;
      return ctx?.findAncestorWidgetOfExactType<TextTabs>();
    }
    expect(focused()?.key, const Key('sort'));
    expect(flips, 0);

    // OK on the sort bar flips the direction (A-Z -> Z-A) and keeps focus.
    await _press(tester, LogicalKeyboardKey.select);
    expect(flips, 1);
    expect(find.text('标题 Z-A'), findsOneWidget);
    expect(focused()?.key, const Key('sort'));
    await _press(tester, LogicalKeyboardKey.select);
    expect(flips, 2);
    expect(find.text('标题 A-Z'), findsOneWidget);

    // LEFT/RIGHT still just pick the key (no flip), even at the ends.
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(selected, 1);
    expect(flips, 2);
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(selected, 0);
    expect(flips, 2);

    // DOWN moves to the plain tab bar, where OK is still a no-op.
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(focused()?.key, const Key('tabs'));
    await _press(tester, LogicalKeyboardKey.select);
    expect(flips, 2);
    expect(selected, 0);
    expect(focused()?.key, const Key('tabs'));
  });

  testWidgets('TV Segmented: one focus stop, knob follows LEFT/RIGHT, OK no-op', (
    tester,
  ) async {
    tvLayout = true;
    var selected = 0;
    final changes = <int>[];
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _neighbour('above', autofocus: true),
              Segmented(
                labels: const ['自动', '开启', '关闭'],
                selected: selected,
                width: 216,
                onChanged: (i) {
                  changes.add(i);
                  setState(() => selected = i);
                },
              ),
              _neighbour('below'),
            ],
          ),
        ),
      ),
    );
    await _frames(tester);

    expect(
      find.descendant(
        of: find.byType(Segmented),
        matching: find.byType(Tap),
      ),
      findsNothing,
      reason: 'no per-segment focus rings on TV',
    );
    Color? ringColor() {
      final box = tester.widget<AnimatedContainer>(
        find
            .descendant(
              of: find.byType(Segmented),
              matching: find.byType(AnimatedContainer),
            )
            .first,
      );
      final shape = (box.foregroundDecoration as ShapeDecoration?)?.shape;
      return shape is OutlinedBorder ? shape.side.color : null;
    }

    expect(ringColor(), isNot(accent));

    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focusIn<Segmented>(), isTrue);
    expect(_focusIn<Tap>(), isFalse);
    expect(ringColor(), accent, reason: 'whole pill outlined in accent');

    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(selected, 1);
    expect(changes, [1]);
    expect(_focusIn<Segmented>(), isTrue);
    expect(ringColor(), accent);

    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(selected, 2);
    // Clamped at the end.
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(selected, 2);
    expect(changes, [1, 2]);
    expect(_focusIn<Segmented>(), isTrue);

    // OK is a no-op.
    await _press(tester, LogicalKeyboardKey.select);
    expect(selected, 2);
    expect(changes, [1, 2]);
    expect(_focusIn<Segmented>(), isTrue);

    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(selected, 1);

    // Pointer tap still picks a segment directly.
    await tester.tap(find.text('关闭'));
    await _frames(tester);
    expect(selected, 2);
    expect(changes, [1, 2, 1, 2]);

    // DOWN leaves the bar.
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focusIn<Segmented>(), isFalse);
    expect(_focusIn<Tap>(), isTrue);
  });

  testWidgets(
    'TV bar ends hand off to the shell: LEFT -> rail, RIGHT -> next bar, row end stays',
    (tester) async {
      tvLayout = true;
      final rail = FocusScopeNode(debugLabel: 'rail');
      final content = FocusScopeNode(debugLabel: 'content');
      final regions = TvShellRegions(rail: rail, content: content);
      addTearDown(() {
        rail.dispose();
        content.dispose();
      });

      var sort = 0;
      var filter = 0;
      await tester.pumpWidget(
        _app(
          Actions(
            actions: <Type, Action<Intent>>{
              DirectionalFocusIntent: TvShellFocusAction(regions),
            },
            child: StatefulBuilder(
              builder: (context, setState) => Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FocusScope(
                    node: rail,
                    child: Column(
                      children: [
                        _neighbour('rail home', autofocus: true),
                        _neighbour('rail settings'),
                      ],
                    ),
                  ),
                  Expanded(
                    child: FocusScope(
                      node: content,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Sort and filter bars share one row.
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextTabs(
                                key: const Key('sort'),
                                labels: const ['标题 A-Z', '发行时间'],
                                selected: sort,
                                onChanged: (i) => setState(() => sort = i),
                              ),
                              const SizedBox(width: 24),
                              TextTabs(
                                key: const Key('filter'),
                                labels: const ['全部', '我创建的', '收藏的'],
                                selected: filter,
                                onChanged: (i) => setState(() => filter = i),
                              ),
                            ],
                          ),
                          const SizedBox(height: 24),
                          _neighbour('song row'),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await _frames(tester);

      // RIGHT from the rail enters the content's first control: sort bar.
      expect(_focused!.ancestors.contains(rail), isTrue);
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(_focusedTextTabs()?.key, const Key('sort'));

      // Within the bar, RIGHT steps the selection.
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(sort, 1);
      expect(_focusedTextTabs()?.key, const Key('sort'));

      // At its last item, RIGHT moves on to the next control of the row.
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(sort, 1);
      expect(_focusedTextTabs()?.key, const Key('filter'));

      // At the first item of the filter bar, LEFT goes back to the sort bar.
      await _press(tester, LogicalKeyboardKey.arrowLeft);
      expect(filter, 0);
      expect(_focusedTextTabs()?.key, const Key('sort'));

      // LEFT inside the sort bar steps its selection back first...
      await _press(tester, LogicalKeyboardKey.arrowLeft);
      expect(sort, 0);
      expect(_focusedTextTabs()?.key, const Key('sort'));

      // ...and LEFT at its first item goes to the rail.
      await _press(tester, LogicalKeyboardKey.arrowLeft);
      expect(sort, 0);
      expect(_focused!.ancestors.contains(rail), isTrue);

      // RIGHT from the rail returns to the remembered control (the sort bar).
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(_focusedTextTabs()?.key, const Key('sort'));

      // Move on to the filter bar: its last item is the end of the row.
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(sort, 1);
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(_focusedTextTabs()?.key, const Key('filter'));
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(filter, 1);
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(filter, 2);
      expect(_focusedTextTabs()?.key, const Key('filter'));
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(filter, 2, reason: 'RIGHT at the end of a row stays put');
      expect(_focusedTextTabs()?.key, const Key('filter'));

      // UP from the first row of the content stays in the content (nothing
      // above it in the page).
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(_focusedTextTabs()?.key, const Key('filter'));
    },
  );

  testWidgets(
    'desktop unchanged: per-item Taps, pointer taps and OK-to-select; no TV bar',
    (tester) async {
      tvLayout = false;
      var tab = 0;
      var sort = 0;
      var mode = 0;
      final tabChanges = <int>[];
      await tester.pumpWidget(
        _app(
          StatefulBuilder(
            builder: (context, setState) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _neighbour('above', autofocus: true),
                LineTabs(
                  items: const [('歌曲', '10'), ('专辑', '20'), ('歌单', '30')],
                  selected: tab,
                  onChanged: (i) {
                    tabChanges.add(i);
                    setState(() => tab = i);
                  },
                ),
                TextTabs(
                  labels: const ['标题 A-Z', '发行时间'],
                  selected: sort,
                  onChanged: (i) => setState(() => sort = i),
                ),
                Segmented(
                  labels: const ['自动', '开启', '关闭'],
                  selected: mode,
                  width: 216,
                  onChanged: (i) => setState(() => mode = i),
                ),
                _neighbour('below'),
              ],
            ),
          ),
        ),
      );
      await _frames(tester);

      expect(find.byType(TvFocusSelectBar), findsNothing);
      expect(find.byType(TvFocusSelectHighlight), findsNothing);
      expect(
        find.descendant(
          of: find.byType(LineTabs),
          matching: find.byType(Tap),
        ),
        findsNWidgets(3),
      );
      expect(
        find.descendant(
          of: find.byType(TextTabs),
          matching: find.byType(Tap),
        ),
        findsNWidgets(2),
      );
      expect(
        find.descendant(
          of: find.byType(Segmented),
          matching: find.byType(Tap),
        ),
        findsNWidgets(3),
      );

      // Pointer taps select directly.
      await tester.tap(find.text('专辑'));
      await _frames(tester);
      expect(tab, 1);
      await tester.tap(find.text('发行时间'));
      await _frames(tester);
      expect(sort, 1);
      await tester.tap(find.text('关闭'));
      await _frames(tester);
      expect(mode, 2);

      // D-pad / keyboard traversal lands on ONE tab item (a Tap), and the
      // arrow keys just move between items without changing the selection;
      // OK (select) activates the focused tab.
      await tester.tap(find.text('above')); // move focus away (pointer tap)
      await _frames(tester);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(_focusIn<LineTabs>(), isTrue);
      expect(_focusIn<Tap>(), isTrue, reason: 'desktop focuses one tab, not a bar');
      final before = tab;
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(tab, before, reason: 'desktop arrows only move focus');
      expect(_focusIn<LineTabs>(), isTrue);

      tabChanges.clear();
      await _press(tester, LogicalKeyboardKey.select);
      expect(tabChanges, isNotEmpty, reason: 'OK activates the focused tab');
      expect(tabChanges.last, tab);
    },
  );
}
