import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/support.dart';

void main() {
  feature('Cache routing demo', () {
    scenarioWidgets(
      'cache routing serves the cold load from the network, then bypasses on a pull',
      (tester) async {
        await openDemo(tester, 'Cache routing', surfaceSize: tallSurfaceSize);
        await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

        // The cold load reported initialLoad and went to the network, stamping its rows.
        check(find.textContaining('initialLoad · network').evaluate().length).isGreaterThan(0);
        check(find.textContaining('from fetch #1').evaluate().length).isGreaterThan(0);

        await tester.fling(find.text('Item 1'), const Offset(0, 300), 1000);
        await drain(tester, frames: 10, step: const Duration(milliseconds: 300));

        // The pull reported refresh, so the fetch skipped the cache and re-stamped the 1st page.
        check(find.textContaining('refresh · network (bypassed)').evaluate().length)
            .isGreaterThan(0);
        check(find.textContaining('from fetch #1').evaluate()).length.equals(0);
        // The pages it then paged on to reported nextPage, so those came back from the cache: both halves
        // of the routing, not just the bypass.
        check(find.textContaining('· cache').evaluate().length).isGreaterThan(0);
      },
    );

    scenarioWidgets('with Route on trigger off, a pull hands back the cached rows', (tester) async {
      await openDemo(tester, 'Cache routing', surfaceSize: tallSurfaceSize);
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

      await tester.tap(knobSwitchFinder('Route on trigger'));
      await tester.pump();
      await tester.fling(find.text('Item 1'), const Offset(0, 300), 1000);
      await drain(tester, frames: 10, step: const Duration(milliseconds: 300));

      // The pull did run, and read the cache.
      check(find.textContaining('refresh · cache').evaluate()).length.equals(1);
      check(find.text('from fetch #1').evaluate().length).isGreaterThan(0);
    });

    scenarioWidgets('after Clear cache, a pull fetches every page from the network', (
      tester,
    ) async {
      Set<String?> shownStamps() => tester
          .widgetList<Text>(find.textContaining('from fetch #', skipOffstage: false))
          .map((text) => text.data)
          .toSet();

      await openDemo(tester, 'Cache routing', surfaceSize: tallSurfaceSize);
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));
      final coldStamps = shownStamps();

      await tester.tap(find.text('Clear cache'));
      await tester.pump();
      await tester.fling(find.text('Item 1'), const Offset(0, 300), 1000);
      await drain(tester, frames: 10, step: const Duration(milliseconds: 300));
      final pulledStamps = shownStamps();

      check(pulledStamps).isNotEmpty;
      check(pulledStamps.intersection(coldStamps)).isEmpty;
    });
  });
}
