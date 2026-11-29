import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../../../support/support.dart';
import 'edit_transition_fixtures.dart';

void main() {
  feature('ListSmith.async edit transitions while a save is out', () {
    scenarioWidgets('a delete that fails mid-exit turns its row round, state kept', (tester) async {
      final controller = await pumpRows(tester);
      await tester.tap(find.text('off 2'));
      await tester.pump();
      final deleteCompleter = Completer<void>();

      final removedFuture = controller.removeAsync(2, commit: deleteCompleter.future);
      await startExit(tester);
      await tester.pump(const Duration(milliseconds: 150));
      final leavingHeight = heightOf(2);
      check(leavingHeight).isLessThan(50);
      deleteCompleter.completeError(Exception('delete failed'));
      await removedFuture;
      await tester.pump(); // a restarted ticker's 1st frame has no time in it
      await tester.pump(const Duration(milliseconds: 50));
      final returningHeight = heightOf(2);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      check(returningHeight).isGreaterThan(leavingHeight);
      check(heightOf(2)).equals(50);
      check(shownToggleRows()).deepEquals(['off 1', 'on 2', 'off 3']);
    });

    scenarioWidgets('a delete that fails after its exit grows its row back in', (tester) async {
      final controller = await pumpRows(tester);
      final deleteCompleter = Completer<void>();

      final removedFuture = controller.removeAsync(2, commit: deleteCompleter.future);
      await startExit(tester);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      check(shownToggleRows()).deepEquals(['off 1', 'off 3']); // premise: the exit is over
      deleteCompleter.completeError(Exception('delete failed'));
      await removedFuture;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      final growingHeight = heightOf(2);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();

      check(growingHeight)
        ..isGreaterThan(0)
        ..isLessThan(50);
      check(heightOf(2)).equals(50);
      check(shownToggleRows()).deepEquals(['off 1', 'off 2', 'off 3']);
    });

    scenarioOutlineWidgets<({int item, bool isCoveredByNewerEdit, bool leaves})>(
      'a failed save animates out only a row it brought in',
      examples: const {
        'a new row': (item: 9, isCoveredByNewerEdit: false, leaves: true),
        'a row already shown': (item: 2, isCoveredByNewerEdit: false, leaves: false),
        'a new row a newer edit covers': (item: 9, isCoveredByNewerEdit: true, leaves: false),
      },
      outline: (tester, example) async {
        final controller = await pumpRows(tester);
        final saveCompleter = Completer<int>();

        final savedFuture = controller.upsertAsync(example.item, commit: saveCompleter.future);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400)); // past any entry
        await tester.pump();
        if (example.isCoveredByNewerEdit) controller.upsert(example.item);
        saveCompleter.completeError(Exception('save failed'));
        await savedFuture;
        await startExit(tester);
        await tester.pump(const Duration(milliseconds: 150));
        final failedHeight = heightOf(example.item);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();

        check(failedHeight < 50).equals(example.leaves);
        check(shownToggleRows().contains('off ${example.item}')).equals(!example.leaves);
      },
    );

    scenarioWidgets('a default refresh mid-exit lets a pending delete finish leaving', (
      tester,
    ) async {
      final server = FakeServer(const [1, 2, 3]); // still has 2 while the delete is out
      final controller = await pumpRows(
        tester,
        fetchPage: server.offsetLateFetcher,
        refresh: const PullToRefresh(),
      );

      unawaited(controller.removeAsync(2, commit: Completer<void>().future));
      await startExit(tester);
      await tester.pump(const Duration(milliseconds: 100));
      await controller.refresh();
      await drain(tester, frames: 12);
      check(server.attempts[0]).equals(2); // premise: page 0 was read again
      check(heightOf(2)).isLessThan(50);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();

      check(shownToggleRows()).deepEquals(['off 1', 'off 3']);
    });

    scenarioWidgets('a query change mid-exit keeps a pending delete hidden, in results and feed', (
      tester,
    ) async {
      final controller = ListSmithController<int>();
      await pumpKept(tester, controller, query: '');

      unawaited(controller.removeAsync(4, commit: Completer<void>().future));
      await startExit(tester);
      await tester.pump(const Duration(milliseconds: 100));
      check(heightOf(4)).isLessThan(50);
      await pumpKept(tester, controller, query: 'q');
      await settle(tester);
      final resultRows = shownToggleRows();
      await pumpKept(tester, controller, query: '');
      await settle(tester);

      check(resultRows).deepEquals(['off 2', 'off 6']);
      check(shownToggleRows()).deepEquals(['off 1', 'off 2', 'off 3', 'off 5', 'off 6']);
    });

    scenarioWidgets(
      'reset() mid-exit drops a pending delete, and its late answer changes nothing',
      (tester) async {
        final server = FakeServer(const [1, 2, 3]); // still has 2 while the delete is out
        final controller = await pumpRows(tester, fetchPage: server.offsetLateFetcher);
        final deleteCompleter = Completer<void>();

        final removedFuture = controller.removeAsync(2, commit: deleteCompleter.future);
        await startExit(tester);
        await tester.pump(const Duration(milliseconds: 100));
        check(heightOf(2)).isLessThan(50);
        await controller.reset();
        await drain(tester, frames: 12);
        final resetRows = shownToggleRows();
        deleteCompleter.complete();
        await removedFuture;
        await tester.pump();

        check(resetRows).deepEquals(['off 1', 'off 2', 'off 3']);
        check(shownToggleRows()).deepEquals(['off 1', 'off 2', 'off 3']);
      },
    );
  });
}
