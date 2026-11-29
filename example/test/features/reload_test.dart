import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show SnackBar;

import '../support/support.dart';

void main() {
  feature('Reload demo', () {
    scenarioWidgets('the reload demo refreshes from code, with no pull', (tester) async {
      await openDemo(tester, 'Reload', surfaceSize: tallSurfaceSize);
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));
      check(find.textContaining('load #1').evaluate().length).isGreaterThan(0);

      await tester.tap(find.text('Refresh from code'));
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

      // The button ran the pull's own reload (depth kept by default), so every page is re-stamped.
      check(find.textContaining('load #2').evaluate().length).isGreaterThan(0);
      check(find.textContaining('load #1').evaluate()).length.equals(0);
    });

    scenarioWidgets('the reload demo shows an injected failure after a pull', (tester) async {
      // Phone-sized, so only the 1st page loads before the pull.
      await openDemo(tester, 'Reload', surfaceSize: const Size(390, 844));
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

      await tester.tap(knobSwitchFinder('Inject a failure on reload'));
      await tester.pump();
      await tester.fling(find.text('Item 1'), const Offset(0, 300), 1000);
      await drain(tester, frames: 10, step: const Duration(milliseconds: 300));

      check(find.textContaining('Simulated reload failure').evaluate()).isNotEmpty;
    });

    scenarioOutlineWidgets<bool>(
      "the reload demo's code refresh says so only when it fails",
      examples: const {'failing': true, 'landing': false},
      outline: (tester, isFailing) async {
        // The cell above the rows has the same heading.
        final toastFinder = find.descendant(
          of: find.byType(SnackBar),
          matching: find.text("Couldn't refresh"),
        );
        await openDemo(tester, 'Reload', surfaceSize: tallSurfaceSize);
        await drain(tester, frames: 8, step: const Duration(milliseconds: 300));
        if (isFailing) await tester.tap(knobSwitchFinder('Inject a failure on reload'));
        await tester.pump();

        await tester.tap(find.text('Refresh from code'));
        await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

        check(toastFinder.evaluate()).length.equals(isFailing ? 1 : 0);
      },
    );
  });
}
