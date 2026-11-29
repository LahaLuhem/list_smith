import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:platform_adaptive_widgets/platform_adaptive_widgets.dart' show PlatformSwitch;

import '../support/support.dart';

void main() {
  feature('Sync search demo', () {
    scenarioWidgets('sync search filters the in-memory list as you type', (tester) async {
      await openDemo(tester, 'Sync search');
      await tester.pump(const Duration(milliseconds: 400));

      check(find.text('Item 1').evaluate()).length.equals(1);

      await tester.enterText(find.byType(EditableText), '42');
      await tester.pump(); // rebuild with the new query, scheduling the debounce timer
      await tester.pump(const Duration(milliseconds: 50)); // fire the (zero) debounce, then filter

      check(find.text('Item 42').evaluate()).length.equals(1);
      check(find.text('Item 1').evaluate()).length.equals(0);
    });

    scenarioWidgets('sync search groups its list into labelled sections on a switch', (
      tester,
    ) async {
      await openDemo(tester, 'Sync search');
      await tester.pump(const Duration(milliseconds: 400));

      check(find.text('Alpha').evaluate()).isEmpty;

      await tester.tap(find.byType(PlatformSwitch));
      await tester.pump();

      check(find.text('Item 1').evaluate()).length.equals(1);
      // The 1st item (id 0) sits in the 'Alpha' section, whose header renders above it.
      check(find.text('Alpha').evaluate()).length.equals(1);
    });
  });
}
