import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../../../support/support.dart';
import 'list_smith_controller_fixtures.dart';

void main() {
  feature('ListSmithController attaching to lists', () {
    // Labelled rows, so a draft and its saved answer look different.
    Future<void> pumpRows(
      WidgetTester tester, {
      required ListSmithController<_Row> controller,
      List<_Row> serverRows = const [],
      EditTransition editTransition = const NoEditTransition(),
      bool isMotionReduced = false,
    }) => pumpListSmith(
      tester,
      MediaQuery(
        data: MediaQueryData(disableAnimations: isMotionReduced),
        child: ListSmith<_Row>.async(
          fetchPage: PageFetcher((_) async => serverRows),
          itemIdGetter: (row) => row.id,
          endPolicy: const FixedPageCountPolicy(pageCount: 1),
          editTransition: editTransition,
          controller: controller,
          itemBuilder: (_, row, _) => Text('row ${row.id} ${row.label}'),
        ),
      ),
    );

    scenarioWidgets('search() before any list attaches the controller asserts', (tester) async {
      final controller = ListSmithController<int>();

      check(() => controller.search('1')).throws<AssertionError>();
    });

    scenarioWidgets('refresh() and search() after the list is gone are inert', (tester) async {
      final fetcher = valuedFetcher();
      final controller = ListSmithController();

      await pumpList(tester, fetchPage: fetcher.fetchPage, controller: controller);
      await drain(tester);
      await pumpListSmith(tester, const SizedBox.shrink());

      await controller.refresh();
      await controller.search('1');
      await drain(tester);

      check(fetcher.attempts).deepEquals({0: 1});
    });

    scenarioWidgets(
      'refresh(), invalidate(), reset(), endSearch() and edits before any list attached are no-ops',
      (tester) async {
        final controller = ListSmithController<int>();

        await controller.refresh();
        await controller.invalidate();
        await controller.reset();
        await controller.endSearch();
        controller
          ..upsert(1)
          ..remove(1);
      },
    );

    scenarioWidgets('an async edit with no list attached still reports a failed save', (
      tester,
    ) async {
      final controller = ListSmithController<int>();
      final reportedExceptions = <Exception>[];

      await controller.upsertAsync(
        1,
        commit: Future.syncValue(1),
        onFailure: reportedExceptions.add,
      );
      await controller.removeAsync(
        1,
        commit: Future.error(Exception('delete failed')),
        onFailure: reportedExceptions.add,
      );

      check(reportedExceptions).length.equals(1);
    });

    scenarioOutlineWidgets<({bool wasListBuilt, EditTransition editTransition})>(
      'a save made with no list attached shows in the next one, its draft then its answer',
      examples: const {
        'before any list was built': (wasListBuilt: false, editTransition: NoEditTransition()),
        'after the list went': (wasListBuilt: true, editTransition: NoEditTransition()),
        'under an edit transition': (
          wasListBuilt: false,
          editTransition: EditTransition(
            duration: Duration(milliseconds: 300),
            transitionBuilder: AnimatedSwitcher.defaultTransitionBuilder,
          ),
        ),
      },
      outline: (tester, example) async {
        final controller = ListSmithController<_Row>();
        if (example.wasListBuilt) {
          await pumpRows(tester, controller: controller);
          await drain(tester);
          await pumpListSmith(tester, const SizedBox.shrink());
        }
        final saveCompleter = Completer<_Row>();

        final savedFuture = controller.upsertAsync((
          id: 9,
          label: 'mine',
        ), commit: saveCompleter.future);
        await pumpRows(tester, controller: controller, editTransition: example.editTransition);
        await drain(tester);
        // Page 0 came without it, so this is the draft.
        check(find.text('row 9 mine').evaluate()).length.equals(1);

        saveCompleter.complete((id: 9, label: 'saved'));
        await savedFuture;
        await drain(tester);

        check(find.text('row 9 saved').evaluate()).length.equals(1);
      },
    );

    scenarioOutlineWidgets<({bool isTakenOver, Object failure})>(
      'a held save that fails reaches the app once, its draft gone',
      examples: {
        'an Error, with no list to take it': (
          isTakenOver: false,
          failure: StateError('a bug in the save'),
        ),
        'an Exception, a list taking it': (isTakenOver: true, failure: Exception('save failed')),
        'an Error, a list taking it': (isTakenOver: true, failure: StateError('a bug in the save')),
      },
      outline: (tester, example) async {
        final controller = ListSmithController<_Row>();
        final saveCompleter = Completer<_Row>();
        final reportedExceptions = <Exception>[];
        final savedFuture = controller.upsertAsync(
          (id: 9, label: 'mine'),
          commit: saveCompleter.future,
          onFailure: reportedExceptions.add,
        );
        if (example.isTakenOver) {
          await pumpRows(tester, controller: controller);
          await drain(tester);
          check(find.text('row 9 mine').evaluate()).length.equals(1);
        }

        saveCompleter.completeError(example.failure);
        final callerFailure = await savedFuture.then<Object?>(
          (_) => null,
          onError: (Object error) => error,
        );
        await drain(tester);

        check([...reportedExceptions, ?callerFailure]).deepEquals([example.failure]);
        check(find.text('row 9 mine').evaluate()).isEmpty;
      },
    );

    scenarioWidgets('a delete made with no list attached hides its row in the next one', (
      tester,
    ) async {
      final controller = ListSmithController<_Row>();

      unawaited(controller.removeAsync((id: 1, label: 'a'), commit: Completer<void>().future));
      // The server still has it, since the delete is out.
      await pumpRows(tester, controller: controller, serverRows: [(id: 1, label: 'a')]);
      await drain(tester);

      check(find.text('row 1 a').evaluate()).isEmpty;
    });

    scenarioWidgets('reset() with no list attached drops a held save, which still finishes', (
      tester,
    ) async {
      final controller = ListSmithController<_Row>();
      final saveCompleter = Completer<_Row>();
      final reportedExceptions = <Exception>[];
      final savedFuture = controller.upsertAsync(
        (id: 9, label: 'mine'),
        commit: saveCompleter.future,
        onFailure: reportedExceptions.add,
      );

      await controller.reset();
      await pumpRows(tester, controller: controller);
      await drain(tester);
      // Like a logout, so the next account's list never shows it.
      check(find.text('row 9 mine').evaluate()).isEmpty;

      saveCompleter.completeError(Exception('save failed'));
      await savedFuture;
      check(reportedExceptions).length.equals(1);
    });

    scenarioWidgets('swapping the controller moves the handle to the new one', (tester) async {
      final fetcher = valuedFetcher();
      final firstController = ListSmithController();
      final secondController = ListSmithController();

      await pumpList(tester, fetchPage: fetcher.fetchPage, controller: firstController);
      await drain(tester);
      await pumpList(tester, fetchPage: fetcher.fetchPage, controller: secondController);
      await drain(tester);

      await firstController.refresh();
      await drain(tester);
      check(fetcher.attempts).deepEquals({0: 1});

      await secondController.refresh();
      await drain(tester);
      check(fetcher.attempts).deepEquals({0: 2});
    });

    scenarioWidgets('turning on reduce motion keeps the controller driving its list', (
      tester,
    ) async {
      const editTransition = EditTransition(
        duration: Duration(milliseconds: 300),
        transitionBuilder: AnimatedSwitcher.defaultTransitionBuilder,
      );
      final controller = ListSmithController<_Row>();
      await pumpRows(tester, controller: controller, editTransition: editTransition);
      await drain(tester);
      // Its animation reads MediaQuery, so the list now depends on it.
      controller.upsert((id: 1, label: 'a'));
      await drain(tester);

      await pumpRows(
        tester,
        controller: controller,
        editTransition: editTransition,
        isMotionReduced: true,
      );
      controller.upsert((id: 2, label: 'b'));
      await drain(tester);

      check(find.text('row 2 b').evaluate()).length.equals(1);
    });
  });
}

typedef _Row = ({int id, String label});
