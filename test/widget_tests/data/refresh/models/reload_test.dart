import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';
import 'package:list_smith/src/widgets/defaults/defaults.dart';

import '../../../../support/support.dart';

void main() {
  feature('ListSmith.async reloads', () {
    // Each page yields one item stamped `page * 1000 + attempt`, so a test can tell a refetched page
    // from its 1st load. `attempts` records how many times each index was fetched.
    ({PageFetcher<int> fetchPage, Map<int, int> attempts}) valuedFetcher({int? failPageOnReload}) {
      final attempts = <int, int>{};
      final fetchPage = PageFetcher<int>((request) async {
        final attempt = attempts[request.pageIndex] = (attempts[request.pageIndex] ?? 0) + 1;
        if (request.pageIndex == failPageOnReload && attempt == 2) throw Exception('reload boom');

        return [request.pageIndex * 1000 + attempt];
      });

      return (fetchPage: fetchPage, attempts: attempts);
    }

    scenarioWidgets('re-fetches every loaded page, keeping depth', (tester) async {
      final fetcher = valuedFetcher();

      await pumpListSmith(
        tester,
        ListSmith.async(
          fetchPage: fetcher.fetchPage,
          itemIdGetter: (item) => item,
          endPolicy: const FixedPageCountPolicy(pageCount: 3),
          refresh: const PullToRefresh(reload: ReloadToCurrentDepth(concurrency: null)),
          itemBuilder: (_, item, _) => Text('item $item'),
        ),
      );
      await drain(tester, frames: 12);
      check(fetcher.attempts).deepEquals({0: 1, 1: 1, 2: 1});

      await pullToRefresh(tester, find.text('item 1'));

      // All 3 loaded pages were fetched again, and page 0 now shows its fresh value (attempt 2).
      check(fetcher.attempts).deepEquals({0: 2, 1: 2, 2: 2});
      check(find.text('item 2').evaluate()).length.equals(1);
      check(find.text('item 1').evaluate()).length.equals(0);
    });

    scenarioWidgets('the default reload re-reads page 1 alone', (tester) async {
      final server = FakeServer(List.generate(60, (index) => index));
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      await pumpListSmith(
        tester,
        ListSmith.async(
          fetchPage: server.offsetLateFetcher,
          itemIdGetter: (item) => item,
          scroll: ListScrollConfig(controller: scrollController),
          itemBuilder: (_, item, _) => SizedBox(height: 100, child: Text('item $item')),
        ),
      );
      await drain(tester);
      await tester.scrollUntilVisible(find.text('item 20'), 300, scrollable: listScrollableFinder);
      scrollController.jumpTo(0);
      await drain(tester);
      check(server.attempts).deepEquals({0: 1, 1: 1}); // premise: 2 pages loaded

      await pullToRefresh(tester, find.text('item 0'));

      check(server.attempts).deepEquals({0: 2, 1: 1});
    });

    scenarioOutlineWidgets<({Reload reload, List<int> serverItems, String shownText})>(
      'a pull keeps what shows under the spinning indicator until its page lands',
      examples: const {
        'rows, the default reload': (
          reload: ResetToFirstPage(),
          serverItems: [1, 2, 3],
          shownText: 'item 1',
        ),
        'rows, a depth reload': (
          reload: ReloadToCurrentDepth(),
          serverItems: [1, 2, 3],
          shownText: 'item 1',
        ),
        'the empty screen, the default reload': (
          reload: ResetToFirstPage(),
          serverItems: [],
          shownText: 'nothing here',
        ),
      },
      outline: (tester, example) async {
        final server = FakeServer(example.serverItems);
        await pumpListSmith(
          tester,
          ListSmith.async(
            fetchPage: server.offsetLateFetcher,
            itemIdGetter: (item) => item,
            refresh: PullToRefresh(
              reload: example.reload,
              indicatorBuilder: (_, state) => Text('indicator ${state.phase.name}'),
            ),
            emptyBuilder: (_) => const Text('nothing here'),
            itemBuilder: (_, item, _) => Text('item $item'),
          ),
        );
        await drain(tester);
        final holdCompleter = server.hold(0, attempt: 2);
        server.store.insert(0, 0);

        await pullToRefresh(tester, listScrollableFinder);
        check(find.text(example.shownText).evaluate()).length.equals(1);
        check(find.text('indicator refreshing').evaluate()).length.equals(1);
        await release(tester, [holdCompleter]);

        check(find.text('item 0').evaluate()).length.equals(1);
      },
    );

    scenarioWidgets(
      'with nothing loaded yet, a pull shows the 1st-page loader while it asks again',
      (tester) async {
        final server = FakeServer([1, 2, 3])..failing.add((0, 1));
        final holdCompleter = server.hold(0, attempt: 2);

        await pumpListSmith(
          tester,
          ListSmith.async(
            fetchPage: server.offsetLateFetcher,
            itemIdGetter: (item) => item,
            itemBuilder: (_, item, _) => Text('item $item'),
          ),
        );
        await drain(tester);
        final errorIndicatorFinder = find.byType(NeutralErrorIndicator);
        check(errorIndicatorFinder.evaluate()).length.equals(1); // premise: the 1st page failed

        await pullToRefresh(tester, errorIndicatorFinder);
        // Nothing to keep, so the error gives way instead of sitting under the indicator.
        check(errorIndicatorFinder.evaluate()).isEmpty;
        check(find.byType(NeutralLoadingIndicator).evaluate()).length.equals(1);
        await release(tester, [holdCompleter]);

        check(find.text('item 1').evaluate()).length.equals(1);
      },
    );

    scenarioOutlineWidgets<({Reload reload, int failingPage})>(
      'a failed pull keeps every page old',
      examples: const {
        'the default reload': (reload: ResetToFirstPage(), failingPage: 0),
        'a depth reload': (reload: ReloadToCurrentDepth(concurrency: null), failingPage: 1),
      },
      outline: (tester, example) async {
        final fetcher = valuedFetcher(failPageOnReload: example.failingPage);

        await pumpListSmith(
          tester,
          ListSmith.async(
            fetchPage: fetcher.fetchPage,
            itemIdGetter: (item) => item,
            endPolicy: const FixedPageCountPolicy(pageCount: 3),
            refresh: PullToRefresh(reload: example.reload),
            itemBuilder: (_, item, _) => Text('item $item'),
          ),
        );
        await drain(tester, frames: 12);

        await pullToRefresh(tester, find.text('item 1'));

        // One page failed, so nothing is committed: the pre-refresh values all remain.
        check(find.text('item 1').evaluate()).length.equals(1); // page 0 still old
        check(find.text('item 1001').evaluate()).length.equals(1); // page 1 still old
        check(find.text('item 2001').evaluate()).length.equals(1); // page 2 still old
        check(find.text('item 2').evaluate()).length.equals(0); // no fresh value committed
      },
    );

    scenarioWidgets('a failed page stops the reload asking for the pages after it', (tester) async {
      final fetcher = valuedFetcher(failPageOnReload: 1);

      await pumpListSmith(
        tester,
        ListSmith.async(
          fetchPage: fetcher.fetchPage,
          itemIdGetter: (item) => item,
          endPolicy: const FixedPageCountPolicy(pageCount: 3),
          refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
          itemBuilder: (_, item, _) => Text('item $item'),
        ),
      );
      await drain(tester, frames: 12);

      await pullToRefresh(tester, find.text('item 1'));

      // One at a time, so page 2 would go out after page 1 failed, only to be thrown away.
      check(fetcher.attempts).deepEquals({0: 2, 1: 2, 2: 1});
    });

    scenarioWidgets('a failed page reaches the observer', (tester) async {
      final fetcher = valuedFetcher(failPageOnReload: 1);
      final observer = RecordingListSmithObserver();

      await pumpListSmith(
        tester,
        ListSmith.async(
          fetchPage: fetcher.fetchPage,
          itemIdGetter: (item) => item,
          endPolicy: const FixedPageCountPolicy(pageCount: 3),
          refresh: const PullToRefresh(reload: ReloadToCurrentDepth(concurrency: null)),
          observer: observer,
          itemBuilder: (_, item, _) => Text('item $item'),
        ),
      );
      await drain(tester, frames: 12);

      await pullToRefresh(tester, find.text('item 1'));

      check(observer.lastException).isA<Exception>();
    });

    scenarioWidgets('a reload in search mode reads the search fetcher for its signal', (
      tester,
    ) async {
      final searchAttempts = <int, int>{};
      final searchCursors = <int, Object?>{};
      final searchFetchPage = SearchPageFetcher<int>.withSignal((request) async {
        final pageIndex = request.pageIndex;
        final attempt = searchAttempts.update(pageIndex, (count) => count + 1, ifAbsent: () => 1);
        searchCursors[pageIndex] = request.previousSignal;

        return ([pageIndex * 1000 + attempt], 'scursor$pageIndex');
      });
      final controller = ListSmithController();

      await pumpListSmith(
        tester,
        ListSmith.async(
          // A plain index-based normal fetcher, so only the search side reports a signal. If the reload
          // asked the normal fetcher instead, it would take the parallel path, not this one.
          fetchPage: PageFetcher((request) async => [request.pageIndex]),
          itemIdGetter: (item) => item,
          search: AsyncSearch(fetchPage: searchFetchPage),
          query: 'q',
          // Not a signal-requiring policy: that one asserts both fetchers report a signal, which would
          // destroy the asymmetry this scenario turns on.
          endPolicy: const FixedPageCountPolicy(pageCount: 2),
          controller: controller,
          refresh: const PullToRefresh(reload: ReloadToCurrentDepth(concurrency: null)),
          itemBuilder: (_, item, _) => Text('item $item'),
        ),
      );
      await settle(tester);
      check(searchAttempts).deepEquals({0: 1, 1: 1});

      await controller.refresh();
      await drain(tester, frames: 16);

      // In search mode the reload asks the search fetcher whether it's signal-based, so this runs in
      // order and threads the search cursor, though `concurrency: null` asks for parallel.
      check(searchAttempts).deepEquals({0: 2, 1: 2});
      check(searchCursors[1]).equals('scursor0');
      check(find.text('item 2').evaluate()).length.equals(1);
      check(find.text('item 1002').evaluate()).length.equals(1);
    });

    scenarioWidgets('a withSignal source commits the whole chain when every page succeeds', (
      tester,
    ) async {
      final attempts = <int, int>{};
      final cursorsSeen = <int, Object?>{};
      final fetchPage = PageFetcher<int>.withSignal((request) async {
        final pageIndex = request.pageIndex;
        final attempt = attempts.update(pageIndex, (count) => count + 1, ifAbsent: () => 1);
        cursorsSeen[pageIndex] = request.previousSignal;

        return ([pageIndex * 1000 + attempt], pageIndex >= 2 ? null : 'cursor$pageIndex');
      });

      await pumpListSmith(
        tester,
        ListSmith.async(
          fetchPage: fetchPage,
          itemIdGetter: (item) => item,
          endPolicy: const StopOnNullSignalPolicy(),
          refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
          itemBuilder: (_, item, _) => Text('item $item'),
        ),
      );
      await drain(tester, frames: 12);
      check(attempts).deepEquals({0: 1, 1: 1, 2: 1});

      await pullToRefresh(tester, find.text('item 1'));

      // The sibling scenario always fails mid-chain, so it returns before committing and never covers
      // this. Here every page succeeds, so the reload reaches its commit.
      check(attempts).deepEquals({0: 2, 1: 2, 2: 2});
      check(find.text('item 2').evaluate()).length.equals(1);
      check(find.text('item 1002').evaluate()).length.equals(1);
      check(find.text('item 2002').evaluate()).length.equals(1);
      // Old values all replaced, so the commit was whole and not page-by-page.
      check(find.text('item 1').evaluate()).length.equals(0);
      check(find.text('item 2001').evaluate()).length.equals(0);
      // Each page was handed the previous page's fresh cursor, so the chain was rebuilt in order.
      check(cursorsSeen[0]).isNull;
      check(cursorsSeen[1]).equals('cursor0');
      check(cursorsSeen[2]).equals('cursor1');
    });

    scenarioWidgets('a withSignal commit drops a page still in flight', (tester) async {
      final holdCompleter = Completer<void>();
      final attempts = <int, int>{};
      final fetchPage = PageFetcher<int>.withSignal((request) async {
        final pageIndex = request.pageIndex;
        final attempt = attempts.update(pageIndex, (count) => count + 1, ifAbsent: () => 1);
        // Page 3 is held on its 1st attempt only, so the reload's own walk never blocks.
        if (pageIndex == 3 && attempt == 1) await holdCompleter.future;

        return ([pageIndex * 1000 + attempt], 'cursor$pageIndex');
      });

      await pumpListSmith(
        tester,
        ListSmith.async(
          fetchPage: fetchPage,
          itemIdGetter: (item) => item,
          endPolicy: const FixedPageCountPolicy(pageCount: 4),
          refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
          itemBuilder: (_, item, _) => Text('item $item'),
        ),
      );
      await drain(tester, frames: 12);

      // Premise: pages 0-2 are in and page 3 is held, so the reload's depth is 3.
      check(attempts[3]).equals(1);
      check(find.text('item 3001').evaluate()).length.equals(0);

      await pullToRefresh(tester, find.text('item 1'));
      holdCompleter.complete();
      await tester.idle();
      await drain(tester, frames: 16);

      // The held page carried attempt 1, from before the reload. It is dropped, and page 3 is asked
      // again so its attempt-2 body lands on top of the reloaded chain instead.
      check(find.text('item 3001').evaluate()).length.equals(0);
      check(find.text('item 3002').evaluate()).length.equals(1);
      check(find.text('item 2').evaluate()).length.equals(1);
    });

    scenarioWidgets('a withSignal source reloads sequentially and atomically', (tester) async {
      final attempts = <int, int>{};
      final fetchPage = PageFetcher<int>.withSignal((request) async {
        final pageIndex = request.pageIndex;
        final attempt = attempts.update(pageIndex, (count) => count + 1, ifAbsent: () => 1);
        if (pageIndex == 1 && attempt == 2) throw Exception('reload boom');

        return ([pageIndex * 1000 + attempt], pageIndex >= 2 ? null : 'cursor$pageIndex');
      });

      await pumpListSmith(
        tester,
        ListSmith.async(
          fetchPage: fetchPage,
          itemIdGetter: (item) => item,
          endPolicy: const StopOnNullSignalPolicy(),
          // concurrency is ignored for a signal source. The reload is sequential regardless.
          refresh: const PullToRefresh(reload: ReloadToCurrentDepth(concurrency: null)),
          itemBuilder: (_, item, _) => Text('item $item'),
        ),
      );
      await drain(tester, frames: 12);
      check(attempts).deepEquals({0: 1, 1: 1, 2: 1});

      await pullToRefresh(tester, find.text('item 1'));

      // Sequential: it walked 0, hit the failure at 1, and never reached 2 (attempt still 1). Atomic:
      // the old values all remain (the broken chain committed nothing).
      check(attempts).deepEquals({0: 2, 1: 2, 2: 1});
      check(find.text('item 1').evaluate()).length.equals(1); // page 0 old kept
      check(find.text('item 2').evaluate()).length.equals(0); // no fresh commit
    });

    scenarioWidgets('a withHasMore source reloads its pages in parallel', (tester) async {
      final server = FakeServer(List.generate(9, (index) => index));
      final controller = await _pumpHasMoreList(tester, server);
      final holdCompleters = List.generate(3, (page) => server.hold(page, attempt: 2));

      unawaited(controller.refresh());
      await tester.idle();
      await drain(tester, frames: 4);

      check(server.attempts).deepEquals({0: 2, 1: 2, 2: 2}); // every page out before any is back
      await release(tester, holdCompleters);
    });

    scenarioWidgets('after a reload, a withHasMore list still ends where its last page said', (
      tester,
    ) async {
      final server = FakeServer(List.generate(9, (index) => index));
      final controller = await _pumpHasMoreList(tester, server);
      check(server.asked(3)).isFalse; // premise: page 2's flag ended the list

      unawaited(controller.refresh());
      await tester.idle();
      await drain(tester, frames: 12);

      check(server.attempts[2]).equals(2);
      check(server.asked(3)).isFalse;
    });
  });
}

/// [server]'s rows, 3 a page through `withHasMore`, reloading every page at once.
Future<ListSmithController<int>> _pumpHasMoreList(
  WidgetTester tester,
  FakeServer<int> server,
) async {
  final controller = ListSmithController<int>();
  await pumpListSmith(
    tester,
    ListSmith.async(
      fetchPage: server.hasMoreFetcher,
      pageSize: 3,
      itemIdGetter: (item) => item,
      refresh: const PullToRefresh(reload: ReloadToCurrentDepth(concurrency: null)),
      controller: controller,
      itemBuilder: (_, item, _) => Text('item $item'),
    ),
  );
  await drain(tester, frames: 12);

  return controller;
}
