// Test-local fixtures share the file with the scenarios that use them.
// ignore_for_file: prefer-match-file-name

import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../support/support.dart';
import 'sync_list_view_fixtures.dart';

void main() {
  feature('ListSmith.sync rebuild and layout', () {
    scenarioWidgets('replacing the items list after build re-materialises and re-filters', (
      tester,
    ) async {
      await pumpSync(tester, items: const ['apple', 'banana'], searchBy: containsIgnoreCase);
      await tester.pump();
      check(find.text('apple').evaluate()).length.equals(1);

      await pumpSync(tester, items: const ['cherry', 'date'], searchBy: containsIgnoreCase);
      await tester.pump();

      check(find.text('cherry').evaluate()).length.equals(1);
      check(find.text('apple').evaluate()).length.equals(0);
    });

    scenarioOutlineWidgets<({String fromQuery, double fromOffset, String toQuery, int topItem})>(
      'a committed query starts the list from the top',
      examples: const {
        'entering a search': (fromQuery: '', fromOffset: 1000, toQuery: '3', topItem: 3),
        // 1 and 2 match 14 items each, 100 px more than the screen.
        'changing it': (fromQuery: '1', fromOffset: 100, toQuery: '2', topItem: 2),
        'clearing it': (fromQuery: '3', fromOffset: 100, toQuery: '', topItem: 0),
      },
      outline: (tester, example) async {
        final queryNotifier = ValueNotifier(example.fromQuery);
        await _pumpSearch(tester, queryNotifier);
        tester.state<ScrollableState>(listScrollableFinder).position.jumpTo(example.fromOffset);
        await tester.pump();

        await commitQuery(tester, queryNotifier, example.toQuery);

        check(topOf(tester, example.topItem)).equals(0);
      },
    );

    scenarioWidgets('a committed query that changes nothing keeps the place', (tester) async {
      final queryNotifier = ValueNotifier('');
      await _pumpSearch(tester, queryNotifier, minSearchLength: 2);
      tester.state<ScrollableState>(listScrollableFinder).position.jumpTo(1000);
      await tester.pump();

      // Shorter than minSearchLength, so it counts as no search, like the empty query before it.
      await commitQuery(tester, queryNotifier, '3');

      check(topOf(tester, 20)).equals(0);
    });

    scenarioOutlineWidgets<void Function(List<_Task> tasks)>(
      'the same list coming back edited is an error',
      examples: {
        'an item added': (tasks) => tasks.insert(0, const _Task(100)),
        // The row would keep showing the old item, since == can't tell the 2 apart.
        'an item swapped for one equal by ==': (tasks) => tasks[1] = const _Task(1),
      },
      outline: (tester, edit) async {
        final tasks = List.generate(5, _Task.new);
        late StateSetter setTasks;
        await pumpListSmith(
          tester,
          StatefulBuilder(
            builder: (_, setState) {
              setTasks = setState;

              return ListSmith<_Task>.sync(
                items: tasks,
                itemIdGetter: (task) => task.id,
                searchBy: (_, _) => true,
                itemBuilder: (_, task, _) => Text('task ${task.id}'),
              );
            },
          ),
        );

        setTasks(() => edit(tasks));
        await tester.pump();

        check(tester.takeException()).isA<AssertionError>();
      },
    );

    scenarioWidgets('rows are built as far past the screen as the cache extent reaches', (
      tester,
    ) async {
      await pumpListSmith(
        tester,
        ListSmith.sync(
          items: List.generate(100, (index) => 'row $index'),
          itemIdGetter: (item) => item,
          searchBy: containsIgnoreCase,
          scroll: const ListScrollConfig(cacheExtent: 1000),
          itemBuilder: (_, item, _) => SizedBox(height: 50, child: Text(item)),
        ),
      );
      await tester.pump();

      // Past what the default cache extent builds.
      check(find.text('row 30', skipOffstage: false).evaluate()).length.equals(1);
    });

    scenarioWidgets('a separator builder renders the separated list', (tester) async {
      await pumpSync(
        tester,
        items: const ['apple', 'banana'],
        searchBy: containsIgnoreCase,
        separatorBuilder: (_, _) => const Text('sep'),
      );
      await tester.pump();

      check(find.text('apple').evaluate()).length.equals(1);
      // 2 items yield one separator.
      check(find.text('sep').evaluate()).length.equals(1);
    });
  });
}

/// A `.sync` list of `item 0` to `item 49` in 50 px rows, searched by [queryNotifier].
Future<void> _pumpSearch(
  WidgetTester tester,
  ValueNotifier<String> queryNotifier, {
  int minSearchLength = 0,
}) {
  final items = List.generate(50, (item) => item);

  return pumpListSmith(
    tester,
    ValueListenableBuilder(
      valueListenable: queryNotifier,
      builder: (_, query, _) => ListSmith<int>.sync(
        items: items,
        itemIdGetter: (item) => item,
        searchBy: (item, query) => '$item'.contains(query),
        query: query,
        minSearchLength: minSearchLength,
        itemBuilder: (_, item, _) => SizedBox(height: 50, child: Text('item $item')),
      ),
    ),
  );
}

/// An item whose `==` compares only ids, as many app models do.
@immutable
final class const _Task(final int id) {
  @override
  bool operator ==(Object other) => other is _Task && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
