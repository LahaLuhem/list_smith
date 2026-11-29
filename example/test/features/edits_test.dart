import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_slidable/flutter_slidable.dart' show Slidable;
import 'package:flutter_test/flutter_test.dart';
import 'package:platform_adaptive_widgets/platform_adaptive_widgets.dart' show PlatformSwitch;

import '../support/support.dart';

void main() {
  feature('Edits demo', () {
    scenarioWidgets('the edits demo adds on top, renames in place and swipes a row away', (
      tester,
    ) async {
      await openDemo(tester, 'Edits', surfaceSize: tallSurfaceSize);
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

      await tester.tap(find.text('Add an item'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300)); // the new row grows in

      check(tester.getTopLeft(find.text('New item 1')).dy)
          .isLessThan(tester.getTopLeft(find.text('Item 1')).dy);

      final renamedRowTop = tester.getTopLeft(find.text('Item 2')).dy;
      // Short of a full swipe, so the row opens on its actions.
      await tester.timedDrag(
        find.text('Item 2'),
        const Offset(-300, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Rename'));
      await drain(tester, frames: 3, step: const Duration(milliseconds: 200));
      await tester.enterText(find.byType(EditableText), 'Renamed row');
      await tester.tap(find.text('Save'));
      await drain(tester, frames: 3, step: const Duration(milliseconds: 200));

      check(find.text('Item 2').evaluate()).isEmpty;
      check(tester.getTopLeft(find.text('Renamed row')).dy).equals(renamedRowTop);

      // Timed, since a plain drag ends before the full-swipe pane has built, so the row only opens.
      await tester.timedDrag(
        find.text('Item 1'),
        const Offset(-700, 0),
        const Duration(milliseconds: 300),
      );
      // The dismissal then the resize take 300ms each.
      await drain(tester, frames: 6, step: const Duration(milliseconds: 200));

      check(find.text('Item 1').evaluate()).isEmpty;
      check(find.text('New item 1').evaluate()).length.equals(1);

      await tester.pump(const Duration(seconds: 1)); // the delete answering
      await tester.fling(find.text('New item 1'), const Offset(0, 300), 1000);
      await drain(tester, frames: 10, step: const Duration(milliseconds: 300));

      // Read again, so these are the server's copies.
      check(find.text('Item 1').evaluate()).isEmpty;
      check(tester.getTopLeft(find.text('New item 1')).dy)
          .isLessThan(tester.getTopLeft(find.text('Renamed row')).dy);
    });

    scenarioWidgets("the edits demo's Delete shrinks the row away", (tester) async {
      await openDemo(tester, 'Edits', surfaceSize: tallSurfaceSize);
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

      final fullHeight = tester
          .getSize(find.ancestor(of: find.text('Item 3'), matching: find.byType(Slidable)))
          .height;
      // Short of a full swipe, so the row opens on its actions.
      await tester.timedDrag(
        find.text('Item 2'),
        const Offset(-300, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Delete'));
      // The frame that checks the row didn't shrink itself, then the exit's 1st frame.
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final leavingFinder = find.ancestor(
        of: find.text('Item 2', skipOffstage: false),
        matching: find.byType(SizeTransition, skipOffstage: false),
      );

      check(tester.getSize(leavingFinder.first).height)
        ..isGreaterThan(0)
        ..isLessThan(fullHeight);
      await drain(tester, frames: 4, step: const Duration(milliseconds: 100));
      check(tester.takeException()).isNull;
      check(find.text('Item 2', skipOffstage: false).evaluate()).isEmpty;
      await tester.pump(const Duration(seconds: 1)); // the page load the removal set off
    });

    scenarioWidgets("an edits row's menu renames that row", (tester) async {
      await openDemo(tester, 'Edits', surfaceSize: tallSurfaceSize);
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

      await tester.tap(_rowMenuFinder('Item 2'));
      await drain(tester, frames: 3, step: const Duration(milliseconds: 200));
      await tester.tap(find.text('Rename'));
      await drain(tester, frames: 3, step: const Duration(milliseconds: 200));
      await tester.enterText(find.byType(EditableText), 'Renamed row');
      await tester.tap(find.text('Save'));
      await drain(tester, frames: 3, step: const Duration(milliseconds: 200));

      check(find.text('Item 2').evaluate()).isEmpty;
      check(find.text('Renamed row').evaluate()).length.equals(1);
      await tester.pump(const Duration(seconds: 1)); // the save answering
    });

    scenarioWidgets("an edits row's menu deletes that row", (tester) async {
      await openDemo(tester, 'Edits', surfaceSize: tallSurfaceSize);
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

      await tester.tap(_rowMenuFinder('Item 2'));
      await drain(tester, frames: 3, step: const Duration(milliseconds: 200));
      await tester.tap(find.text('Delete'));
      await drain(tester, frames: 3, step: const Duration(milliseconds: 200));
      await tester.tap(find.text('Delete').last); // the confirm's
      await drain(tester, frames: 6, step: const Duration(milliseconds: 200));

      check(find.text('Item 2', skipOffstage: false).evaluate()).isEmpty;
      check(find.text('Item 3').evaluate()).length.equals(1);
      await tester.pump(const Duration(seconds: 1)); // the delete answering
    });

    scenarioWidgets('a save failing after the edits demo is gone changes nothing', (tester) async {
      await openDemo(tester, 'Edits', surfaceSize: tallSurfaceSize);
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

      await tester.tap(find.byType(PlatformSwitch));
      await tester.pump();
      await tester.tap(find.text('Add an item'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox()); // gone at once, before the save answers
      await drain(tester, frames: 10, step: const Duration(milliseconds: 100));

      check(tester.takeException()).isNull;
    });

    scenarioWidgets('with saves failing, each edit rolls back and says so', (tester) async {
      // In the list, not the rename dialog's field.
      Finder rowText(String text) =>
          find.descendant(of: find.byType(Slidable), matching: find.text(text));
      // A toast lasts 4s, and the next one waits for it.
      Future<void> waitOutTheToast() =>
          drain(tester, frames: 10, step: const Duration(milliseconds: 500));

      await openDemo(tester, 'Edits', surfaceSize: tallSurfaceSize);
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

      await tester.tap(find.byType(PlatformSwitch));
      await tester.pump();

      await tester.tap(find.text('Add an item'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300)); // the new row grows in
      check(rowText('New item 1').evaluate()).length.equals(1);
      await drain(tester, frames: 10, step: const Duration(milliseconds: 100));
      check(rowText('New item 1').evaluate()).isEmpty;
      check(find.text("Couldn't save New item 1").evaluate()).length.equals(1);
      await waitOutTheToast();

      // Short of a full swipe, so the row opens on its actions.
      await tester.timedDrag(
        find.text('Item 2'),
        const Offset(-300, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Rename'));
      await drain(tester, frames: 3, step: const Duration(milliseconds: 200));
      await tester.enterText(find.byType(EditableText), 'Renamed row');
      await tester.tap(find.text('Save'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      check(rowText('Renamed row').evaluate()).length.equals(1);
      await drain(tester, frames: 10, step: const Duration(milliseconds: 100));
      check(rowText('Renamed row').evaluate()).isEmpty;
      check(rowText('Item 2').evaluate()).length.equals(1);
      check(find.text("Couldn't save Renamed row").evaluate()).length.equals(1);
      await waitOutTheToast();

      await tester.timedDrag(
        find.text('Item 1'),
        const Offset(-700, 0),
        const Duration(milliseconds: 300),
      );
      // The dismissal then the resize take 300ms each, and the delete fails 500ms after.
      for (var frame = 0; frame < 8 && find.text('Item 1').evaluate().isNotEmpty; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      check(find.text('Item 1').evaluate()).isEmpty;
      await drain(tester, frames: 10, step: const Duration(milliseconds: 100));

      check(find.text('Item 1').evaluate()).length.equals(1);
      check(find.text("Couldn't delete Item 1").evaluate()).length.equals(1);
    });
  });
}

Finder _rowMenuFinder(String title) => find.descendant(
  of: find.ancestor(of: find.text(title), matching: find.byType(Slidable)),
  matching: find.byTooltip('More'),
);
