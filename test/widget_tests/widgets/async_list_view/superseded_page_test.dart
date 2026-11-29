import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../support/support.dart';

void main() {
  feature('ListSmith.async pages a moved-on list drops', () {
    scenarioWidgets('a superseded search page does not leak its cursor into the new query', (
      tester,
    ) async {
      final received = <({String query, Object? cursor})>[];
      final holdCompleters = {'a:1': Completer<void>(), 'ab:0': Completer<void>()};
      final searchFetchPage = SearchPageFetcher<int>.withSignal((request) async {
        final SearchPageRequest(:query, :pageIndex, :previousSignal) = request;

        received.add((query: query, cursor: previousSignal));
        await holdCompleters['$query:$pageIndex']?.future;

        return (const [1, 2, 3], '$query:$pageIndex');
      });

      await _pumpSearch(tester, searchFetchPage: searchFetchPage, query: 'a');
      await settle(tester);

      // Premise: page 1 of 'a' is in flight, holding page 0's cursor.
      check(received).deepEquals(const [(query: 'a', cursor: null), (query: 'a', cursor: 'a:0')]);

      await _pumpSearch(tester, searchFetchPage: searchFetchPage, query: 'ab');
      await settle(tester);

      // Land the fresh page, then the superseded one, with no frame between. The stale write only does
      // damage when it arrives last, so the order is forced rather than left to timing.
      holdCompleters['ab:0']!.complete();
      holdCompleters['a:1']!.complete();
      await tester.idle();
      await drain(tester);

      check(
        received.where(
          (fetch) => fetch.cursor != null && !'${fetch.cursor}'.startsWith('${fetch.query}:'),
        ),
      ).isEmpty;
    });

    scenarioWidgets('a superseded page does not fire onPageLoaded', (tester) async {
      var calls = 0;
      final holdCompleter = Completer<void>();
      // Holds the 2nd fetch, page 1 of the pre-refresh stream, so it lands after the reload.
      final fetchPage = PageFetcher<int>((request) async {
        if (calls++ == 1) await holdCompleter.future;

        final pageIndex = request.pageIndex;

        return pageIndex < 2 ? [pageIndex * 3 + 1, pageIndex * 3 + 2] : const <int>[];
      });
      final observer = RecordingListSmithObserver();
      final controller = ListSmithController();

      await pumpListSmith(
        tester,
        ListSmith.async(
          fetchPage: fetchPage,
          itemIdGetter: (item) => item,
          controller: controller,
          observer: observer,
          itemBuilder: (_, item, _) => Text('item $item'),
        ),
      );
      await drain(tester);

      await controller.refresh();
      await drain(tester, frames: 12);

      holdCompleter.complete();
      await tester.idle();
      await drain(tester);

      // The reload's own page 1 is the only one the list kept, so the dropped one stays silent.
      check(observer.events.where((event) => event.startsWith('pageLoaded(index: 1,'))).length
          .equals(1);
    });

    scenarioWidgets('a page superseded by a depth-reload commit stays silent', (tester) async {
      final holdCompleter = Completer<void>();
      final observer = RecordingListSmithObserver();
      final controller = ListSmithController();
      var pageTwoCalls = 0;
      // Page 2 held, pages 0 and 1 already in, so reload depth is 2. Killing the held fetch frees the
      // list to ask again, hence the counter.
      final fetchPage = PageFetcher<int>((request) async {
        final pageIndex = request.pageIndex;
        if (pageIndex == 2) {
          pageTwoCalls++;
          await holdCompleter.future;
        }

        return [pageIndex * 3, pageIndex * 3 + 1, pageIndex * 3 + 2];
      });

      await pumpListSmith(
        tester,
        ListSmith.async(
          fetchPage: fetchPage,
          itemIdGetter: (item) => item,
          controller: controller,
          observer: observer,
          refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
          itemBuilder: (_, item, _) => Text('item $item'),
        ),
      );
      await drain(tester, frames: 12);

      // Premise: pages 0 and 1 are in and page 2 is in flight, so the reload's depth is 2.
      check(observer.events.where((event) => event.startsWith('pageLoaded'))).length.equals(2);

      await controller.refresh();
      await drain(tester, frames: 16);

      holdCompleter.complete();
      await tester.idle();
      await drain(tester);

      // Asked twice: once before the reload (superseded), once after. Only the 2nd announces.
      check(pageTwoCalls).equals(2);
      check(observer.events.where((event) => event.startsWith('pageLoaded(index: 2,'))).length
          .equals(1);
    });

    scenarioWidgets('a held search page does not land on the restored KeepCache list', (
      tester,
    ) async {
      final holdCompleter = Completer<List<int>>();
      final searchFetchPage = SearchPageFetcher<int>(
        (request) =>
            request.pageIndex == 0 ? holdCompleter.future : Future.syncValue(const <int>[]),
      );

      Widget build(String query) => ListSmith.async(
        fetchPage: pagedFetcher(const [
          [1, 2, 3],
        ]),
        itemIdGetter: (item) => item,
        search: AsyncSearch(
          fetchPage: searchFetchPage,
          cachePolicy: const KeepCachePolicy(),
          searchDebounce: const Duration(milliseconds: 20),
        ),
        query: query,
        refresh: const NoRefresh(),
        itemBuilder: (_, item, _) => Text('item $item'),
      );

      await pumpListSmith(tester, build(''));
      await settle(tester);
      await pumpListSmith(tester, build('q'));
      await settle(tester);
      await pumpListSmith(tester, build(''));
      await settle(tester);

      holdCompleter.complete(const [10, 11, 12]);
      await tester.idle();
      await drain(tester, frames: 16);

      // The restore cancels first, so the abandoned search page has nowhere to land. Without it, hits
      // for a deleted query show up under the feed.
      check(find.text('item 10').evaluate()).length.equals(0);
      check(find.text('item 11').evaluate()).length.equals(0);
      check(find.text('item 1').evaluate()).length.equals(1);
      check(find.text('item 3').evaluate()).length.equals(1);
    });

    scenarioWidgets('a held page does not land after a reset-to-first-page refresh', (
      tester,
    ) async {
      final holdCompleter = Completer<void>();
      final controller = ListSmithController();
      var pageTwoCalls = 0;
      final fetchPage = PageFetcher<int>((request) async {
        final pageIndex = request.pageIndex;
        if (pageIndex != 2) return [pageIndex * 1000 + 1];
        pageTwoCalls++;
        if (pageTwoCalls == 1) {
          await holdCompleter.future;

          return const [2001];
        }

        return const [2002];
      });

      await pumpListSmith(
        tester,
        ListSmith.async(
          fetchPage: fetchPage,
          itemIdGetter: (item) => item,
          controller: controller,
          endPolicy: const FixedPageCountPolicy(pageCount: 3),
          // No refresh: passed, so this runs the default PullToRefresh with its default ResetToFirstPage
          // reload, the pairing most consumers never change.
          itemBuilder: (_, item, _) => Text('item $item'),
        ),
      );
      await drain(tester, frames: 12);

      // Premise: pages 0 and 1 are in and page 2 is held.
      check(pageTwoCalls).equals(1);

      await controller.refresh();
      await drain(tester, frames: 16);

      holdCompleter.complete();
      await tester.idle();
      await drain(tester, frames: 12);

      // ResetToFirstPage throws the loaded pages away and starts again, so the page held from before
      // the refresh has nothing to attach to. Its body never shows, and page 2's fresh one does.
      check(find.text('item 2001').evaluate()).length.equals(0);
      check(find.text('item 2002').evaluate()).length.equals(1);
      check(find.text('item 1').evaluate()).length.equals(1);
    });

    scenarioWidgets('a page waiting on a read of the page before it does not land after a reset', (
      tester,
    ) async {
      final server = FakeServer(List.generate(15, (index) => index));
      final pageHoldCompleter = server.hold(2, attempt: 1);
      final rereadHoldCompleter = server.hold(1, attempt: 2);
      final firstPageHoldCompleter = server.hold(0, attempt: 2);
      final controller = ListSmithController<int>();
      await pumpListSmith(
        tester,
        ListSmith<int>.async(
          fetchPage: server.offsetLateFetcher,
          pageSize: 3,
          itemIdGetter: (item) => item,
          controller: controller,
          itemBuilder: (_, item, _) => SizedBox(height: 20, child: Text('item $item')),
        ),
      );
      await drain(tester, frames: 12);

      server.store.remove(1);
      controller.remove(1); // while page 2 is out, so once it lands the page before is read again
      await release(tester, [pageHoldCompleter]);
      check(server.attempts[1]).equals(2);
      unawaited(controller.refresh());
      await drain(tester, frames: 4);
      await release(tester, [rereadHoldCompleter]);
      await release(tester, [firstPageHoldCompleter]);
      await drain(tester, frames: 12);

      final shownItems = find
          .textContaining(RegExp('^item '))
          .evaluate()
          .map((element) => (element.widget as Text).data);
      check(shownItems).deepEquals(server.store.map((item) => 'item $item'));
    });

    scenarioWidgets('a held page does not land on top of a depth-reload commit', (tester) async {
      final holdCompleter = Completer<void>();
      final controller = ListSmithController();
      var pageTwoCalls = 0;
      // Page 2 answers differently per attempt, so stale (20, 21) and fresh (6, 7) are told apart.
      final fetchPage = PageFetcher<int>((request) async {
        final pageIndex = request.pageIndex;
        // Bounded: page 2 no longer blocks pagination, and an endless fetcher would mint the very ids
        // checked absent below.
        if (pageIndex > 2) return const <int>[];
        if (pageIndex != 2) return [pageIndex * 3, pageIndex * 3 + 1, pageIndex * 3 + 2];
        pageTwoCalls++;
        if (pageTwoCalls == 1) {
          await holdCompleter.future;

          return const [20, 21, 22];
        }

        return const [6, 7, 8];
      });

      await pumpListSmith(
        tester,
        ListSmith.async(
          fetchPage: fetchPage,
          itemIdGetter: (item) => item,
          controller: controller,
          refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
          itemBuilder: (_, item, _) => Text('item $item'),
        ),
      );
      await drain(tester, frames: 12);

      await controller.refresh();
      await drain(tester, frames: 16);

      holdCompleter.complete();
      await tester.idle();
      await drain(tester, frames: 12);

      // The commit kills the held fetch, so its pre-reload body never lands. Page 2 is asked again.
      check(find.text('item 20').evaluate()).length.equals(0);
      check(find.text('item 22').evaluate()).length.equals(0);
      check(find.text('item 6').evaluate()).length.equals(1);
      check(find.text('item 0').evaluate()).length.equals(1);
      check(find.text('item 5').evaluate()).length.equals(1);
    });

    scenarioWidgets('a search page superseded by a KeepCache restore stays silent', (tester) async {
      final holdCompleter = Completer<void>();
      final observer = RecordingListSmithObserver();
      var searchRequestCount = 0;
      final searchFetchPage = SearchPageFetcher<int>((request) async {
        searchRequestCount++;
        await holdCompleter.future;

        return const [99];
      });

      Widget build(String query) => ListSmith.async(
        fetchPage: PageFetcher(
          (request) async => [request.pageIndex * 3, request.pageIndex * 3 + 1],
        ),
        itemIdGetter: (item) => item,
        search: AsyncSearch(
          fetchPage: searchFetchPage,
          cachePolicy: const KeepCachePolicy(),
          searchDebounce: const Duration(milliseconds: 20),
        ),
        query: query,
        refresh: const NoRefresh(),
        observer: observer,
        itemBuilder: (_, item, _) => Text('item $item'),
      );

      await pumpListSmith(tester, build(''));
      await settle(tester);

      // Enter search: the normal list is snapshotted and the search's 1st page is left in flight.
      await pumpListSmith(tester, build('x'));
      await settle(tester);
      check(searchRequestCount).equals(1);

      // Leave search again, restoring the snapshot while that search page is still out there.
      await pumpListSmith(tester, build(''));
      await settle(tester);

      holdCompleter.complete();
      await tester.idle();
      await drain(tester);

      // The restore bumped the generation, so the abandoned search page announces nothing.
      check(observer.events.where((event) => event.contains('search: true'))).isEmpty;
    });
  });
}

/// Pumps a cursor-driven async search list over [searchFetchPage] for [query]. The normal fetcher is
/// never reached (the query is always non-empty), and refresh is off so only the query drives resets.
Future<void> _pumpSearch(
  WidgetTester tester, {
  required SearchPageFetcher<int> searchFetchPage,
  required String query,
}) => pumpListSmith(
  tester,
  ListSmith.async(
    fetchPage: PageFetcher.withSignal((_) async => (const [0], null)),
    itemIdGetter: (item) => item,
    search: AsyncSearch(
      fetchPage: searchFetchPage,
      searchDebounce: const Duration(milliseconds: 20),
    ),
    query: query,
    refresh: const NoRefresh(),
    itemBuilder: (_, item, _) => Text('item $item'),
  ),
);
