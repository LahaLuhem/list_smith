import 'package:checks/checks.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart' show ListSmith;
import 'package:list_smith_example/features/core/data/models/demo_item.dart';

import '../support/support.dart';

void main() {
  feature('Custom surfaces demo', () {
    scenarioOutlineWidgets<({AsyncValueSetter<WidgetTester> failPage, String loadedTitle})>(
      "the custom error's Retry loads the page once failures are off",
      examples: {
        'the 1st page': (
          failPage: (tester) async {
            // Past the route's entrance, before the page lands.
            await tester.pump(const Duration(milliseconds: 400));
            await tester.tap(knobSwitchFinder('Inject fetch failures'));
            await drain(tester, frames: 8, step: const Duration(milliseconds: 300));
          },
          loadedTitle: 'Item 1',
        ),
        // Page 1 lands with page 0, so page 2 is the 1st to fail.
        'a next page': (
          failPage: (tester) async {
            await drain(tester, frames: 8, step: const Duration(milliseconds: 300));
            await tester.tap(knobSwitchFinder('Inject fetch failures'));
            await tester.pump();
            await tester.scrollUntilVisible(
              find.text('Could not load more.'),
              300,
              // The list's, not the controls' above it.
              scrollable: find
                  .descendant(
                    of: find.byType(ListSmith<DemoItem>),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            );
          },
          loadedTitle: 'Item 41',
        ),
      },
      outline: (tester, example) async {
        await openDemo(tester, 'Custom surfaces', surfaceSize: tallSurfaceSize);
        await example.failPage(tester);
        check(find.text(example.loadedTitle, skipOffstage: false).evaluate()).isEmpty;

        await tester.tap(knobSwitchFinder('Inject fetch failures'));
        await tester.pump();
        await tester.tap(find.text('Retry'));
        await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

        check(find.text(example.loadedTitle, skipOffstage: false).evaluate()).length.equals(1);
      },
    );

    scenarioWidgets('the custom arrow turns over once the pull is armed', (tester) async {
      int arrowQuarterTurns() => tester.widget<RotatedBox>(find.byType(RotatedBox)).quarterTurns;

      await openDemo(tester, 'Custom surfaces', surfaceSize: tallSurfaceSize);
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

      final gesture = await tester.startGesture(tester.getCenter(find.text('Item 1')));
      await gesture.moveBy(const Offset(0, 50));
      await tester.pump();
      final draggingQuarterTurns = arrowQuarterTurns();
      await gesture.moveBy(const Offset(0, 250));
      await tester.pump();
      final armedQuarterTurns = arrowQuarterTurns();
      await gesture.up();
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300)); // the refresh

      check(armedQuarterTurns).equals((draggingQuarterTurns + 2) % 4);
    });
  });
}
