// What the suites beside it share, so its types are named for their job, not the file.
// ignore_for_file: prefer-match-file-name

import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../support/support.dart';

/// The search's own debounce, the one [settle] waits out.
const searchDebounce = Duration(milliseconds: 20);

/// The routes a list fetches through. Each row names its route: `feed`, `search <query>` for the
/// search's own fetcher, and `lookup <query> #<attempt>` for one a call passes.
final class Routes() {
  final feedRequests = <PageRequest>[];
  final searchRequests = <SearchPageRequest>[];
  final lookupRequests = <SearchPageRequest>[];

  /// Holds the search's own answers until completed.
  Completer<void>? searchHoldCompleter;

  /// Holds the lookup's answers until completed.
  Completer<void>? lookupHoldCompleter;

  var doesSearchFindNothing = false;
  var doesLookupFail = false;

  int get requestCount => feedRequests.length + searchRequests.length + lookupRequests.length;

  late final feedFetcher = PageFetcher<String>((request) async {
    feedRequests.add(request);

    return const ['feed'];
  });

  late final searchFetcher = SearchPageFetcher<String>((request) async {
    searchRequests.add(request);
    await searchHoldCompleter?.future;

    return doesSearchFindNothing ? const <String>[] : ['search ${request.query}'];
  });

  late final lookupFetcher = SearchPageFetcher<String>((request) async {
    lookupRequests.add(request);
    final attempt = lookupRequests.length;
    await lookupHoldCompleter?.future;
    if (doesLookupFail) throw Exception('lookup failed');

    return ['lookup ${request.query} #$attempt'];
  });
}

/// A `.async` list over [routes], one page per stream, typed into through [queryNotifier].
Future<void> pumpList(
  WidgetTester tester,
  Routes routes, {
  ListSmithController<String>? controller,
  ValueNotifier<String>? queryNotifier,
  Search<String>? search,
  ListSmithObserver? observer,
}) {
  Widget build(String query) => ListSmith<String>.async(
    fetchPage: routes.feedFetcher,
    itemIdGetter: (item) => item,
    endPolicy: const FixedPageCountPolicy(pageCount: 1),
    search: search ?? AsyncSearch(fetchPage: routes.searchFetcher, searchDebounce: searchDebounce),
    query: query,
    controller: controller,
    observer: observer,
    noResultsBuilder: (_, query) => Text('no results for $query'),
    itemBuilder: (_, item, _) => Text(item),
  );

  return pumpListSmith(
    tester,
    queryNotifier == null
        ? build('')
        : ValueListenableBuilder(
            valueListenable: queryNotifier,
            builder: (_, query, _) => build(query),
          ),
  );
}

/// Calls `search()` with no debounce, and checks it landed.
Future<void> searchNow(
  WidgetTester tester,
  ListSmithController<String> controller,
  String query, {
  SearchPageFetcher<String>? fetchPage,
  int? minSearchLength,
}) => land(
  tester,
  controller.search(
    query,
    fetchPage: fetchPage,
    searchDebounce: Duration.zero,
    minSearchLength: minSearchLength,
  ),
);

/// Lets the call behind [callFuture] land on the next tick, and checks it did.
Future<void> land(WidgetTester tester, Future<void> callFuture) async {
  var isDone = false;
  unawaited(callFuture.then((_) => isDone = true));
  await tester.pump(Duration.zero); // its timer, there even at zero
  await drain(tester);
  // Checked, not awaited: a call still waiting fails here instead of hanging the test.
  check(isDone).isTrue;
}
