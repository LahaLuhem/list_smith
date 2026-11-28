// Test-local fixtures share the file with the scenarios that use them.
// ignore_for_file: prefer-match-file-name

import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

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
        await _pumpOrder(tester, api, query: example.builtQuery);
        await drain(tester);
        for (final query in example.typedQueries) {
          await _pumpOrder(tester, api, query: query);
          await settle(tester);
        }

        check(_shownTexts()).deepEquals(example.lines.map(_textOf));
        check(api.readCount).equals(1);
      },
    );

    scenarioWidgets('a query nothing matches shows the no-results surface', (tester) async {
      final api = _OrderApi();
      await _pumpOrder(tester, api);
      await drain(tester);

      await _pumpOrder(tester, api, query: 'rivet');
      await settle(tester);

      check(find.text('no results for rivet').evaluate()).length.equals(1);
    });

    scenarioWidgets('a new line that matches joins the lines shown', (tester) async {
      final controller = ListSmithController<_Line>();
      await _pumpOrder(tester, _OrderApi(), query: 'bolt', controller: controller);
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
      await _pumpOrder(tester, _OrderApi(), query: 'bolt', controller: controller);
      await drain(tester);

      controller.upsert((id: 1, name: 'nut M5'));
      await drain(tester);

      check(_shownTexts()).deepEquals([_textOf(_boltLines.last)]);
    });

    scenarioWidgets("a pull's fresh lines are matched too", (tester) async {
      final api = _OrderApi();
      await _pumpOrder(tester, api, query: 'bolt');
      await drain(tester);
      const renamedLine = (id: 2, name: 'bolt M8 zinc');
      api.lines[1] = renamedLine;

      await pullToRefresh(tester, find.text(_textOf(_boltLines.first)));

      check(_shownTexts()).deepEquals([_boltLines.first, renamedLine].map(_textOf));
    });

    scenarioWidgets('an edit lands where the order puts it among the lines shown', (tester) async {
      final controller = ListSmithController<_Line>();
      await _pumpOrder(
        tester,
        _OrderApi(),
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

      await _pumpOrder(tester, api, query: 'bolt');
      await drain(tester);
      await _pumpOrder(tester, api, query: 'bolt', searchBy: countingSearchBy);
      await drain(tester);
      final rebuildCallCount = searchByCallCount;
      await _pumpOrder(tester, api, query: 'nut', searchBy: countingSearchBy);
      await settle(tester);

      check(rebuildCallCount).equals(0);
      check(searchByCallCount).isGreaterThan(0);
    });
  });
}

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

/// The order's lines, searched locally for [query]. Pumping again with another query types it.
Future<void> _pumpOrder(
  WidgetTester tester,
  _OrderApi api, {
  String query = '',
  SyncSearchPredicate<_Line> searchBy = _nameContains,
  ItemOrder<_Line> order = const UnknownOrder(),
  ListSmithController<_Line>? controller,
}) => pumpListSmith(
  tester,
  ListSmith<_Line>.async(
    fetchPage: api.fetchPage,
    itemIdGetter: (line) => line.id,
    search: LocalSearch(searchBy: searchBy),
    query: query,
    searchDebounce: const Duration(milliseconds: 20),
    order: order,
    controller: controller,
    noResultsBuilder: (_, query) => Text('no results for $query'),
    itemBuilder: (_, line, _) => Text(_textOf(line)),
  ),
);
