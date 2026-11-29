// Test-local fixtures share the file with the scenarios that use them.
// ignore_for_file: prefer-match-file-name

import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';
import 'package:list_smith/src/widgets/defaults/defaults.dart';

import '../../../support/support.dart';

typedef _Line = ({int id, String name});

const _boltLines = <_Line>[(id: 1, name: 'bolt M6'), (id: 2, name: 'bolt M8')];

const _nutLines = <_Line>[(id: 3, name: 'nut M6'), (id: 4, name: 'nut M8')];

const _seedLines = <_Line>[
  ..._boltLines,
  ..._nutLines,
  (id: 5, name: 'washer M6'),
  (id: 6, name: 'washer M8'),
];

void main() {
  feature('ListSmith.async local search', () {
    scenarioOutlineWidgets<({String builtQuery, List<String> typedQueries, List<_Line> lines})>(
      'a query shows the lines it matches, from the one read of the order',
      examples: const {
        'a list built with a query': (builtQuery: 'bolt', typedQueries: [], lines: _boltLines),
        'typing': (builtQuery: '', typedQueries: ['bolt'], lines: _boltLines),
        'clearing': (builtQuery: '', typedQueries: ['bolt', ''], lines: _seedLines),
      },
      outline: (tester, example) async {
        final api = _OrderApi();
        await _pumpOrder(tester, api.fetchPage, query: example.builtQuery);
        await drain(tester);
        for (final query in example.typedQueries) {
          await _pumpOrder(tester, api.fetchPage, query: query);
          await settle(tester);
        }

        check(_shownTexts()).deepEquals(example.lines.map(_textOf));
        check(api.readCount).equals(1);
      },
    );

    scenarioWidgets('a query nothing matches shows the no-results surface', (tester) async {
      final api = _OrderApi();
      await _pumpOrder(tester, api.fetchPage);
      await drain(tester);

      await _pumpOrder(tester, api.fetchPage, query: 'rivet');
      await settle(tester);

      check(find.text('no results for rivet').evaluate()).length.equals(1);
    });

    scenarioWidgets('a query nothing loaded matches shows no results, asking for no page', (
      tester,
    ) async {
      final api = _PagedApi();
      await _pumpOrder(tester, api.fetchPage);
      await drain(tester);

      await _pumpOrder(tester, api.fetchPage, query: 'late');
      await settle(tester);

      check(find.text('no results for late').evaluate()).length.equals(1);
      check(api.requestedPageIndexes).deepEquals([0]);
    });

    scenarioWidgets('a query few loaded lines match ends at them, asking for no page', (
      tester,
    ) async {
      final api = _PagedApi();
      await _pumpOrder(tester, api.fetchPage);
      await drain(tester);

      // Lines 2 and 20 match here, and 21 to 29 on page 1.
      await _pumpOrder(tester, api.fetchPage, query: 'part 2');
      await settle(tester);

      check(find.byType(NeutralNoMoreItemsIndicator).evaluate()).length.equals(1);
      check(api.requestedPageIndexes).deepEquals([0]);
    });

    scenarioWidgets('clearing the query lets the list load pages again', (tester) async {
      final api = _PagedApi();
      await _pumpOrder(tester, api.fetchPage);
      await drain(tester);
      await _pumpOrder(tester, api.fetchPage, query: 'late');
      await settle(tester);

      await _pumpOrder(tester, api.fetchPage);
      await settle(tester);
      await tester.scrollUntilVisible(
        find.text('line 21 part 21'),
        300,
        scrollable: listScrollableFinder,
      );

      check(find.text('line 21 part 21').evaluate()).length.equals(1);
    });

    scenarioWidgets('with shouldLoadMore, a filter loads pages until its lines show', (
      tester,
    ) async {
      final api = _PagedApi();
      const loadingMoreSearch = LocalSearch<_Line>(searchBy: _nameContains, shouldLoadMore: true);
      await _pumpOrder(tester, api.fetchPage, search: loadingMoreSearch);
      await drain(tester);
      // Premise: the rows fill the screen, so no row near the end asked for page 1.
      check(api.requestedPageIndexes).deepEquals([0]);

      await _pumpOrder(tester, api.fetchPage, query: 'late', search: loadingMoreSearch);
      await settle(tester);

      check(find.text('line 41 part 41 late').evaluate()).length.equals(1);
    });

    scenarioWidgets('a new line that matches joins the lines shown', (tester) async {
      final controller = ListSmithController<_Line>();
      await _pumpOrder(tester, _OrderApi().fetchPage, query: 'bolt', controller: controller);
      await drain(tester);
      const newLine = (id: 7, name: 'bolt M10');

      controller.upsert(newLine);
      await drain(tester);

      check(_shownTexts()).unorderedEquals([..._boltLines, newLine].map(_textOf));
    });

    scenarioWidgets('an edit is matched again, so a line edited out of the query leaves', (
      tester,
    ) async {
      final controller = ListSmithController<_Line>();
      await _pumpOrder(tester, _OrderApi().fetchPage, query: 'bolt', controller: controller);
      await drain(tester);

      controller.upsert((id: 1, name: 'nut M5'));
      await drain(tester);

      check(_shownTexts()).deepEquals([_textOf(_boltLines.last)]);
    });

    scenarioWidgets("a pull's fresh lines are matched too", (tester) async {
      final api = _OrderApi();
      await _pumpOrder(tester, api.fetchPage, query: 'bolt');
      await drain(tester);
      const renamedLine = (id: 2, name: 'bolt M8 zinc');
      api.lines[1] = renamedLine;

      await pullToRefresh(tester, find.text(_textOf(_boltLines.first)));

      check(_shownTexts()).deepEquals([_boltLines.first, renamedLine].map(_textOf));
    });

    scenarioWidgets('a pull re-reads every loaded page, so the filter keeps its lines', (
      tester,
    ) async {
      final api = _PagedApi();
      await _pumpOrder(tester, api.fetchPage);
      await drain(tester);
      await tester.scrollUntilVisible(
        find.text('line 21 part 21'),
        300,
        scrollable: listScrollableFinder,
      );
      // Lines 4 and 40, one a page.
      await _pumpOrder(tester, api.fetchPage, query: 'part 4');
      await settle(tester);
      api.requestedPageIndexes.clear();

      await pullToRefresh(tester, find.text('line 4 part 4'));

      check(_shownTexts()).deepEquals(['line 4 part 4', 'line 40 part 40']);
      check(api.requestedPageIndexes).deepEquals([0, 1]);
    });

    scenarioWidgets('an edit lands where the order puts it among the lines shown', (tester) async {
      final controller = ListSmithController<_Line>();
      await _pumpOrder(
        tester,
        _OrderApi().fetchPage,
        query: 'nut',
        order: SortedBy((a, b) => a.name.compareTo(b.name)),
        controller: controller,
      );
      await drain(tester);
      const movedLine = (id: 3, name: 'nut M9');

      controller.upsert(movedLine);
      await drain(tester);

      check(_shownTexts()).deepEquals([_nutLines.last, movedLine].map(_textOf));
    });

    scenarioWidgets('a new searchBy runs at the next commit, not on a rebuild', (tester) async {
      final api = _OrderApi();
      var searchByCallCount = 0;
      bool countingSearchBy(_Line line, String query) {
        searchByCallCount++;

        return _nameContains(line, query);
      }

      await _pumpOrder(tester, api.fetchPage, query: 'bolt');
      await drain(tester);
      await _pumpOrder(tester, api.fetchPage, query: 'bolt', searchBy: countingSearchBy);
      await drain(tester);
      final rebuildCallCount = searchByCallCount;
      await _pumpOrder(tester, api.fetchPage, query: 'nut', searchBy: countingSearchBy);
      await settle(tester);

      check(rebuildCallCount).equals(0);
      check(searchByCallCount).isGreaterThan(0);
    });
  });

  feature('ListSmith.async local search changing kind', () {
    scenarioWidgets('AsyncSearch to LocalSearch filters the feed by the same query', (
      tester,
    ) async {
      final api = _OrderApi();
      await _pumpOrder(tester, api.fetchPage, query: 'bolt', search: _serverSearch);
      await drain(tester);
      // Premise: the server's results show.
      check(_shownTexts()).deepEquals([_textOf(_serverLine)]);

      await _pumpOrder(tester, api.fetchPage, query: 'bolt');
      await settle(tester);

      check(_shownTexts()).deepEquals(_boltLines.map(_textOf));
    });

    scenarioWidgets('LocalSearch to AsyncSearch fetches results for the same query', (
      tester,
    ) async {
      final api = _OrderApi();
      await _pumpOrder(tester, api.fetchPage, query: 'bolt');
      await drain(tester);

      await _pumpOrder(tester, api.fetchPage, query: 'bolt', search: _serverSearch);
      await settle(tester);

      check(_shownTexts()).deepEquals([_textOf(_serverLine)]);
    });

    scenarioWidgets('until a kind change lands, an edit still shows filtered', (tester) async {
      final api = _OrderApi();
      final controller = ListSmithController<_Line>();
      await _pumpOrder(tester, api.fetchPage, query: 'bolt', controller: controller);
      await drain(tester);
      const editedLine = (id: 2, name: 'bolt M9');

      // The edit and the switch share a frame, and the new search's commit waits for the next tick.
      controller.upsert(editedLine);
      await _pumpOrder(
        tester,
        api.fetchPage,
        query: 'bolt',
        search: _serverSearch,
        controller: controller,
      );

      check(_shownTexts()).deepEquals([_boltLines.first, editedLine].map(_textOf));
    });
  });
}

