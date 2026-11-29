// Test-local fixtures share the file with the scenarios that use them.
// ignore_for_file: prefer-match-file-name

import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../support/support.dart';
import 'item_edits_fixtures.dart';

void main() {
  feature('ListSmith.async item edits', () {
    scenarioWidgets('an edit while the next page loads keeps both the edit and the paging', (
      tester,
    ) async {
      final server = FakeServer(range(0, 8));
      final holdCompleter = server.hold(1, attempt: 1);
      final controller = await pumpList(
        tester,
        fetchPage: server.keysetFetcher,
        itemIdGetter: byValue,
      );
      await drain(tester);

      controller.remove(0);
      await tester.pump();
      await release(tester, [holdCompleter]);

      check(shownRows()).deepEquals(rows(range(1, 8)));
      // Each next page picks up where the one before it ended, so none is asked for twice.
      final cursors = server.requests
          .where((request) => request.trigger == .nextPage)
          .map((request) => request.previousSignal)
          .toList(growable: false);
      check(cursors.toSet()).length.equals(cursors.length);
    });

    scenarioOutlineWidgets<ValueSetter<ListSmithController<LabelledRow>>>(
      'an edit made while a depth reload runs survives its commit',
      examples: {
        'a removal': (controller) => controller.remove((id: 1, label: 'a')),
        'an update': (controller) => controller.upsert((id: 1, label: 'mine')),
      },
      outline: (tester, edit) async {
        final server = FakeServer<LabelledRow>([(id: 1, label: 'a'), (id: 2, label: 'b')]);
        final controller = await pumpList<LabelledRow>(
          tester,
          fetchPage: server.offsetEarlyFetcher,
          itemIdGetter: byRowId,
          labelOf: rowLabel,
          endPolicy: const FixedPageCountPolicy(pageCount: 1),
          refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
        );
        await drain(tester);
        final holdCompleter = server.hold(0, attempt: 2);

        unawaited(controller.refresh());
        await drain(tester);
        final beforeEdit = shownRows();
        edit(controller);
        await tester.pump();
        final afterEdit = shownRows();
        check(afterEdit).not(.it()..deepEquals(beforeEdit));
        await release(tester, [holdCompleter]);

        check(server.attempts[0]).equals(2); // the reload did commit
        check(shownRows()).deepEquals(afterEdit);
      },
    );

    scenarioOutlineWidgets<bool>(
      'a reload that fails keeps the edit',
      examples: const {'made before the reload': true, 'made while it runs': false},
      outline: (tester, isBefore) async {
        final server = FakeServer(range(0, 5));
        final controller = await pumpList(
          tester,
          fetchPage: server.offsetEarlyFetcher,
          itemIdGetter: byValue,
          endPolicy: const FixedPageCountPolicy(pageCount: 2),
          refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
        );
        await drain(tester, frames: 12);
        final holdCompleter = server.hold(0, attempt: 2);
        server.failing.add((0, 2));

        if (isBefore) controller.remove(1);
        unawaited(controller.refresh());
        await drain(tester);
        if (!isBefore) controller.remove(1);
        await tester.pump();
        await release(tester, [holdCompleter]);

        check(server.attempts[0]).equals(2); // the reload ran, and its 1st page failed
        check(shownRows()).deepEquals(rows([0, 2, 3, 4, 5]));
      },
    );

    scenarioOutlineWidgets<({PaginationEndPolicy endPolicy, List<int> removed})>(
      'the end policy still counts what the server sent after items are removed',
      examples: {
        'StopOnEmptyPagesPolicy, the last page emptied': (
          endPolicy: const StopOnEmptyPagesPolicy(),
          removed: range(5, 9),
        ),
        'a short-last-page policy, one item removed': (
          endPolicy: const _ShortLastPagePolicy(),
          removed: const [7],
        ),
      },
      outline: (tester, example) async {
        final server = FakeServer(range(0, 14));
        final scrollController = ScrollController();
        addTearDown(scrollController.dispose);
        final controller = await pumpList(
          tester,
          fetchPage: server.keysetFetcher,
          itemIdGetter: byValue,
          pageSize: 5,
          rowHeight: 300, // tall enough that page 2 waits for a scroll
          endPolicy: example.endPolicy,
          scrollController: scrollController,
        );
        await drain(tester, frames: 12);
        check(server.asked(2)).isFalse;

        for (final id in example.removed) {
          server.store.remove(id);
          controller.remove(id);
        }
        for (var pass = 0; pass < 4; pass++) {
          await drain(tester, frames: 6);
          scrollController.jumpTo(scrollController.position.maxScrollExtent);
        }
        await drain(tester, frames: 12);

        check(server.asked(2)).isTrue;
        check(find.text('item 14').evaluate()).isNotEmpty;
      },
    );

    scenarioWidgets('the same when the page before is read again', (tester) async {
      final server = FakeServer(range(0, 13));
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.keysetFetcher,
        itemIdGetter: byValue,
        pageSize: 5,
        rowHeight: 300, // tall enough that page 2 waits for a scroll
        endPolicy: const _ShortLastPagePolicy(),
        scrollController: scrollController,
      );
      await drain(tester, frames: 12);
      check(server.asked(2)).isFalse;

      server.store.remove(7); // so page 2 is short, and page 1 read again ends on page 2's 1st row
      controller.remove(7);
      for (var pass = 0; pass < 4; pass++) {
        await drain(tester, frames: 6);
        scrollController.jumpTo(scrollController.position.maxScrollExtent);
      }
      await drain(tester, frames: 12);

      check(find.text('item 13').evaluate()).isNotEmpty;
      check(server.asked(3)).isFalse;
    });

    scenarioOutlineWidgets<EmptyPageBehaviour>(
      'removing everything on screen loads the next page, whatever onEmptyPage says',
      examples: const {
        'ShowEmptySurface': ShowEmptySurface(),
        'AdvanceToFirstNonEmpty': AdvanceToFirstNonEmpty(),
      },
      outline: (tester, behaviour) async {
        final server = FakeServer(range(0, 39));
        final controller = await pumpList(
          tester,
          fetchPage: server.keysetFetcher,
          itemIdGetter: byValue,
          pageSize: 20,
          rowHeight: 60, // tall enough that page 1 waits
          onEmptyPage: behaviour,
        );
        await drain(tester, frames: 12);
        check(server.asked(1)).isFalse;

        for (final id in range(0, 19)) {
          server.store.remove(id);
          controller.remove(id);
        }
        await drain(tester, frames: 12);

        check(shownRows().firstOrNull).equals('item 20');
      },
    );

    scenarioWidgets('swipe-to-delete with Dismissible works, overlap duplicate included', (
      tester,
    ) async {
      final controller = ListSmithController<int>();
      await pumpList(
        tester,
        controller: controller,
        fetchPage: pagedFetcher(const [
          [1, 2, 3],
          [3, 4, 5],
        ]),
        itemIdGetter: byValue,
        endPolicy: const FixedPageCountPolicy(pageCount: 2),
        itemBuilder: (_, item, _) => Dismissible(
          key: ValueKey(item),
          onDismissed: (_) => controller.remove(item),
          child: SizedBox(height: 50, child: Text('item $item')),
        ),
      );
      await drain(tester, frames: 12);

      await tester.drag(find.text('item 3'), const Offset(-700, 0));
      for (var frame = 0; frame < 12; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      check(tester.takeException()).isNull;
      check(shownRows()).deepEquals(rows([1, 2, 4, 5]));
    });

    scenarioWidgets('a new item on a grouped list lands in its group, one header per group', (
      tester,
    ) async {
      final controller = await pumpList<int>(
        tester,
        fetchPage: pagedFetcher(const [
          [0, 1, 10, 11],
        ]),
        itemIdGetter: byValue,
        pageSize: 4,
        endPolicy: const FixedPageCountPolicy(pageCount: 1),
        grouping: Grouping.by(
          groupBy: (item) => item ~/ 10,
          headerBuilder: (_, key) => Text('group $key'),
        ),
      );
      await drain(tester);

      controller
        ..upsert(12)
        ..upsert(20);
      await drain(tester);

      check(tester.takeException()).isNull;
      check(shownRows()).deepEquals(rows([20, 0, 1, 12, 10, 11]));
      for (final key in [0, 1, 2]) {
        check(find.text('group $key').evaluate()).length.equals(1);
      }
    });

    scenarioWidgets('a new grouping places a pending new item by its own groups', (tester) async {
      final controller = ListSmithController<int>();
      // Built once, so only the grouping changes.
      final fetchPage = pagedFetcher(const [
        [10, 12, 21, 23],
      ]);
      Future<void> pumpGroupedBy(GroupKeyOf<int, int> groupBy) => pumpList<int>(
        tester,
        controller: controller,
        fetchPage: fetchPage,
        itemIdGetter: byValue,
        pageSize: 4,
        endPolicy: const FixedPageCountPolicy(pageCount: 1),
        grouping: Grouping.by(groupBy: groupBy, headerBuilder: (_, key) => Text('group $key')),
      );
      await pumpGroupedBy((item) => item ~/ 10);
      await drain(tester);
      controller.upsert(11);
      await drain(tester);

      await pumpGroupedBy((item) => item % 2);

      // As if added under odd and even: 11 opens the odd group.
      check(shownRows()).deepEquals(rows([10, 12, 11, 21, 23]));
    });

    scenarioWidgets('a removal while searching still shows in the feed once the search clears', (
      tester,
    ) async {
      final controller = ListSmithController<int>();
      await _pumpKept(tester, controller, query: '');
      await drain(tester);
      await _pumpKept(tester, controller, query: 'q');
      await settle(tester);
      check(shownRows()).deepEquals(rows([2, 4, 6]));

      controller.remove(4);
      await tester.pump();
      await _pumpKept(tester, controller, query: '');
      await settle(tester);

      check(shownRows()).deepEquals(rows([1, 2, 3, 5, 6]));
    });

    scenarioWidgets('a refresh while searching does not bring a removed row back afterwards', (
      tester,
    ) async {
      final server = FakeServer(range(1, 6));
      final feedCatchUpHoldCompleter = server.hold(0, attempt: 2);
      final controller = ListSmithController<int>();
      await _pumpKept(tester, controller, query: '', feed: server.offsetLateFetcher);
      await drain(tester);
      await _pumpKept(tester, controller, query: 'q', feed: server.offsetLateFetcher);
      await settle(tester);

      server.store.remove(4);
      controller.remove(4);
      await controller.refresh(); // the kept feed owes a re-read for this
      await drain(tester, frames: 12);
      await _pumpKept(tester, controller, query: '', feed: server.offsetLateFetcher);
      await settle(tester);

      check(server.attempts[0]).equals(2); // the feed's re-read is still in flight
      check(shownRows()).deepEquals(rows([1, 2, 3, 5, 6]));
      await release(tester, [feedCatchUpHoldCompleter]);
      check(shownRows()).deepEquals(rows([1, 2, 3, 5, 6]));
    });

    scenarioWidgets('a new item skips the search results and joins the feed', (tester) async {
      final controller = ListSmithController<int>();
      await _pumpKept(tester, controller, query: '');
      await drain(tester);
      await _pumpKept(tester, controller, query: 'q');
      await settle(tester);

      controller.upsert(100);
      await tester.pump();
      check(shownRows()).deepEquals(rows([2, 4, 6]));
      await _pumpKept(tester, controller, query: '');
      await settle(tester);

      check(shownRows()).deepEquals(rows([100, 1, 2, 3, 4, 5, 6]));
    });

    scenarioOutlineWidgets<Reload>(
      'a refresh after an edit shows the server copy again',
      examples: const {
        'ReloadToCurrentDepth': ReloadToCurrentDepth(),
        'ResetToFirstPage': ResetToFirstPage(),
      },
      outline: (tester, reload) async {
        final server = FakeServer<LabelledRow>([(id: 1, label: 'a'), (id: 2, label: 'b')]);
        final controller = await pumpList<LabelledRow>(
          tester,
          fetchPage: server.offsetLateFetcher,
          itemIdGetter: byRowId,
          labelOf: rowLabel,
          endPolicy: const FixedPageCountPolicy(pageCount: 1),
          refresh: PullToRefresh(reload: reload),
        );
        await drain(tester);
        final before = shownRows();

        controller.upsert((id: 1, label: 'mine'));
        await tester.pump();
        check(shownRows()).not(.it()..deepEquals(before));

        await controller.refresh(); // the save failed, so the server still has the old copy
        await drain(tester, frames: 12);

        check(shownRows()).deepEquals(before);
      },
    );
  });
}

/// A feed kept by [KeepCachePolicy] under a search that returns the even rows.
Future<void> _pumpKept(
  WidgetTester tester,
  ListSmithController<int> controller, {
  required String query,
  PageFetcher<int>? feed,
}) => pumpList(
  tester,
  controller: controller,
  fetchPage: feed ?? pagedFetcher([range(1, 6)]),
  itemIdGetter: byValue,
  pageSize: 6,
  endPolicy: const FixedPageCountPolicy(pageCount: 1),
  query: query,
  search: AsyncSearch(
    fetchPage: pagedSearchFetcher(const [
      [2, 4, 6],
    ]),
    cachePolicy: const KeepCachePolicy(),
    searchDebounce: const Duration(milliseconds: 20),
  ),
);

final class const _ShortLastPagePolicy() extends PaginationEndPolicy {
  @override
  bool hasReachedEnd(EndContext context) =>
      context.pageCount > 0 && context.lastPageItemCount < context.pageSize;
}
