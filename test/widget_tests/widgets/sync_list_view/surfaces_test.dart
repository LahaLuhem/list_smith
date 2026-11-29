import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/src/widgets/defaults/defaults.dart';

import '../../../support/support.dart';
import 'sync_list_view_fixtures.dart';

void main() {
  feature('ListSmith.sync surfaces', () {
    scenarioWidgets('shows all items when there is no query', (tester) async {
      await pumpSync(tester, items: const ['apple', 'banana'], searchBy: containsIgnoreCase);
      await tester.pump();

      check(find.text('apple').evaluate()).length.equals(1);
      check(find.text('banana').evaluate()).length.equals(1);
    });

    scenarioWidgets('shows the empty surface when there are no items', (tester) async {
      await pumpSync(tester, items: const <String>[], searchBy: containsIgnoreCase);
      await tester.pump();

      check(find.byType(NeutralEmptyIndicator).evaluate()).length.equals(1);
    });

    scenarioWidgets('filters to the matches when a query is set', (tester) async {
      await pumpSync(
        tester,
        items: const ['apple', 'banana'],
        searchBy: containsIgnoreCase,
        query: 'app',
      );
      await tester.pump();

      check(find.text('apple').evaluate()).length.equals(1);
      check(find.text('banana').evaluate()).length.equals(0);
    });

    scenarioOutlineWidgets<({String firstQuery, String? nextQuery})>(
      'a query shorter than minSearchLength shows every item',
      examples: const {
        'as the 1st query': (firstQuery: 'ap', nextQuery: null),
        'typed after': (firstQuery: '', nextQuery: 'ap'),
      },
      outline: (tester, example) async {
        await pumpSync(
          tester,
          items: const ['apple', 'banana'],
          searchBy: containsIgnoreCase,
          query: example.firstQuery,
          minSearchLength: 3,
        );
        final nextQuery = example.nextQuery;
        if (nextQuery != null) {
          await pumpSync(
            tester,
            items: const ['apple', 'banana'],
            searchBy: containsIgnoreCase,
            query: nextQuery,
            minSearchLength: 3,
          );
        }
        await settle(tester);

        check(find.text('banana').evaluate()).length.equals(1);
      },
    );

    scenarioWidgets('shows the no-results surface when a query matches nothing', (tester) async {
      await pumpSync(
        tester,
        items: const ['apple', 'banana'],
        searchBy: containsIgnoreCase,
        query: 'xyz',
      );
      await tester.pump();

      check(find.byType(NeutralNoResultsIndicator).evaluate()).length.equals(1);
    });
  });
}
