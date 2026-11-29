import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../../../support/support.dart';
import 'edit_transition_fixtures.dart';

void main() {
  feature('ListSmith.async edit transitions', () {
    scenarioWidgets('an upserted item grows in once, then stays put', (tester) async {
      final controller = await pumpRows(tester);

      controller.upsert(0);
      await tester.pump();
      final heights = [heightOf(0)];
      for (var frame = 0; frame < 4; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
        heights.add(heightOf(0));
      }
      controller.upsert(0); // already shown, so it changes in place
      await tester.pump();
      heights.add(heightOf(0));

      check(heights.first).equals(0);
      check(heights[1])
        ..isGreaterThan(0)
        ..isLessThan(heights[2]);
      check(heights.skip(3)).every(.it()..equals(50));
    });

    scenarioWidgets('rows a page brings in show at full size at once', (tester) async {
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      await pumpRows(
        tester,
        fetchPage: pagedFetcher([range(0, 19), range(20, 39)]),
        pageCount: 2,
        scrollConfig: ListScrollConfig(controller: scrollController),
        isDrained: false,
      );

      await tester.pump();
      await tester.pump();
      check(heightOf(0)).equals(50);
      await drain(tester, frames: 12);
      scrollController.jumpTo(1500);
      await tester.pump();
      check(heightOf(35)).equals(50);
    });

    scenarioWidgets('a new row keeps its state once its entry ends', (tester) async {
      final controller = await pumpRows(tester);

      controller.upsert(0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      check(heightOf(0)).isLessThan(50);
      await _tapShowingPart(tester, 0);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();

      check(heightOf(0)).equals(50);
      check(shownToggleRows().first).equals('on 0');
    });

    scenarioWidgets('a removed row shrinks away while the row below stays whole', (tester) async {
      final controller = await pumpRows(tester);

      controller.remove(2);
      await startExit(tester);
      await tester.pump(const Duration(milliseconds: 150));
      final leavingHeight = heightOf(2);

      check(leavingHeight)
        ..isGreaterThan(0)
        ..isLessThan(50);
      check(heightOf(3)).equals(50);
      check(_topOf(tester, 3)).equals(_topOf(tester, 2) + leavingHeight);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      check(shownToggleRows()).deepEquals(['off 1', 'off 3']);
    });

    scenarioOutlineWidgets<
      ({ListScrollConfig scrollConfig, DismissDirection dismissDirection, Offset swipeOffset})
    >(
      'a row that shrank itself goes at once, with no list exit',
      examples: {
        'down a list': (
          scrollConfig: const ListScrollConfig(),
          dismissDirection: .endToStart,
          swipeOffset: const Offset(-700, 0),
        ),
        'across a sideways list': (
          scrollConfig: const ListScrollConfig(scrollDirection: .horizontal),
          dismissDirection: .up,
          swipeOffset: const Offset(0, -500),
        ),
      },
      outline: (tester, example) async {
        final dismissed = <int>[];
        await pumpRows(
          tester,
          scrollConfig: example.scrollConfig,
          dismissDirection: example.dismissDirection,
          dismissed: dismissed,
          duration: const Duration(seconds: 1), // long, so a list exit would still be running
        );

        await tester.drag(find.text('off 2'), example.swipeOffset);
        for (var frame = 0; frame < 20 && dismissed.isEmpty; frame++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        check(dismissed).deepEquals([2]);
        await tester.pump();
        await tester.pump();

        check(tester.takeException()).isNull;
        check(find.text('off 2').evaluate()).isEmpty;
      },
    );

    scenarioWidgets('an upsert mid-exit brings the row back whole, state kept', (tester) async {
      final controller = await pumpRows(tester);
      await tester.tap(find.text('off 2'));
      await tester.pump();

      controller.remove(2);
      await startExit(tester);
      await tester.pump(const Duration(milliseconds: 150));
      check(heightOf(2)).isLessThan(50);
      controller.upsert(2);
      await tester.pump(); // a restarted ticker's 1st frame has no time in it
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      check(heightOf(2)).equals(50);
      check(shownToggleRows()).deepEquals(['off 1', 'on 2', 'off 3']);
      await tester.pump(const Duration(seconds: 1));
      check(shownToggleRows()).deepEquals(['off 1', 'on 2', 'off 3']);
    });

    scenarioWidgets('a removal mid-entry shrinks the row from where it got to, then lands', (
      tester,
    ) async {
      final controller = await pumpRows(tester);

      controller.upsert(0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      final enteredHeight = heightOf(0);
      // Premise: the entry is under way.
      check(enteredHeight)
        ..isGreaterThan(0)
        ..isLessThan(50);
      controller.remove(0);
      await tester.pump(); // a restarted ticker's 1st frame has no time in it
      await tester.pump(const Duration(milliseconds: 50));

      check(heightOf(0))
        ..isGreaterThan(0)
        ..isLessThan(enteredHeight);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      check(shownToggleRows()).deepEquals(['off 1', 'off 2', 'off 3']);
    });

    scenarioWidgets('with animations turned off, edits show at once', (tester) async {
      final controller = await pumpRows(tester, isMotionReduced: true);

      controller.upsert(0);
      await tester.pump();
      check(heightOf(0)).equals(50);
      controller.remove(2);
      await tester.pump();
      await tester.pump();

      check(shownToggleRows()).deepEquals(['off 0', 'off 1', 'off 3']);
    });

    scenarioWidgets('turning transitions off mid-exit takes the leaving row at once', (
      tester,
    ) async {
      final controller = await pumpRows(tester);

      controller.remove(2);
      await startExit(tester);
      await tester.pump(const Duration(milliseconds: 100));
      check(heightOf(2)).isLessThan(50);
      await pumpRows(tester, controller: controller, isTransitionOn: false);

      check(shownToggleRows()).deepEquals(['off 1', 'off 3']);
    });

    scenarioWidgets('a reload committing mid-exit keeps the leaving row hidden', (tester) async {
      final server = FakeServer(const [1, 2, 3]); // still has 2: the server is behind
      final controller = await pumpRows(
        tester,
        fetchPage: server.offsetEarlyFetcher,
        refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
      );
      final holdCompleter = server.hold(0, attempt: 2);

      controller.remove(2);
      await startExit(tester);
      await tester.pump(const Duration(milliseconds: 100));
      unawaited(controller.refresh());
      await tester.pump();
      await release(tester, [holdCompleter]);
      check(server.attempts[0]).equals(2); // the re-read committed while row 2 was leaving
      check(heightOf(2)).isLessThan(50);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();

      check(shownToggleRows()).deepEquals(['off 1', 'off 3']);
    });

    scenarioWidgets('an entering item moves to where the server puts it, state kept', (
      tester,
    ) async {
      final server = FakeServer(const [1, 2, 3]);
      final controller = await pumpRows(
        tester,
        fetchPage: server.offsetLateFetcher,
        refresh: const PullToRefresh(reload: ReloadToCurrentDepth()),
      );

      server.store.insert(2, 9); // the server files it between 2 and 3
      controller.upsert(9);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      check(heightOf(9)).isLessThan(50);
      await _tapShowingPart(tester, 9);
      await controller.refresh();
      await drain(tester, frames: 12);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();

      check(shownToggleRows()).deepEquals(['off 1', 'off 2', 'on 9', 'off 3']);
    });

    scenarioWidgets('exits that empty the list end on the empty surface', (tester) async {
      final controller = await pumpRows(
        tester,
        items: const [1, 2],
        emptyBuilder: (_) => const Text('nothing here'),
      );

      controller
        ..remove(1)
        ..remove(2);
      await startExit(tester);
      await tester.pump(const Duration(milliseconds: 150));
      check(find.text('nothing here').evaluate()).isEmpty;
      await tester.pump(const Duration(milliseconds: 300));
      await drain(tester);

      check(find.text('nothing here').evaluate()).length.equals(1);
    });

    scenarioWidgets('a removal while searching stays out of the kept feed', (tester) async {
      final controller = ListSmithController<int>();
      await pumpKept(tester, controller, query: '');
      await pumpKept(tester, controller, query: 'q');
      await settle(tester);

      controller.remove(4);
      await startExit(tester);
      await tester.pump(const Duration(milliseconds: 150));
      check(heightOf(4)).isLessThan(50);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await pumpKept(tester, controller, query: '');
      await settle(tester);

      check(shownToggleRows()).deepEquals(['off 1', 'off 2', 'off 3', 'off 5', 'off 6']);
    });

    scenarioWidgets('a new item while searching joins the feed without animating', (tester) async {
      final controller = ListSmithController<int>();
      await pumpKept(tester, controller, query: '');
      await pumpKept(tester, controller, query: 'q');
      await settle(tester);

      controller.upsert(100);
      await tester.pump();
      check(shownToggleRows()).deepEquals(['off 2', 'off 4', 'off 6']);
      await pumpKept(tester, controller, query: '');
      await settle(tester);

      check(shownToggleRows().first).equals('off 100');
      check(heightOf(100)).equals(50);
    });

    scenarioWidgets('a query change mid-exit lands the removal', (tester) async {
      final controller = ListSmithController<int>();
      await pumpKept(tester, controller, query: '');

      controller.remove(3);
      await startExit(tester);
      await tester.pump(const Duration(milliseconds: 100));
      check(heightOf(3)).isLessThan(50);
      await pumpKept(tester, controller, query: 'q');
      await settle(tester);
      await pumpKept(tester, controller, query: ''); // back well inside the exit's time
      await settle(tester);

      check(shownToggleRows()).deepEquals(['off 1', 'off 2', 'off 4', 'off 5', 'off 6']);
    });

    scenarioWidgets('reset() mid-exit lands the removal before starting over', (tester) async {
      final server = FakeServer(const [1, 2, 3]); // still has 2, so the fresh read shows it
      final controller = await pumpRows(tester, fetchPage: server.offsetLateFetcher);

      controller.remove(2);
      await startExit(tester);
      await tester.pump(const Duration(milliseconds: 100));
      check(heightOf(2)).isLessThan(50);
      await controller.reset();
      await drain(tester, frames: 12);

      check(shownToggleRows()).deepEquals(['off 1', 'off 2', 'off 3']);
      check(heightOf(2)).equals(50);
    });

    scenarioWidgets('an entry in progress stops at reset()', (tester) async {
      final server = FakeServer(const [1, 2, 3]);
      final controller = await pumpRows(tester, fetchPage: server.offsetLateFetcher);

      server.store.insert(0, 0);
      controller.upsert(0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      check(heightOf(0)).isLessThan(50);
      await controller.reset();
      await drain(tester, frames: 12);

      check(shownToggleRows().first).equals('off 0');
      check(heightOf(0)).equals(50);
    });

    scenarioWidgets('a new group-first item grows in under a header that stays whole', (
      tester,
    ) async {
      final controller = await pumpRows(tester, items: const [10, 11, 20], grouping: _byTens);

      controller.upsert(12); // joins the start of group 1
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      final growingFinder = find.ancestor(of: rowOf(12), matching: find.byType(SizeTransition));

      check(growingFinder.evaluate()).length.equals(1);
      check(find.descendant(of: growingFinder, matching: find.text('group 1')).evaluate()).isEmpty;
      check(find.text('group 1').evaluate()).length.equals(1);
      check(tester.getTopLeft(find.text('group 1')).dy).isLessThan(_topOf(tester, 12));
    });

    scenarioWidgets('a leaving group-first row keeps the header until it is gone', (tester) async {
      final controller = await pumpRows(tester, items: const [10, 11, 20], grouping: _byTens);
      await tester.tap(find.text('off 11'));
      await tester.pump();

      controller.remove(10);
      await startExit(tester);
      await tester.pump(const Duration(milliseconds: 150));
      check(heightOf(10)).isLessThan(50);
      check(tester.getTopLeft(find.text('group 1')).dy).isLessThan(_topOf(tester, 10));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();

      check(shownToggleRows()).deepEquals(['on 11', 'off 20']);
      check(find.text('group 1').evaluate()).length.equals(1);
      check(tester.getTopLeft(find.text('group 1')).dy).isLessThan(_topOf(tester, 11));
    });
  });
}

final _byTens = Grouping.by<int, int>(
  groupBy: (item) => item ~/ 10,
  headerBuilder: (_, key) => Text('group $key'),
);

/// Taps [item]'s row near its top edge, the part a growing row already shows.
Future<void> _tapShowingPart(WidgetTester tester, int item) async {
  await tester.tapAt(tester.getTopLeft(rowOf(item)) + const Offset(20, 5));
  await tester.pump();
}

double _topOf(WidgetTester tester, int item) => tester.getTopLeft(rowOf(item)).dy;
