// Test-local fixtures share the file with the scenarios that use them.
// ignore_for_file: prefer-match-file-name

import 'dart:async';
import 'dart:math' as math;

import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';
import 'package:list_smith/src/widgets/defaults/defaults.dart';

import '../../../../support/support.dart';

typedef _Line = ({int id, String name});

void main() {
  feature('ListSmith.async searching a whole feed', () {
    scenarioOutlineWidgets<
      ({
        WholeFeedBehaviour<_Line> wholeFeedBehaviour,
        List<String> shownTexts,
        List<String> searchedQueries,
      })
    >(
      'on a whole feed, FetchResults asks the server and FilterLoaded filters the rows held',
      examples: const {
        'FetchResults': (
          wholeFeedBehaviour: FetchResults(),
          shownTexts: ['line 99 bolt from the server'],
          searchedQueries: ['bolt'],
        ),
        'FilterLoaded': (
          wholeFeedBehaviour: _filterLoaded,
          shownTexts: ['line 1 bolt 1', 'line 4 bolt 4'],
          searchedQueries: [],
        ),
      },
      outline: (tester, example) async {
        final api = _CatalogApi(5);
        await _pumpCatalog(tester, api, wholeFeedBehaviour: example.wholeFeedBehaviour);
        await drain(tester);

        await _pumpCatalog(
          tester,
          api,
          query: 'bolt',
          wholeFeedBehaviour: example.wholeFeedBehaviour,
        );
        await settle(tester);

        check(_shownTexts()).deepEquals(example.shownTexts);
        check(api.searchedQueries).deepEquals(example.searchedQueries);
      },
    );

    scenarioWidgets(
      'a feed read whole in one request is filtered before a scroll reaches its end',
      (tester) async {
        // 30 rows of 100 px on 1 page, so no row near its end is built.
        final api = _CatalogApi(30);
        await _pumpCatalog(tester, api, pageSize: 50);
        await drain(tester);

        await _pumpCatalog(tester, api, query: 'bolt', pageSize: 50);
        await settle(tester);

        check(api.searchedQueries).isEmpty;
        check(_shownTexts().first).equals('line 1 bolt 1');
      },
    );

    scenarioWidgets('a feed not yet whole sends the query to the server', (tester) async {
      final api = _CatalogApi(30);
      await _pumpCatalog(tester, api);
      await drain(tester);

      await _pumpCatalog(tester, api, query: 'bolt');
      await settle(tester);

      check(api.searchedQueries).deepEquals(['bolt']);
      check(_shownTexts()).deepEquals([_textOf(_serverLine)]);
    });

    scenarioWidgets('a query from code with its own fetcher asks it, even on a whole feed', (
      tester,
    ) async {
      final api = _CatalogApi(5);
      final controller = ListSmithController<_Line>();
      await _pumpCatalog(tester, api, controller: controller);
      await drain(tester);

      unawaited(controller.search('bolt', fetchPage: api.lookupPage));
      await settle(tester);

      check(api.lookedUpQueries).deepEquals(['bolt']);
      check(_shownTexts()).deepEquals([_textOf(_lookedUpLine)]);
    });

    scenarioWidgets('a whole feed parked by KeepCachePolicy is filtered once results give way', (
      tester,
    ) async {
      final api = _CatalogApi(5);
      final controller = ListSmithController<_Line>();
      await _pumpCatalog(tester, api, cachePolicy: const KeepCachePolicy(), controller: controller);
      await drain(tester);
      unawaited(controller.search('code 7', fetchPage: api.lookupPage));
      await settle(tester);
      check(_shownTexts()).deepEquals([_textOf(_lookedUpLine)]); // premise: results show

      await _pumpCatalog(
        tester,
        api,
        query: 'bolt',
        cachePolicy: const KeepCachePolicy(),
        controller: controller,
      );
      await settle(tester);

      check(_shownTexts()).deepEquals(['line 1 bolt 1', 'line 4 bolt 4']);
      check(api.searchedQueries).isEmpty;
    });

    scenarioWidgets('a new wholeFeedBehaviour applies at the next commit', (tester) async {
      final api = _CatalogApi(5);
      await _pumpCatalog(tester, api);
      await drain(tester);
      await _pumpCatalog(tester, api, query: 'bolt');
      await settle(tester);

      await _pumpCatalog(tester, api, query: 'bolt', wholeFeedBehaviour: const FetchResults());
      await settle(tester);
      final shownTextsBeforeCommit = _shownTexts();
      await _pumpCatalog(tester, api, query: 'bolt 4', wholeFeedBehaviour: const FetchResults());
      await settle(tester);

      check(shownTextsBeforeCommit).deepEquals(['line 1 bolt 1', 'line 4 bolt 4']);
      check(api.searchedQueries).deepEquals(['bolt 4']);
    });

    scenarioWidgets('after reset(), the filter pages on instead of ending at page 1', (
      tester,
    ) async {
      final api = _CatalogApi(45);
      final controller = ListSmithController<_Line>();
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      await _pumpCatalog(tester, api, controller: controller, scrollController: scrollController);
      await drain(tester);
      await scrollToEnd(tester, scrollController);
      await _pumpCatalog(
        tester,
        api,
        query: 'bolt',
        controller: controller,
        scrollController: scrollController,
      );
      await settle(tester);

      unawaited(controller.reset());
      await drain(tester, frames: 10);

      // Page 1's 1st bolt, after page 0's 7.
      check(find.text('line 22 bolt 22', skipOffstage: false).evaluate()).length.equals(1);
      check(find.byType(NeutralNoMoreItemsIndicator, skipOffstage: false).evaluate()).isEmpty;
    });
  });
}

