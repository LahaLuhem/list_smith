import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';
import 'package:list_smith/src/data/search/search.dart';
import 'package:list_smith/src/widgets/defaults/defaults.dart';

import '../../../../support/support.dart';

void main() {
  feature('ListSmith.async search', () {
    scenarioWidgets('an empty query shows the normal list even with a search fetcher', (
      tester,
    ) async {
      await _pumpAsyncSearch(
        tester,
        fetchPage: PageFetcher(
          (request) async => request.pageIndex == 0 ? const [1, 2, 3] : const <int>[],
        ),
        searchFetchPage: SearchPageFetcher((_) async => const [99]),
        query: '',
      );
      await settle(tester);

      check(find.text('item 1').evaluate()).length.equals(1);
      check(find.text('item 99').evaluate()).length.equals(0);
    });

    scenarioWidgets('a non-empty query shows the search results', (tester) async {
      await _pumpAsyncSearch(
        tester,
        fetchPage: PageFetcher((_) async => const [1, 2, 3]),
        searchFetchPage: SearchPageFetcher(
          (request) async => request.pageIndex == 0 ? [request.query.length * 10] : const <int>[],
        ),
        query: 'ab',
      );
      await settle(tester);

      check(find.text('item 20').evaluate()).length.equals(1);
      check(find.text('item 1').evaluate()).length.equals(0);
    });

    scenarioOutlineWidgets<({Search<int> search, String builtQuery, String? typedQuery})>(
      "a query shorter than the search's minSearchLength leaves the feed as it is",
      examples: {
        'built into a LocalSearch': (
          search: const LocalSearch(searchBy: _containsQuery, minSearchLength: 3),
          builtQuery: '12',
          typedQuery: null,
        ),
        'typed into an AsyncSearch': (
          search: AsyncSearch(
            fetchPage: SearchPageFetcher((_) async => const [99]),
            minSearchLength: 3,
          ),
          builtQuery: '',
          typedQuery: '12',
        ),
      },
      outline: (tester, example) async {
        await _pumpSearch(tester, example.search, query: example.builtQuery);
        await drain(tester);
        final typedQuery = example.typedQuery;
        if (typedQuery != null) {
          await _pumpSearch(tester, example.search, query: typedQuery);
          await settle(tester, debounce: example.search.searchDebounce);
        }

        check(find.textContaining('item ').evaluate()).length.equals(3);
      },
    );

    scenarioOutlineWidgets<({Search<int> search, bool isCommittedAtOnce})>(
      "a typed query commits once the search's searchDebounce passes, by default at once only on a "
      'LocalSearch',
      examples: {
        'an AsyncSearch by default': (
          search: AsyncSearch(fetchPage: SearchPageFetcher((_) async => const <int>[])),
          isCommittedAtOnce: false,
        ),
        'a LocalSearch by default': (
          search: const LocalSearch(searchBy: _containsQuery),
          isCommittedAtOnce: true,
        ),
        'a LocalSearch set to wait': (
          search: const LocalSearch(
            searchBy: _containsQuery,
            searchDebounce: Duration(milliseconds: 50),
          ),
          isCommittedAtOnce: false,
        ),
      },
      outline: (tester, example) async {
        final observer = RecordingListSmithObserver();
        await _pumpSearch(tester, example.search, observer: observer);
        await drain(tester);

        await _pumpSearch(tester, example.search, query: '1', observer: observer);
        await tester.pump(Duration.zero);
        check(observer.events.contains('queryCommitted(1)')).equals(example.isCommittedAtOnce);

        await tester.pump(example.search.searchDebounce);
        check(observer.events.contains('queryCommitted(1)')).isTrue;
      },
    );

    scenarioWidgets('a search that matches nothing shows the no-results surface', (tester) async {
      await _pumpAsyncSearch(
        tester,
        fetchPage: PageFetcher((_) async => const [1, 2, 3]),
        searchFetchPage: SearchPageFetcher((_) async => const <int>[]),
        query: 'zzz',
      );
      await settle(tester);

      check(find.byType(NeutralNoResultsIndicator).evaluate()).length.equals(1);
    });

    scenarioWidgets('KeepCachePolicy restores the normal list on clearing, without refetching', (
      tester,
    ) async {
      var normalFetches = 0;
      final fetchPage = PageFetcher<int>((request) async {
        normalFetches++;

        return request.pageIndex == 0 ? const [1, 2, 3] : const <int>[];
      });

      final searchFetchPage = SearchPageFetcher<int>(
        (request) async => request.pageIndex == 0 ? const [99] : const <int>[],
      );

      await _pumpAsyncSearch(
        tester,
        fetchPage: fetchPage,
        searchFetchPage: searchFetchPage,
        query: '',
        cachePolicy: const KeepCachePolicy(),
      );
      await settle(tester);
      check(find.text('item 1').evaluate()).length.equals(1);
      final fetchesAfterNormal = normalFetches;

      await _pumpAsyncSearch(
        tester,
        fetchPage: fetchPage,
        searchFetchPage: searchFetchPage,
        query: 'x',
        cachePolicy: const KeepCachePolicy(),
      );
      await settle(tester);
      check(find.text('item 99').evaluate()).length.equals(1);

      await _pumpAsyncSearch(
        tester,
        fetchPage: fetchPage,
        searchFetchPage: searchFetchPage,
        query: '',
        cachePolicy: const KeepCachePolicy(),
      );
      await settle(tester);
      check(find.text('item 1').evaluate()).length.equals(1);
      check(normalFetches).equals(fetchesAfterNormal);
    });

    scenarioWidgets('ReplaceCachePolicy refetches the normal list on clearing', (tester) async {
      var normalFetches = 0;
      final fetchPage = PageFetcher<int>((request) async {
        normalFetches++;

        return request.pageIndex == 0 ? const [1, 2, 3] : const <int>[];
      });

      final searchFetchPage = SearchPageFetcher<int>(
        (request) async => request.pageIndex == 0 ? const [99] : const <int>[],
      );

      await _pumpAsyncSearch(
        tester,
        fetchPage: fetchPage,
        searchFetchPage: searchFetchPage,
        query: '',
      );
      await settle(tester);
      final fetchesAfterNormal = normalFetches;

      await _pumpAsyncSearch(
        tester,
        fetchPage: fetchPage,
        searchFetchPage: searchFetchPage,
        query: 'x',
      );
      await settle(tester);
      check(find.text('item 99').evaluate()).length.equals(1);

      await _pumpAsyncSearch(
        tester,
        fetchPage: fetchPage,
        searchFetchPage: searchFetchPage,
        query: '',
      );
      await settle(tester);
      check(find.text('item 1').evaluate()).length.equals(1);
      check(normalFetches).isGreaterThan(fetchesAfterNormal);
    });

    scenarioWidgets('taking search away under KeepCachePolicy lands back on the kept feed', (
      tester,
    ) async {
      var feedFetches = 0;
      Widget build({required Search<int> search, required String query}) => ListSmith.async(
        fetchPage: PageFetcher((request) async {
          if (request.pageIndex == 0) feedFetches++;

          return request.pageIndex == 0 ? const [1, 2, 3] : const <int>[];
        }),
        itemIdGetter: (item) => item,
        search: search,
        query: query,
        itemBuilder: (_, item, _) => Text('item $item'),
      );
      final keepingSearch = AsyncSearch<int>(
        fetchPage: SearchPageFetcher((_) async => const [99]),
        cachePolicy: const KeepCachePolicy(),
        searchDebounce: const Duration(milliseconds: 20),
      );

      await pumpListSmith(tester, build(search: keepingSearch, query: ''));
      await settle(tester);
      await pumpListSmith(tester, build(search: keepingSearch, query: 'ab'));
      await settle(tester);
      // Premise: searching, with the feed loaded once and kept.
      check(find.text('item 99').evaluate()).length.equals(1);
      check(feedFetches).equals(1);

      await pumpListSmith(tester, build(search: const NoSearch(), query: ''));
      await settle(tester);

      check(find.text('item 1').evaluate()).length.equals(1);
      check(feedFetches).equals(1);
    });

    scenarioWidgets('until taking search away lands, results never page on through the feed', (
      tester,
    ) async {
      final feedPageIndexes = <int>[];
      final firstResultsCompleter = Completer<List<int>>();
      Widget build({required Search<int> search, required String query}) => ListSmith.async(
        fetchPage: PageFetcher((request) async {
          feedPageIndexes.add(request.pageIndex);

          return request.pageIndex == 0 ? const [1, 2, 3] : const <int>[];
        }),
        itemIdGetter: (item) => item,
        pageSize: 3,
        search: search,
        query: query,
        itemBuilder: (_, item, _) => Text('item $item'),
      );
      final search = AsyncSearch<int>(
        fetchPage: SearchPageFetcher(
          (request) => request.pageIndex == 0
              ? firstResultsCompleter.future
              : Future.syncValue(const <int>[]),
        ),
      );
      await pumpListSmith(tester, build(search: search, query: 'ab'));
      await drain(tester);

      firstResultsCompleter.complete(const [97, 98, 99]);
      // The full page lands in the frame that takes search away, so its last row asks for page 1.
      await pumpListSmith(tester, build(search: const NoSearch(), query: ''));
      await tester.pump(Duration.zero);
      await drain(tester);

      check(feedPageIndexes).first.equals(0);
    });
  });
}