const _serverLine = (id: 9, name: 'bolt from the server');

/// A server search answering one line, whatever the query.
final _serverSearch = AsyncSearch<_Line>(
  fetchPage: SearchPageFetcher(
    (request) async => request.pageIndex == 0 ? const [_serverLine] : const <_Line>[],
  ),
);

bool _nameContains(_Line line, String query) => line.name.contains(query);

String _textOf(_Line line) => 'line ${line.id} ${line.name}';

/// Each row's text, top to bottom.
List<String> _shownTexts() => find
    .textContaining(RegExp('^line '))
    .evaluate()
    .map((element) => (element.widget as Text).data!)
    .toList(growable: false);

/// An order's endpoint: one call answers every line, with no paging and no search.
final class _OrderApi() {
  final lines = List.of(_seedLines);
  var readCount = 0;

  PageFetcher<_Line> get fetchPage => PageFetcher.withHasMore((_) async {
    readCount++;

    return (List.of(lines), hasMore: false);
  });
}

/// A paged feed of 60 lines, 20 a page, where only the last page's lines are late.
final class _PagedApi() {
  final requestedPageIndexes = <int>[];

  PageFetcher<_Line> get fetchPage => PageFetcher.withHasMore((request) async {
    requestedPageIndexes.add(request.pageIndex);
    final firstId = request.pageIndex * request.pageSize + 1;
    final lastId = firstId + request.pageSize - 1;

    return (
      [
        for (var id = firstId; id <= lastId; id++)
          (id: id, name: id > 40 ? 'part $id late' : 'part $id'),
      ],
      hasMore: lastId < 60,
    );
  });
}

/// Lines from [fetchPage] in 100 px rows, searched locally for [query]. Pumping again with another
/// query types it.
Future<void> _pumpOrder(
  WidgetTester tester,
  PageFetcher<_Line> fetchPage, {
  String query = '',
  SyncSearchPredicate<_Line> searchBy = _nameContains,
  Search<_Line>? search,
  ItemOrder<_Line> order = const UnknownOrder(),
  ListSmithController<_Line>? controller,
}) => pumpListSmith(
  tester,
  ListSmith<_Line>.async(
    fetchPage: fetchPage,
    itemIdGetter: (line) => line.id,
    search: search ?? LocalSearch(searchBy: searchBy),
    query: query,
    order: order,
    controller: controller,
    noResultsBuilder: (_, query) => Text('no results for $query'),
    itemBuilder: (_, line, _) => SizedBox(height: 100, child: Text(_textOf(line))),
  ),
);
