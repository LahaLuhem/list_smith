import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith_example/features/core/widgets/event_log_panel.dart';

import '../support/support.dart';

void main() {
  feature('Async search demo', () {
    scenarioWidgets('async search switches to paginated search results', (tester) async {
      await openDemo(tester, 'Async search');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      check(find.text('Item 1').evaluate()).length.equals(1);

      await tester.enterText(find.byType(EditableText), '42');
      await tester.pump(); // rebuild with the new query, scheduling the debounce timer
      await tester.pump(
        const Duration(milliseconds: 400),
      ); // fire the 300ms debounce → search page 0
      await tester.pump(
        const Duration(seconds: 1),
      ); // page 0 (one match) arrives, pulling a partial page 1
      await tester.pump(const Duration(seconds: 1)); // page 1 (empty) arrives → end of results
      await tester.pump();

      check(find.text('Item 42').evaluate()).length.equals(1);
      check(find.text('Item 1').evaluate()).length.equals(0);
    });

    scenarioWidgets('async search logs a page-loaded event as the feed loads', (tester) async {
      await openDemo(tester, 'Async search');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      check(find.text('Item 1').evaluate()).length.equals(1);
      check(find.textContaining('onPageLoaded').evaluate().length).isGreaterThan(0);
    });

    scenarioWidgets('async search logs a failed fetch with its error', (tester) async {
      await openDemo(tester, 'Async search', surfaceSize: tallSurfaceSize);
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

      await tester.tap(knobSwitchFinder('Inject failures'));
      await tester.pump();
      await tester.fling(find.text('Item 1'), const Offset(0, 300), 1000);
      await drain(tester, frames: 10, step: const Duration(milliseconds: 300));

      final loggedErrorFinder = find.descendant(
        of: find.byType(EventLogPanel),
        matching: find.textContaining('Simulated network failure'),
      );
      check(loggedErrorFinder.evaluate()).length.equals(1);
    });

    scenarioWidgets('async search looks a code up from code, and End search brings the feed back', (
      tester,
    ) async {
      await openDemo(tester, 'Async search', surfaceSize: tallSurfaceSize);
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));
      check(find.text('Item 1').evaluate()).length.equals(1);

      await tester.tap(find.text('Look up 13 from code'));
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

      // Typed, 13 also finds 113, so its absence shows the lookup's own endpoint answered.
      check(find.text('Item 13').evaluate()).length.equals(1);
      check(find.text('Item 113').evaluate()).length.equals(0);
      check(find.text('Item 1').evaluate()).length.equals(0);

      await tester.tap(find.text('End search'));
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

      check(find.text('Item 1').evaluate()).length.equals(1);
    });

    scenarioWidgets('async search filtering what is loaded looks a code up among the loaded rows', (
      tester,
    ) async {
      await openDemo(tester, 'Async search', surfaceSize: tallSurfaceSize);
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

      await tester.tap(knobSwitchFinder("Filter what's loaded"));
      await tester.pump();
      await tester.tap(find.text('Look up 13 from code'));
      // Zero steps fire the lookup's zero-delay commit, which a bare pump never does.
      await drain(tester, step: Duration.zero);

      check(find.text('Item 13').evaluate()).length.equals(1);
      check(find.text('Item 1').evaluate()).isEmpty;
      // A filter never enters search mode, which anything fetching would.
      check(find.textContaining('entered search').evaluate()).isEmpty;
    });
  });
}
