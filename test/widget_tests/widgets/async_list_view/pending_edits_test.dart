import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../support/support.dart';
import 'item_edits_fixtures.dart';

void main() {
  feature('ListSmith.async edits whose save is still out', () {
    Future<(FakeServer<LabelledRow>, ListSmithController<LabelledRow>)> pumpRows(
      WidgetTester tester, {
      Refresh refresh = const PullToRefresh(reload: ReloadToCurrentDepth()),
      EditTransition editTransition = const NoEditTransition(),
    }) async {
      final server = FakeServer<LabelledRow>([(id: 1, label: 'a'), (id: 2, label: 'b')]);
      final controller = await pumpList<LabelledRow>(
        tester,
        fetchPage: server.offsetEarlyFetcher,
        itemIdGetter: byRowId,
        labelOf: rowLabel,
        endPolicy: const FixedPageCountPolicy(pageCount: 1),
        refresh: refresh,
        editTransition: editTransition,
      );
      await drain(tester);

      return (server, controller);
    }

    scenarioOutlineWidgets<
      ({Refresh refresh, AsyncValueSetter<ListSmithController<LabelledRow>> reread})
    >(
      'a draft stays through a re-read while its save is out',
      examples: {
        'a depth reload': (
          refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
          reread: (controller) => controller.refresh(),
        ),
        'a pull that starts over': (
          refresh: const PullToRefresh(),
          reread: (controller) => controller.refresh(),
        ),
        'invalidate()': (
          refresh: const PullToRefresh(),
          reread: (controller) => controller.invalidate(),
        ),
      },
      outline: (tester, example) async {
        final (server, controller) = await pumpRows(tester, refresh: example.refresh);

        unawaited(
          controller.upsertAsync((id: 1, label: 'mine'), commit: Completer<LabelledRow>().future),
        );
        await tester.pump();
        await example.reread(controller);
        await drain(tester, frames: 12);

        check(server.attempts[0]).equals(2); // premise: re-read
        check(shownRows()).deepEquals(rows(['1 mine', '2 b']));
      },
    );

    scenarioOutlineWidgets<SearchCachePolicy>(
      'a draft stays through a search and back while its save is out',
      examples: const {
        'ReplaceCachePolicy': ReplaceCachePolicy(),
        'KeepCachePolicy': KeepCachePolicy(),
      },
      outline: (tester, cachePolicy) async {
        final server = FakeServer<LabelledRow>([
          (id: 1, label: 'a'),
          (id: 2, label: 'b'),
          (id: 3, label: 'c'),
        ]);
        final controller = ListSmithController<LabelledRow>();
        Future<void> pumpQuery(String query) => pumpList<LabelledRow>(
          tester,
          controller: controller,
          fetchPage: server.offsetEarlyFetcher,
          itemIdGetter: byRowId,
          labelOf: rowLabel,
          endPolicy: const FixedPageCountPolicy(pageCount: 1),
          query: query,
          search: AsyncSearch(
            fetchPage: SearchPageFetcher((_) async => server.store.where((row) => row.id.isOdd)),
            cachePolicy: cachePolicy,
            searchDebounce: const Duration(milliseconds: 20),
          ),
        );
        await pumpQuery('');
        await drain(tester);

        unawaited(
          controller.upsertAsync((id: 1, label: 'mine'), commit: Completer<LabelledRow>().future),
        );
        await tester.pump();
        await pumpQuery('odd');
        await settle(tester);
        final resultRows = shownRows();
        await pumpQuery('');
        await settle(tester);
        await drain(tester, frames: 12);

        check(resultRows).deepEquals(rows(['1 mine', '3 c']));
        check(shownRows()).deepEquals(rows(['1 mine', '2 b', '3 c']));
      },
    );

    scenarioOutlineWidgets<
      ({ValueSetter<ListSmithController<LabelledRow>> edit, Iterable<String> shownRows})
    >(
      'a new item and a delete hold through a re-read while their save is out',
      examples: {
        'a new item': (
          edit: (controller) => unawaited(
            controller.upsertAsync((id: 9, label: 'new'), commit: Completer<LabelledRow>().future),
          ),
          shownRows: rows(['9 new', '1 a', '2 b']),
        ),
        'a delete': (
          edit: (controller) => unawaited(
            controller.removeAsync((id: 2, label: 'b'), commit: Completer<void>().future),
          ),
          shownRows: rows(['1 a']),
        ),
      },
      outline: (tester, example) async {
        final (server, controller) = await pumpRows(tester);

        example.edit(controller);
        await tester.pump();
        await controller.refresh();
        await drain(tester, frames: 12);

        check(server.attempts[0]).equals(2); // premise: re-read
        check(shownRows()).deepEquals(example.shownRows);
      },
    );

    scenarioWidgets('a delete stays hidden on pages loaded while its save is out', (tester) async {
      final server = FakeServer(range(1, 20));
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetEarlyFetcher,
        itemIdGetter: byValue,
        pageSize: 10,
        rowHeight: 300, // tall enough that page 1 waits for a scroll
        scrollController: scrollController,
      );
      await drain(tester, frames: 12);
      check(server.asked(1)).isFalse;

      unawaited(controller.removeAsync(10, commit: Completer<void>().future)); // page 0's last row
      server.store.insert(0, 0); // pushes 10 onto page 1
      await tester.pump();
      scrollController.jumpTo(scrollController.position.maxScrollExtent);
      await drain(tester, frames: 12);

      check(server.asked(1)).isTrue;
      check(find.text('item 9', skipOffstage: false).evaluate()).isNotEmpty; // 10's spot is built
      check(find.text('item 10', skipOffstage: false).evaluate()).isEmpty;
    });

    scenarioWidgets('once the save answers, what it gave back shows', (tester) async {
      final (server, controller) = await pumpRows(tester);
      final saveCompleter = Completer<LabelledRow>();
      final savedFuture = controller.upsertAsync((
        id: 1,
        label: 'mine',
      ), commit: saveCompleter.future);
      await tester.pump();
      await controller.refresh(); // re-read while the save is out
      await drain(tester, frames: 12);

      server.store[0] = (id: 1, label: 'saved');
      saveCompleter.complete((id: 1, label: 'saved'));
      await savedFuture;
      await tester.pump();

      check(shownRows()).deepEquals(rows(['1 saved', '2 b']));
    });

    scenarioOutlineWidgets<
      Future<void> Function(ListSmithController<LabelledRow>, ValueSetter<Exception> onFailure)
    >(
      'a failed save goes to onFailure instead of throwing',
      examples: {
        'upsertAsync': (controller, onFailure) => controller.upsertAsync(
          (id: 1, label: 'mine'),
          commit: Future.error(Exception('save failed')),
          onFailure: onFailure,
        ),
        'removeAsync': (controller, onFailure) => controller.removeAsync(
          (id: 2, label: 'b'),
          commit: Future.error(Exception('delete failed')),
          onFailure: onFailure,
        ),
      },
      outline: (tester, edit) async {
        final (_, controller) = await pumpRows(tester);
        final reportedExceptions = <Exception>[];

        await edit(controller, reportedExceptions.add);
        await tester.pump();

        check(reportedExceptions).length.equals(1);
        check(shownRows()).deepEquals(rows(['1 a', '2 b']));
      },
    );

    scenarioWidgets("a failed save brings back the list's own copy, not the caller's", (
      tester,
    ) async {
      final (server, controller) = await pumpRows(tester);
      server.store[0] = (id: 1, label: 'theirs'); // another writer
      await controller.refresh();
      await drain(tester, frames: 12);
      final saveCompleter = Completer<LabelledRow>();
      final savedFuture = controller.upsertAsync((
        id: 1,
        label: 'mine',
      ), commit: saveCompleter.future);
      await tester.pump();

      saveCompleter.completeError(Exception('save failed'));
      await savedFuture;
      await tester.pump();

      check(shownRows()).deepEquals(rows(['1 theirs', '2 b']));
    });

    scenarioWidgets('a failed save of an item no page has loaded leaves nothing on top', (
      tester,
    ) async {
      final server = FakeServer(range(1, 20));
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetEarlyFetcher,
        itemIdGetter: byValue,
        pageSize: 10,
        rowHeight: 300, // tall enough that page 1 waits for a scroll
      );
      await drain(tester, frames: 12);
      check(server.asked(1)).isFalse;
      final saveCompleter = Completer<int>();
      final savedFuture = controller.upsertAsync(15, commit: saveCompleter.future);
      await tester.pump();
      check(shownRows().first).equals('item 15'); // premise

      saveCompleter.completeError(Exception('save failed'));
      await savedFuture;
      await tester.pump();

      check(shownRows().first).equals('item 1');
    });

    scenarioWidgets('a save that comes back under another id fails in development', (tester) async {
      final (_, controller) = await pumpRows(tester);
      final savedFuture = controller.upsertAsync((
        id: 9,
        label: 'new',
      ), commit: Future.syncValue((id: 10, label: 'new')));

      await check(savedFuture).throws<AssertionError>();
      await tester.pump();

      check(shownRows()).deepEquals(rows(['1 a', '2 b']));
    });

    scenarioWidgets('a delete whose save throws an Error is undone, and the Error goes on', (
      tester,
    ) async {
      final (_, controller) = await pumpRows(tester);
      final deleteCompleter = Completer<void>();
      final removedFuture = controller.removeAsync((
        id: 2,
        label: 'b',
      ), commit: deleteCompleter.future);
      await tester.pump();
      check(shownRows()).deepEquals(rows(['1 a'])); // premise: hidden while the save is out

      deleteCompleter.completeError(StateError('bug in the delete'));

      await check(removedFuture).throws<StateError>();
      await tester.pump();
      check(shownRows()).deepEquals(rows(['1 a', '2 b']));
    });

    scenarioWidgets('reset() mid-save drops the draft, and its late answer changes nothing', (
      tester,
    ) async {
      final (_, controller) = await pumpRows(tester);
      final saveCompleter = Completer<LabelledRow>();
      final savedFuture = controller.upsertAsync((
        id: 9,
        label: 'new',
      ), commit: saveCompleter.future);
      await tester.pump();
      check(shownRows().first).equals('item 9 new');

      await controller.reset();
      await drain(tester, frames: 12);
      final resetRows = shownRows();
      saveCompleter.complete((id: 9, label: 'new'));
      await savedFuture;
      await tester.pump();

      check(resetRows).deepEquals(rows(['1 a', '2 b']));
      check(shownRows()).deepEquals(rows(['1 a', '2 b']));
    });

    scenarioOutlineWidgets<EditTransition>(
      'saves answering after the list is gone still finish, failures reported',
      examples: const {
        'rows changing at once': NoEditTransition(),
        'rows animating in and out': EditTransition(
          duration: Duration(milliseconds: 300),
          transitionBuilder: AnimatedSwitcher.defaultTransitionBuilder,
        ),
      },
      outline: (tester, editTransition) async {
        final (_, controller) = await pumpRows(tester, editTransition: editTransition);
        final saveCompleter = Completer<LabelledRow>();
        final createCompleter = Completer<LabelledRow>();
        final deleteCompleter = Completer<void>();
        final reportedExceptions = <Exception>[];
        final savedFuture = controller.upsertAsync((
          id: 1,
          label: 'mine',
        ), commit: saveCompleter.future);
        final createdFuture = controller.upsertAsync(
          (id: 9, label: 'new'),
          commit: createCompleter.future,
          onFailure: reportedExceptions.add,
        );
        final removedFuture = controller.removeAsync(
          (id: 2, label: 'b'),
          commit: deleteCompleter.future,
          onFailure: reportedExceptions.add,
        );
        await tester.pump();

        await tester.pumpWidget(const SizedBox()); // the list goes
        saveCompleter.complete((id: 1, label: 'saved'));
        createCompleter.completeError(Exception('save failed'));
        deleteCompleter.completeError(Exception('delete failed'));
        await (savedFuture, createdFuture, removedFuture).wait;

        check(reportedExceptions).length.equals(2);
      },
    );
  });
}