const _filterLoaded = FilterLoaded<_Line>(searchBy: _nameContains);

const _serverLine = (id: 99, name: 'bolt from the server');

const _lookedUpLine = (id: 77, name: 'bolt looked up');

bool _nameContains(_Line line, String query) => line.name.contains(query);

String _textOf(_Line line) => 'line ${line.id} ${line.name}';

/// Each row's text, top to bottom.
List<String> _shownTexts() => find
    .textContaining(RegExp('^line '))
    .evaluate()
    .map((element) => (element.widget as Text).data!)
    .toList(growable: false);

/// A catalogue of [lineCount] lines, every 3rd a bolt, read a page at a time. Its search and a lookup
/// each answer a line of their own and record the queries they get.
final class _CatalogApi(final int lineCount) {
  final searchedQueries = <String>[];
  final lookedUpQueries = <String>[];

  PageFetcher<_Line> get fetchPage => PageFetcher.withHasMore((request) async {
    final firstId = request.pageIndex * request.pageSize + 1;
    final lastId = math.min(firstId + request.pageSize - 1, lineCount);

    return (
      [
        for (var id = firstId; id <= lastId; id++)
          (id: id, name: id % 3 == 1 ? 'bolt $id' : 'nut $id'),
      ],
      hasMore: lastId < lineCount,
    );
  });

  SearchPageFetcher<_Line> get searchPage => SearchPageFetcher.withHasMore((request) async {
    searchedQueries.add(request.query);

    return (const [_serverLine], hasMore: false);
  });

  SearchPageFetcher<_Line> get lookupPage => SearchPageFetcher.withHasMore((request) async {
    lookedUpQueries.add(request.query);

    return (const [_lookedUpLine], hasMore: false);
  });
}

/// Lines from [api] in 100 px rows under an [AsyncSearch]. Pumping again with another query types it.
Future<void> _pumpCatalog(
  WidgetTester tester,
  _CatalogApi api, {
  String query = '',
  WholeFeedBehaviour<_Line> wholeFeedBehaviour = _filterLoaded,
  SearchCachePolicy cachePolicy = const ReplaceCachePolicy(),
  int pageSize = 20,
  ListSmithController<_Line>? controller,
  ScrollController? scrollController,
}) => pumpListSmith(
  tester,
  ListSmith<_Line>.async(
    fetchPage: api.fetchPage,
    pageSize: pageSize,
    itemIdGetter: (line) => line.id,
    search: AsyncSearch(
      fetchPage: api.searchPage,
      cachePolicy: cachePolicy,
      searchDebounce: .zero,
      wholeFeedBehaviour: wholeFeedBehaviour,
    ),
    query: query,
    controller: controller,
    scroll: ListScrollConfig(controller: scrollController),
    itemBuilder: (_, line, _) => SizedBox(height: 100, child: Text(_textOf(line))),
  ),
);
