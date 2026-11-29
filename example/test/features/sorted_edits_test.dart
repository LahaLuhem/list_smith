import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/support.dart';

void main() {
  feature('Sorted edits demo', () {
    scenarioWidgets('the sorted edits demo moves a renamed row to where its server sorts it', (
      tester,
    ) async {
      double rowTopOf(String text) => tester.getTopLeft(find.text(text)).dy;

      await openDemo(tester, 'Sorted edits', surfaceSize: tallSurfaceSize);
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

      await tester.tap(find.text('Item 2'));
      await drain(tester, frames: 3, step: const Duration(milliseconds: 200));
      await tester.enterText(find.byType(EditableText), 'Item 5a');
      await tester.tap(find.text('Save'));
      await drain(tester, frames: 3, step: const Duration(milliseconds: 200));

      check(rowTopOf('Item 5a'))
        ..isGreaterThan(rowTopOf('Item 5'))
        ..isLessThan(rowTopOf('Item 6'));

      await tester.pump(const Duration(seconds: 1)); // the save answering
      await tester.fling(find.text('Item 1'), const Offset(0, 300), 1000);
      await drain(tester, frames: 10, step: const Duration(milliseconds: 300));

      // Read again, so now it's the server's copy.
      check(rowTopOf('Item 5a'))
        ..isGreaterThan(rowTopOf('Item 5'))
        ..isLessThan(rowTopOf('Item 6'));
    });

    scenarioWidgets('the sorted edits demo adds an item where its server sorts it, not on top', (
      tester,
    ) async {
      double rowTopOf(String text) => tester.getTopLeft(find.text(text)).dy;

      await openDemo(tester, 'Sorted edits', surfaceSize: tallSurfaceSize);
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

      await tester.tap(find.text('Add an item'));
      await drain(tester, frames: 3, step: const Duration(milliseconds: 200));
      await tester.enterText(find.byType(EditableText), 'Item 3a');
      await tester.tap(find.text('Save'));
      // The new row grows in.
      await drain(tester, frames: 3, step: const Duration(milliseconds: 200));

      check(rowTopOf('Item 3a'))
        ..isGreaterThan(rowTopOf('Item 3'))
        ..isLessThan(rowTopOf('Item 4'));

      await tester.pump(const Duration(seconds: 1)); // the save answering
      await tester.fling(find.text('Item 1'), const Offset(0, 300), 1000);
      await drain(tester, frames: 10, step: const Duration(milliseconds: 300));

      check(rowTopOf('Item 3a'))
        ..isGreaterThan(rowTopOf('Item 3'))
        ..isLessThan(rowTopOf('Item 4'));
    });
  });
}
