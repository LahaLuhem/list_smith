import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../support/support.dart';
import 'page_shift_fixtures.dart';

void main() {
  feature('ListSmith.async paging on after removals', () {
    scenarioOutlineWidgets<_RowRemover>(
      'the rows a removal pulls up still show when the next page loads',
      examples: _rowRemovers,
      outline: (tester, remove) async {
        final server = FakeServer(range(0, 14));
        final scrollController = ScrollController();
        addTearDown(scrollController.dispose);
        final controller = await pumpList(
          tester,
          fetchPage: server.offsetLateFetcher,
          scrollController: scrollController,
        );
        check(server.asked(3)).isFalse; // page 3 waits for a scroll

        server.store.remove(1);
        remove(controller);
        await tester.pump();

        check(await allShownItems(tester, scrollController)).deepEquals(server.store);
      },
    );

    scenarioWidgets('the same while the removed row is still animating out', (tester) async {
      final server = FakeServer(range(0, 14));
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetLateFetcher,
        scrollController: scrollController,
        isTransitionOn: true,
      );

      server.store.remove(1);
      controller.remove(1);
      await tester.pump(); // the exit starts a frame on
      await scrollToEnd(tester, scrollController); // no time passes, so the exit is still running
      final isAskedMidExit = server.asked(3);
      await tester.pump(const Duration(milliseconds: 400));

      check(isAskedMidExit).isTrue;
      check(await allShownItems(tester, scrollController)).deepEquals(server.store);
    });

    scenarioOutlineWidgets<_RowRemover>(
      'the same when the removal comes in while the next page is out',
      examples: _rowRemovers,
      outline: (tester, remove) async {
        final server = FakeServer(range(0, 14));
        final pageHoldCompleter = server.hold(2, attempt: 1);
        final scrollController = ScrollController();
        addTearDown(scrollController.dispose);
        final controller = await pumpList(
          tester,
          fetchPage: server.offsetLateFetcher,
          scrollController: scrollController,
          rowHeight: shortRowHeight,
        );
        check(server.asked(2)).isTrue;

        server.store.remove(1);
        remove(controller);
        await tester.pump();
        await release(tester, [pageHoldCompleter]);

        check(await allShownItems(tester, scrollController)).deepEquals(server.store);
      },
    );

    scenarioWidgets('the same while the removed row is still animating out as that page lands', (
      tester,
    ) async {
      final server = FakeServer(range(0, 14));
      final pageHoldCompleter = server.hold(2, attempt: 1);
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetLateFetcher,
        scrollController: scrollController,
        rowHeight: shortRowHeight,
        isTransitionOn: true,
      );

      server.store.remove(1);
      controller.remove(1);
      await tester.pump(); // the exit starts a frame on
      await tester.pump(const Duration(milliseconds: 50));
      final isLandingMidExit = find.text('item 1').evaluate().isNotEmpty;
      await release(tester, [pageHoldCompleter]);
      await tester.pump(const Duration(milliseconds: 400));

      check(isLandingMidExit).isTrue;
      check(await allShownItems(tester, scrollController)).deepEquals(server.store);
    });

    scenarioWidgets('the same when a save already out lands while the next page is out', (
      tester,
    ) async {
      final server = FakeServer(range(0, 14));
      final pageHoldCompleter = server.hold(3, attempt: 1);
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetLateFetcher,
        scrollController: scrollController,
      );
      final saveCompleter = Completer<void>();
      unawaited(controller.removeAsync(1, commit: saveCompleter.future));
      await tester.pump();
      await scrollToEnd(tester, scrollController);
      check(server.asked(3)).isTrue;

      server.store.remove(1);
      await release(tester, [pageHoldCompleter]);
      saveCompleter.complete();

      check(await allShownItems(tester, scrollController)).deepEquals(server.store);
    });

    scenarioWidgets('the same when a later save fails while the next page is out', (tester) async {
      final server = FakeServer(range(0, 14));
      final pageHoldCompleter = server.hold(3, attempt: 1);
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetLateFetcher,
        scrollController: scrollController,
      );
      final saveCompleter = Completer<void>();
      server.store.remove(4);
      controller.remove(4);
      unawaited(controller.removeAsync(1, commit: saveCompleter.future));
      await tester.pump();
      await scrollToEnd(tester, scrollController);
      check(server.asked(3)).isTrue;

      saveCompleter.completeError(Exception('save failed'));
      await tester.pump();
      await release(tester, [pageHoldCompleter]);

      check(await allShownItems(tester, scrollController)).deepEquals(server.store);
    });

    scenarioWidgets('the same for a new item a later page was read after', (tester) async {
      final server = FakeServer(range(0, 14));
      final pageHoldCompleter = server.hold(4, attempt: 1);
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetLateFetcher,
        scrollController: scrollController,
      );
      server.store.insert(1, 100);
      controller.upsert(100);
      await tester.pump();
      await scrollToEnd(tester, scrollController);
      check(server.asked(4)).isTrue; // premise: page 3 was read after it, page 4 waits

      server.store.remove(100);
      controller.remove(100);
      await tester.pump();
      await release(tester, [pageHoldCompleter]);

      check(await allShownItems(tester, scrollController)).deepEquals(server.store);
    });

    scenarioWidgets('removing every row on screen shows the rows after them, not the empty one', (
      tester,
    ) async {
      final server = FakeServer(range(0, 14));
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetLateFetcher,
        scrollController: scrollController,
      );

      for (final item in range(0, 8)) {
        server.store.remove(item);
        controller.remove(item);
      }
      await tester.idle();
      await drain(tester, frames: 12);

      check(await allShownItems(tester, scrollController)).deepEquals(server.store);
    });

    scenarioWidgets('the same in search results', (tester) async {
      final server = FakeServer(range(0, 28));
      final searchPageIndexes = <int>[];
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetLateFetcher,
        scrollController: scrollController,
        search: AsyncSearch(fetchPage: _evenRowsFetcher(server, searchPageIndexes)),
        query: 'even',
      );
      check(searchPageIndexes).not(.it()..contains(3));

      server.store.remove(4);
      controller.remove(4);
      await tester.pump();

      check(await allShownItems(tester, scrollController))
          .deepEquals(server.store.where((item) => item.isEven));
    });

    scenarioWidgets('the same in a feed kept while searching, once it comes back', (tester) async {
      final server = FakeServer(range(0, 14));
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = ListSmithController<int>();
      Future<void> pumpWithQuery(String query) async {
        await pumpList(
          tester,
          fetchPage: server.offsetLateFetcher,
          scrollController: scrollController,
          controller: controller,
          search: AsyncSearch(
            fetchPage: _evenRowsFetcher(server, []),
            cachePolicy: const KeepCachePolicy(),
            searchDebounce: const Duration(milliseconds: 20),
          ),
          query: query,
        );
        await settle(tester);
      }

      await pumpWithQuery('');
      await pumpWithQuery('even');
      server.store.remove(2);
      controller.remove(2);
      await pumpWithQuery('');

      check(await allShownItems(tester, scrollController)).deepEquals(server.store);
    });

    scenarioOutlineWidgets<SignalFetcherGetter>(
      'the same on a withSignal list',
      examples: signalFetchers,
      outline: (tester, fetcherOf) async {
        final server = FakeServer(range(0, 14));
        final scrollController = ScrollController();
        addTearDown(scrollController.dispose);
        final controller = await pumpList(
          tester,
          fetchPage: fetcherOf(server),
          scrollController: scrollController,
        );
        check(server.asked(3)).isFalse;

        server.store.remove(1);
        controller.remove(1);
        await tester.pump();

        check(await allShownItems(tester, scrollController)).deepEquals(server.store);
      },
    );

    scenarioWidgets('the same after a depth reload, with an offset as the cursor', (tester) async {
      final server = FakeServer(range(0, 14));
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetCursorFetcher,
        scrollController: scrollController,
        refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
      );
      unawaited(controller.refresh());
      await tester.idle();
      await drain(tester, frames: 12);
      check(server.attempts[2]).equals(2); // premise: the reload wrote page 2, the one read again

      server.store.remove(4);
      controller.remove(4);
      await tester.pump();

      check(await allShownItems(tester, scrollController)).deepEquals(server.store);
    });

    scenarioWidgets('with a removal still saving, the list still stops at its 1st empty page', (
      tester,
    ) async {
      final server = FakeServer(range(0, 14));
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetLateFetcher,
        scrollController: scrollController,
      );

      server.store.remove(1);
      unawaited(controller.removeAsync(1, commit: Completer<void>().future));
      await tester.pump();
      await scrollToEnd(tester, scrollController);

      final firstEmptyPageIndex = (server.store.length / pageSize).ceil();
      check(server.asked(firstEmptyPageIndex)).isTrue;
      check(server.asked(firstEmptyPageIndex + 1)).isFalse;
    });

    scenarioWidgets('while a save is out, each page reads the page before again only once', (
      tester,
    ) async {
      final server = FakeServer(range(0, 14));
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetLateFetcher,
        scrollController: scrollController,
      );

      server.store.remove(1);
      unawaited(controller.removeAsync(1, commit: Completer<void>().future));
      await tester.pump();

      check(await allShownItems(tester, scrollController)).deepEquals(server.store);
      check(server.attempts.values).every(.it()..isLessOrEqual(2));
    });

    scenarioWidgets('a new item alone reads no page again', (tester) async {
      final server = FakeServer(range(0, 14));
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetLateFetcher,
        scrollController: scrollController,
      );
      check(server.asked(3)).isFalse; // page 3 waits for a scroll

      server.store.insert(1, 100);
      controller.upsert(100);
      await tester.pump();
      await scrollToEnd(tester, scrollController);

      check(server.attempts.values).every(.it()..equals(1));
    });
  });
}

/// Removes row 1, which the server already dropped.
typedef _RowRemover = ValueSetter<ListSmithController<int>>;

final _rowRemovers = <String, _RowRemover>{
  'its save already answered': (controller) => controller.remove(1),
  'its save still out': (controller) =>
      unawaited(controller.removeAsync(1, commit: Completer<void>().future)),
};

/// Search over [server]'s even rows by offset, noting each page it's asked for in [pageIndexes].
SearchPageFetcher<int> _evenRowsFetcher(FakeServer<int> server, List<int> pageIndexes) =>
    SearchPageFetcher((request) async {
      pageIndexes.add(request.pageIndex);

      return server.store
          .where((item) => item.isEven)
          .skip(request.pageIndex * request.pageSize)
          .take(request.pageSize);
    });
