import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';
import 'package:list_smith/src/widgets/defaults/defaults.dart';

import '../../../support/support.dart';
import 'search_from_code_fixtures.dart';

void main() {
  feature('ListSmith.async search() from code', () {
    scenarioOutlineWidgets<({Duration? searchDebounce, Duration waits})>(
      "a call waits its own searchDebounce, or the search's without one",
      examples: const {
        'its own': (searchDebounce: Duration(milliseconds: 50), waits: Duration(milliseconds: 50)),
        "the search's": (searchDebounce: null, waits: searchDebounce),
      },
      outline: (tester, example) async {
        final routes = Routes();
        final controller = ListSmithController<String>();
        await pumpList(tester, routes, controller: controller);
        await drain(tester);

        unawaited(
          controller.search(
            '123',
            fetchPage: routes.lookupFetcher,
            searchDebounce: example.searchDebounce,
          ),
        );
        await tester.pump(example.waits - const Duration(milliseconds: 1));
        check(routes.lookupRequests).isEmpty;

        await tester.pump(const Duration(milliseconds: 1));
        await drain(tester);
        check(find.text('lookup 123 #1').evaluate()).length.equals(1);
      },
    );

    scenarioOutlineWidgets<({int? minSearchLength, String shownText})>(
      "a call gates by its own minSearchLength, or the search's without one",
      examples: const {
        'its own': (minSearchLength: 0, shownText: 'lookup 12 #1'),
        // Under the search's 3, so no search, as typed.
        "the search's": (minSearchLength: null, shownText: 'feed'),
      },
      outline: (tester, example) async {
        final routes = Routes();
        final controller = ListSmithController<String>();
        await pumpList(
          tester,
          routes,
          controller: controller,
          search: AsyncSearch(fetchPage: routes.searchFetcher, minSearchLength: 3),
        );
        await drain(tester);

        await searchNow(
          tester,
          controller,
          '12',
          fetchPage: routes.lookupFetcher,
          minSearchLength: example.minSearchLength,
        );

        check(find.text(example.shownText).evaluate()).length.equals(1);
      },
    );

    scenarioWidgets(
      'calling again with the query showing runs it again, so a failed lookup retries',
      (tester) async {
        final routes = Routes()..doesLookupFail = true;
        final controller = ListSmithController<String>();
        await pumpList(tester, routes, controller: controller);
        await drain(tester);
        await searchNow(tester, controller, '123', fetchPage: routes.lookupFetcher);
        // Premise: the lookup failed.
        check(find.byType(NeutralErrorIndicator).evaluate()).length.equals(1);

        routes.doesLookupFail = false;
        await searchNow(tester, controller, '123', fetchPage: routes.lookupFetcher);

        check(find.text('lookup 123 #2').evaluate()).length.equals(1);
      },
    );

    scenarioOutlineWidgets<({bool passesLookup, String shownText})>(
      "a call fetches through the fetcher it passes, or the search's own without one",
      examples: const {
        'a fetcher': (passesLookup: true, shownText: 'lookup 123 #1'),
        'none': (passesLookup: false, shownText: 'search 123'),
      },
      outline: (tester, example) async {
        final routes = Routes();
        final controller = ListSmithController<String>();
        await pumpList(tester, routes, controller: controller);
        await drain(tester);

        await searchNow(
          tester,
          controller,
          '123',
          fetchPage: !example.passesLookup ? null : routes.lookupFetcher,
        );

        check(find.text(example.shownText).evaluate()).length.equals(1);
      },
    );

    scenarioWidgets('a call reports as typing the same query does', (tester) async {
      final typedRoutes = Routes()..doesSearchFindNothing = true;
      final typedObserver = RecordingListSmithObserver();
      final queryNotifier = ValueNotifier('');
      await pumpList(tester, typedRoutes, queryNotifier: queryNotifier, observer: typedObserver);
      await drain(tester);
      await commitQuery(tester, queryNotifier, '123');
      await pumpListSmith(tester, const SizedBox.shrink());

      final calledRoutes = Routes()..doesSearchFindNothing = true;
      final calledObserver = RecordingListSmithObserver();
      final controller = ListSmithController<String>();
      await pumpList(tester, calledRoutes, controller: controller, observer: calledObserver);
      await drain(tester);
      await searchNow(tester, controller, '123');

      check(calledObserver.events).deepEquals(typedObserver.events);
      check(calledRoutes.searchRequests.map((request) => request.trigger))
          .deepEquals(typedRoutes.searchRequests.map((request) => request.trigger));
      check(find.text('no results for 123').evaluate()).length.equals(1);
    });

    scenarioWidgets("an edit after a call goes through the search's own fetcher", (tester) async {
      final routes = Routes();
      final controller = ListSmithController<String>();
      final queryNotifier = ValueNotifier('');
      await pumpList(tester, routes, controller: controller, queryNotifier: queryNotifier);
      await drain(tester);
      await searchNow(tester, controller, '123', fetchPage: routes.lookupFetcher);

      await commitQuery(tester, queryNotifier, '1234');

      check(find.text('search 1234').evaluate()).length.equals(1);
    });

    scenarioOutlineWidgets<Future<void> Function(ListSmithController<String> controller)>(
      "refresh() and reset() run a call's search again through its fetcher",
      examples: {
        'refresh()': (controller) => controller.refresh(),
        'reset()': (controller) => controller.reset(),
      },
      outline: (tester, reload) async {
        final routes = Routes();
        final controller = ListSmithController<String>();
        await pumpList(tester, routes, controller: controller);
        await drain(tester);
        await searchNow(tester, controller, '123', fetchPage: routes.lookupFetcher);

        await reload(controller);
        await drain(tester);

        check(find.text('lookup 123 #2').evaluate()).length.equals(1);
        check(routes.searchRequests).isEmpty;
      },
    );

    scenarioOutlineWidgets<bool>(
      'a call completes once its page 0 is over, failed or not',
      examples: const {'it loads': false, 'it fails': true},
      outline: (tester, doesLookupFail) async {
        final lookupHoldCompleter = Completer<void>();
        final routes = Routes()
          ..lookupHoldCompleter = lookupHoldCompleter
          ..doesLookupFail = doesLookupFail;
        final controller = ListSmithController<String>();
        await pumpList(tester, routes, controller: controller);
        await drain(tester);

        var isSearchDone = false;
        unawaited(
          controller
              .search('123', fetchPage: routes.lookupFetcher, searchDebounce: Duration.zero)
              .then((_) => isSearchDone = true),
        );
        await tester.pump(Duration.zero);
        await drain(tester);
        // Premise: its page 0 was asked for, and waits.
        check(routes.lookupRequests).length.equals(1);
        check(isSearchDone).isFalse;

        await release(tester, [lookupHoldCompleter]);

        check(isSearchDone).isTrue;
      },
    );

    scenarioWidgets("a list going away lets a waiting call's caller go", (tester) async {
      final routes = Routes();
      final controller = ListSmithController<String>();
      await pumpList(tester, routes, controller: controller);
      await drain(tester);

      var isSearchDone = false;
      unawaited(
        controller.search('123', fetchPage: routes.lookupFetcher).then((_) => isSearchDone = true),
      );
      await pumpListSmith(tester, const SizedBox.shrink());

      check(isSearchDone).isTrue;
    });

    scenarioWidgets('a call on a local search filters the loaded rows, as typing does', (
      tester,
    ) async {
      final controller = ListSmithController<String>();
      await pumpList(tester, Routes(), controller: controller, search: _localSearch);
      await drain(tester);

      await searchNow(tester, controller, 'zz');

      check(find.text('no results for zz').evaluate()).length.equals(1);
    });

    scenarioWidgets('a call on a list without search asserts', (tester) async {
      final controller = ListSmithController<String>();
      await pumpList(tester, Routes(), controller: controller, search: const NoSearch());
      await drain(tester);

      check(() => controller.search('123')).throws<AssertionError>();
    });

    scenarioWidgets("a call's fetcher on a local search asserts, as it has nothing to fetch", (
      tester,
    ) async {
      final routes = Routes();
      final controller = ListSmithController<String>();
      await pumpList(tester, routes, controller: controller, search: _localSearch);
      await drain(tester);

      check(() => controller.search('123', fetchPage: routes.lookupFetcher))
          .throws<AssertionError>();
    });

    scenarioWidgets("a call's fetcher without the signal the end policy reads asserts", (
      tester,
    ) async {
      final controller = ListSmithController<String>();
      await pumpListSmith(
        tester,
        ListSmith<String>.async(
          fetchPage: PageFetcher.withSignal((_) async => (const ['feed'], null)),
          itemIdGetter: (item) => item,
          endPolicy: const StopOnNullSignalPolicy(),
          search: AsyncSearch(
            fetchPage: SearchPageFetcher.withSignal((_) async => (const <String>[], null)),
          ),
          controller: controller,
          itemBuilder: (_, item, _) => Text(item),
        ),
      );
      await drain(tester);

      check(
        () => controller.search('123', fetchPage: SearchPageFetcher((_) async => const <String>[])),
      ).throws<AssertionError>();
    });

    scenarioWidgets('taking search away while a call shows lands on the feed', (tester) async {
      final routes = Routes();
      final controller = ListSmithController<String>();
      await pumpList(tester, routes, controller: controller);
      await drain(tester);
      await searchNow(tester, controller, '123', fetchPage: routes.lookupFetcher);
      // Premise: the call shows, and the list's query stayed empty.
      check(find.text('lookup 123 #1').evaluate()).length.equals(1);

      await pumpList(tester, routes, controller: controller, search: const NoSearch());
      await tester.pump(Duration.zero);
      await drain(tester);

      check(find.text('feed').evaluate()).length.equals(1);
    });
  });
}

const _localSearch = LocalSearch<String>(searchBy: containsIgnoreCase);
