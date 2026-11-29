import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../../../support/support.dart';
import 'list_smith_controller_fixtures.dart';

void main() {
  feature('ListSmithController verbs', () {
    scenarioWidgets('refresh() reloads the list without a pull', (tester) async {
      final fetcher = valuedFetcher();
      final controller = ListSmithController();

      await pumpList(tester, fetchPage: fetcher.fetchPage, controller: controller);
      await drain(tester);
      check(fetcher.attempts).deepEquals({0: 1});

      await controller.refresh();
      await drain(tester);

      // Page 0 was fetched again, and the list now shows its fresh stamp.
      check(fetcher.attempts).deepEquals({0: 2});
      check(find.text('item 2').evaluate()).length.equals(1);
      check(find.text('item 1').evaluate()).length.equals(0);
    });

    scenarioWidgets('refresh() runs the configured reload, so it keeps depth', (tester) async {
      final fetcher = valuedFetcher();
      final controller = ListSmithController();

      await pumpList(
        tester,
        fetchPage: fetcher.fetchPage,
        controller: controller,
        pageCount: 3,
        refresh: const PullToRefresh(reload: ReloadToCurrentDepth(concurrency: null)),
      );
      await drain(tester, frames: 12);
      check(fetcher.attempts).deepEquals({0: 1, 1: 1, 2: 1});

      await controller.refresh();
      await drain(tester);

      // Every loaded page was refetched, not just the 1st: this is the pull's own path.
      check(fetcher.attempts).deepEquals({0: 2, 1: 2, 2: 2});
    });

    scenarioWidgets('refresh() works on a list with no pull gesture', (tester) async {
      final fetcher = valuedFetcher();
      final controller = ListSmithController();

      await pumpList(
        tester,
        fetchPage: fetcher.fetchPage,
        controller: controller,
        refresh: const NoRefresh(),
      );
      await drain(tester);

      await controller.refresh();
      await drain(tester);

      check(fetcher.attempts).deepEquals({0: 2});
    });

    scenarioWidgets('refresh() while searching reloads the search, not the normal list', (
      tester,
    ) async {
      final normal = valuedFetcher();
      final searchAttempts = <int, int>{};
      final controller = ListSmithController();
      final search = AsyncSearch<int>(
        fetchPage: SearchPageFetcher((request) async {
          searchAttempts[request.pageIndex] = (searchAttempts[request.pageIndex] ?? 0) + 1;

          return [request.pageIndex];
        }),
        searchDebounce: const Duration(milliseconds: 20),
      );

      await pumpList(tester, fetchPage: normal.fetchPage, controller: controller, search: search);
      await drain(tester);
      check(normal.attempts).deepEquals({0: 1});

      await pumpList(
        tester,
        fetchPage: normal.fetchPage,
        controller: controller,
        search: search,
        query: 'ab',
      );
      await settle(tester);
      check(searchAttempts).deepEquals({0: 1});

      await controller.refresh();
      await drain(tester);

      // The search stream reloaded. The normal fetcher was left alone.
      check(searchAttempts).deepEquals({0: 2});
      check(normal.attempts).deepEquals({0: 1});
    });

    scenarioWidgets('search() with no query asserts', (tester) async {
      final controller = ListSmithController();
      await pumpList(
        tester,
        fetchPage: valuedFetcher().fetchPage,
        controller: controller,
        search: AsyncSearch(
          fetchPage: pagedSearchFetcher(const [
            [1],
          ]),
        ),
      );
      await drain(tester);

      check(() => controller.search('  ')).throws<AssertionError>();
    });

    scenarioOutlineWidgets(
      'invalidate() re-reads every loaded page in place, whatever the pull does',
      examples: const {
        'no pull gesture': NoRefresh(),
        'pull resets to the first page': PullToRefresh(),
        'pull keeps depth': PullToRefresh(reload: ReloadToCurrentDepth(concurrency: null)),
      },
      outline: (tester, refresh) async {
        final holdCompleter = Completer<void>();
        final fetcher = heldFetcher(holdCompleter, holdAttempt: 2);
        final controller = ListSmithController();

        await pumpList(
          tester,
          fetchPage: fetcher.fetchPage,
          controller: controller,
          pageCount: 3,
          refresh: refresh,
        );
        await drain(tester, frames: 12);

        final invalidateFuture = controller.invalidate();
        await drain(tester);
        // The old rows stay on screen until the re-read commits: nobody's place is lost.
        check(find.text('item 1').evaluate()).length.equals(1);

        holdCompleter.complete();
        await tester.idle();
        await drain(tester, frames: 12);
        await invalidateFuture;

        check(fetcher.attempts).deepEquals({0: 2, 1: 2, 2: 2});
        check(find.text('item 2002').evaluate()).length.equals(1);
      },
    );

    scenarioWidgets('reset() clears the list and starts over, under a depth-keeping pull too', (
      tester,
    ) async {
      final fetcher = valuedFetcher();
      final controller = ListSmithController();

      await pumpList(
        tester,
        fetchPage: fetcher.fetchPage,
        controller: controller,
        pageCount: 3,
        refresh: const PullToRefresh(reload: ReloadToCurrentDepth(concurrency: null)),
      );
      await drain(tester, frames: 12);

      await controller.reset();
      await tester.pump();
      // Gone at once, then paged in again from the top.
      check(find.text('item 1').evaluate()).isEmpty;
      await drain(tester, frames: 12);

      check(find.text('item 2').evaluate()).length.equals(1);
      check(find.text('item 1').evaluate()).length.equals(0);
    });
  });
}