Future<void> _pumpAsyncSearch(
  WidgetTester tester, {
  required PageFetcher<int> fetchPage,
  required SearchPageFetcher<int> searchFetchPage,
  required String query,
  SearchCachePolicy cachePolicy = const ReplaceCachePolicy(),
}) => pumpListSmith(
  tester,
  ListSmith.async(
    fetchPage: fetchPage,
    itemIdGetter: (item) => item,
    search: AsyncSearch(
      fetchPage: searchFetchPage,
      cachePolicy: cachePolicy,
      searchDebounce: const Duration(milliseconds: 20),
    ),
    query: query,
    itemBuilder: (_, item, _) => Text('item $item'),
  ),
);

/// A `.async` list of `item 1` to `item 3`, searched by [search] for [query].
Future<void> _pumpSearch(
  WidgetTester tester,
  Search<int> search, {
  String query = '',
  ListSmithObserver? observer,
}) => pumpListSmith(
  tester,
  ListSmith.async(
    fetchPage: PageFetcher(
      (request) async => request.pageIndex == 0 ? const [1, 2, 3] : const <int>[],
    ),
    itemIdGetter: (item) => item,
    search: search,
    query: query,
    observer: observer,
    itemBuilder: (_, item, _) => Text('item $item'),
  ),
);

bool _containsQuery(int item, String query) => '$item'.contains(query);
