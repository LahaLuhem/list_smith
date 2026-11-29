import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../support/support.dart';
import 'page_shift_fixtures.dart';

void main() {
  feature('ListSmith.async depth reloads after removals', () {
    scenarioOutlineWidgets<int?>(
      'the rows a removal pulls up still show when it lands mid-reload',
      examples: const {'one page at a time': 1, 'all at once': null},
      outline: (tester, concurrency) async {
        final server = FakeServer(range(0, 8));
        final scrollController = ScrollController();
        addTearDown(scrollController.dispose);
        final controller = await pumpList(
          tester,
          fetchPage: server.offsetLateFetcher,
          scrollController: scrollController,
          rowHeight: shortRowHeight,
          endPolicy: const FixedPageCountPolicy(pageCount: 2),
          refresh: PullToRefresh(reload: ReloadToCurrentDepth(concurrency: concurrency)),
        );
        final firstPageHoldCompleter = server.hold(0, attempt: 2);
        final secondPageHoldCompleter = server.hold(1, attempt: 2);
        unawaited(controller.refresh());
        await tester.idle();
        await drain(tester, frames: 4);
        await release(tester, [firstPageHoldCompleter]);

        server.store.remove(1); // after page 0 is read, before page 1 is
        controller.remove(1);
        await tester.pump();
        await release(tester, [secondPageHoldCompleter]);

        check(await allShownItems(tester, scrollController))
            .deepEquals(server.store.take(pageSize * 2));
      },
    );

    scenarioOutlineWidgets<SignalFetcherGetter>(
      'the same on a withSignal list',
      examples: signalFetchers,
      outline: (tester, fetcherOf) async {
        final server = FakeServer(range(0, 8));
        final scrollController = ScrollController();
        addTearDown(scrollController.dispose);
        final controller = await pumpList(
          tester,
          fetchPage: fetcherOf(server),
          scrollController: scrollController,
          rowHeight: shortRowHeight,
          endPolicy: const FixedPageCountPolicy(pageCount: 3),
          refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
        );
        final lastPageHoldCompleter = server.hold(2, attempt: 2);
        unawaited(controller.refresh());
        await tester.idle();
        await drain(tester, frames: 4);
        check(server.attempts[2]).equals(2); // premise: pages 0 and 1 are back, page 2 is out

        server.store.remove(4); // from page 1, so reading it again needs its own signal
        controller.remove(4);
        await tester.pump();
        await release(tester, [lastPageHoldCompleter]);

        check(await allShownItems(tester, scrollController))
            .deepEquals(server.store.take(pageSize * 3));
      },
    );

    scenarioWidgets('the same when its save is out from before the reload', (tester) async {
      final server = FakeServer(range(0, 8));
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetLateFetcher,
        scrollController: scrollController,
        rowHeight: shortRowHeight,
        endPolicy: const FixedPageCountPolicy(pageCount: 2),
        refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
      );
      unawaited(controller.removeAsync(1, commit: Completer<void>().future));
      await tester.pump();
      final firstPageHoldCompleter = server.hold(0, attempt: 2);
      final secondPageHoldCompleter = server.hold(1, attempt: 2);
      unawaited(controller.refresh());
      await tester.idle();
      await drain(tester, frames: 4);
      await release(tester, [firstPageHoldCompleter]);

      server.store.remove(1); // the save reaches the server between the 2 reads
      await release(tester, [secondPageHoldCompleter]);

      check(await allShownItems(tester, scrollController))
          .deepEquals(server.store.take(pageSize * 2));
    });

    scenarioWidgets('the same when it lands while the page before is out', (tester) async {
      final server = FakeServer(range(0, 8));
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetEarlyFetcher,
        scrollController: scrollController,
        rowHeight: shortRowHeight,
        endPolicy: const FixedPageCountPolicy(pageCount: 2),
        refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
      );
      final firstPageHoldCompleter = server.hold(0, attempt: 2);
      unawaited(controller.refresh());
      await tester.idle();
      await drain(tester, frames: 4);

      server.store.remove(1); // page 0 was read as it went out, so before this
      controller.remove(1);
      await tester.pump();
      await release(tester, [firstPageHoldCompleter]);

      check(await allShownItems(tester, scrollController))
          .deepEquals(server.store.take(pageSize * 2));
    });

    scenarioWidgets('the same when the app tells the list only after the next page landed', (
      tester,
    ) async {
      final server = FakeServer(range(0, 8));
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetLateFetcher,
        scrollController: scrollController,
        rowHeight: shortRowHeight,
        endPolicy: const FixedPageCountPolicy(pageCount: 3),
        refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
      );
      final secondPageHoldCompleter = server.hold(1, attempt: 2);
      final lastPageHoldCompleter = server.hold(2, attempt: 2);
      unawaited(controller.refresh());
      await tester.idle();
      await drain(tester, frames: 4);

      server.store.remove(1); // the app's delete call reaches the server while page 1 is out
      await release(tester, [secondPageHoldCompleter]);
      check(server.attempts[2]).equals(2);
      controller.remove(1);
      await tester.pump();
      await release(tester, [lastPageHoldCompleter]);

      check(await allShownItems(tester, scrollController)).deepEquals(server.store);
    });

    scenarioWidgets('the same when its exit ends after the next page landed', (tester) async {
      final server = FakeServer(range(0, 8));
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetLateFetcher,
        scrollController: scrollController,
        rowHeight: shortRowHeight,
        isTransitionOn: true,
        endPolicy: const FixedPageCountPolicy(pageCount: 3),
        refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
      );
      unawaited(controller.removeAsync(1, commit: Completer<void>().future));
      await tester.pump(); // the exit starts a frame on
      final secondPageHoldCompleter = server.hold(1, attempt: 2);
      final lastPageHoldCompleter = server.hold(2, attempt: 2);
      unawaited(controller.refresh());
      await tester.idle();
      await drain(tester, frames: 4);

      server.store.remove(1); // the save reaches the server while page 1 is out
      await release(tester, [secondPageHoldCompleter]);
      check(server.attempts[2]).equals(2);
      await tester.pump(const Duration(milliseconds: 400));
      await release(tester, [lastPageHoldCompleter]);

      check(await allShownItems(tester, scrollController)).deepEquals(server.store);
    });

    scenarioWidgets('the same for a new item on no page', (tester) async {
      final server = FakeServer(range(0, 14));
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetLateFetcher,
        scrollController: scrollController,
        rowHeight: shortRowHeight,
        endPolicy: const FixedPageCountPolicy(pageCount: 3),
        refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
      );
      final secondPageHoldCompleter = server.hold(1, attempt: 2);
      final lastPageHoldCompleter = server.hold(2, attempt: 2);
      unawaited(controller.refresh());
      await tester.idle();
      await drain(tester, frames: 4);

      server.store.insert(1, 100); // after page 0 is read, so the reload reads it on no page
      controller.upsert(100);
      await tester.pump();
      await release(tester, [secondPageHoldCompleter]);
      server.store.remove(100);
      controller.remove(100);
      await tester.pump();
      await release(tester, [lastPageHoldCompleter]);

      check(await allShownItems(tester, scrollController))
          .deepEquals(server.store.take(pageSize * 3));
    });

    scenarioWidgets('a read that cannot line the pages up keeps the old list', (tester) async {
      final server = FakeServer(range(0, 8));
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetLateFetcher,
        scrollController: scrollController,
        rowHeight: shortRowHeight,
        endPolicy: const FixedPageCountPolicy(pageCount: 2),
        refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
      );
      final secondPageHoldCompleter = server.hold(1, attempt: 2);
      server.failing.add((0, 3));
      unawaited(controller.refresh());
      await tester.idle();
      await drain(tester, frames: 4);

      server.store.remove(1);
      controller.remove(1);
      await tester.pump();
      await release(tester, [secondPageHoldCompleter]);

      check(server.attempts[0]).equals(3);
      check(await allShownItems(tester, scrollController))
          .deepEquals(range(0, 5).where((item) => item != 1));
    });

    scenarioWidgets('a removal below a boundary reads nothing again above it', (tester) async {
      final server = FakeServer(range(0, 8));
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetLateFetcher,
        scrollController: scrollController,
        rowHeight: shortRowHeight,
        endPolicy: const FixedPageCountPolicy(pageCount: 2),
        refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
      );
      final secondPageHoldCompleter = server.hold(1, attempt: 2);
      unawaited(controller.refresh());
      await tester.idle();
      await drain(tester, frames: 4);

      server.store.remove(4);
      controller.remove(4);
      await tester.pump();
      await release(tester, [secondPageHoldCompleter]);

      check(await allShownItems(tester, scrollController))
          .deepEquals(server.store.take(pageSize * 2));
      check(server.attempts[0]).equals(2);
    });

    scenarioWidgets('many removals mid-reload still leave every row in order', (tester) async {
      final server = FakeServer(range(0, 14));
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      final controller = await pumpList(
        tester,
        fetchPage: server.offsetLateFetcher,
        scrollController: scrollController,
        rowHeight: shortRowHeight,
        endPolicy: const FixedPageCountPolicy(pageCount: 3),
        refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
      );
      void remove(int item) {
        server.store.remove(item);
        controller.remove(item);
      }

      final secondPageHoldCompleter = server.hold(1, attempt: 2);
      final lastPageHoldCompleter = server.hold(2, attempt: 2);
      unawaited(controller.refresh());
      await tester.idle();
      await drain(tester, frames: 4);
      remove(0);
      await release(tester, [secondPageHoldCompleter]);
      // More than a page's worth, so the pages read again for the 2 boundaries overlap.
      range(1, 4).forEach(remove);
      await release(tester, [lastPageHoldCompleter]);

      check(await allShownItems(tester, scrollController))
          .deepEquals(server.store.take(pageSize * 3));
    });
  });
}
