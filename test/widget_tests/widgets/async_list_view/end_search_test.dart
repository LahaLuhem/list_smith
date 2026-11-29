import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../support/support.dart';
import 'search_from_code_fixtures.dart';

void main() {
  feature('ListSmith.async endSearch()', () {
    scenarioOutlineWidgets<({String fieldText, String shownText})>(
      "it lands on what the field holds, through the search's own fetcher",
      examples: const {
        'another query': (fieldText: 'abc', shownText: 'search abc'),
        // The same text, so only the route changes.
        "the call's query": (fieldText: '123', shownText: 'search 123'),
      },
      outline: (tester, example) async {
        final routes = Routes();
        final controller = ListSmithController<String>();
        final queryNotifier = ValueNotifier('');
        await pumpList(tester, routes, controller: controller, queryNotifier: queryNotifier);
        await drain(tester);
        await commitQuery(tester, queryNotifier, example.fieldText);
        await searchNow(tester, controller, '123', fetchPage: routes.lookupFetcher);

        await land(tester, controller.endSearch());

        check(find.text(example.shownText).evaluate()).length.equals(1);
      },
    );

    scenarioWidgets('it brings a kept feed back without a fetch', (tester) async {
      final routes = Routes();
      final controller = ListSmithController<String>();
      await pumpList(
        tester,
        routes,
        controller: controller,
        search: AsyncSearch(fetchPage: routes.searchFetcher, cachePolicy: const KeepCachePolicy()),
      );
      await drain(tester);
      await searchNow(tester, controller, '123', fetchPage: routes.lookupFetcher);

      await land(tester, controller.endSearch());

      check(find.text('feed').evaluate()).length.equals(1);
      check(routes.feedRequests).length.equals(1);
    });

    scenarioWidgets('it drops a call still waiting', (tester) async {
      final routes = Routes();
      final controller = ListSmithController<String>();
      await pumpList(tester, routes, controller: controller);
      await drain(tester);

      unawaited(controller.search('123', fetchPage: routes.lookupFetcher));
      await land(tester, controller.endSearch());

      await settle(tester); // past the call's debounce
      check(routes.lookupRequests).isEmpty;
    });

    scenarioWidgets('it does nothing when a typed search shows', (tester) async {
      final routes = Routes();
      final controller = ListSmithController<String>();
      final queryNotifier = ValueNotifier('');
      await pumpList(tester, routes, controller: controller, queryNotifier: queryNotifier);
      await drain(tester);
      await commitQuery(tester, queryNotifier, 'abc');
      final requestCount = routes.requestCount;

      await land(tester, controller.endSearch());

      check(routes.requestCount).equals(requestCount);
    });

    scenarioWidgets('it completes once its page 0 is over', (tester) async {
      final searchHoldCompleter = Completer<void>();
      final routes = Routes();
      final controller = ListSmithController<String>();
      final queryNotifier = ValueNotifier('');
      await pumpList(tester, routes, controller: controller, queryNotifier: queryNotifier);
      await drain(tester);
      await commitQuery(tester, queryNotifier, 'abc');
      await searchNow(tester, controller, '123', fetchPage: routes.lookupFetcher);
      routes.searchHoldCompleter = searchHoldCompleter;

      var isEndDone = false;
      unawaited(controller.endSearch().then((_) => isEndDone = true));
      await tester.pump(Duration.zero);
      await drain(tester);
      // Premise: it went back to abc, whose answer waits.
      check(routes.searchRequests).length.equals(2);
      check(isEndDone).isFalse;

      await release(tester, [searchHoldCompleter]);

      check(isEndDone).isTrue;
    });
  });
}
