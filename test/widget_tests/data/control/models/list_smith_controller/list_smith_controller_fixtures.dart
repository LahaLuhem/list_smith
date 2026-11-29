import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../../../support/support.dart';

/// A stamped fetcher whose [holdAttempt]-th fetch of every page waits on [holdCompleter].
({PageFetcher<int> fetchPage, Map<int, int> attempts}) heldFetcher(
  Completer<void> holdCompleter, {
  required int holdAttempt,
}) {
  final attempts = <int, int>{};
  final fetchPage = PageFetcher<int>((request) async {
    final attempt = attempts[request.pageIndex] = (attempts[request.pageIndex] ?? 0) + 1;
    if (attempt == holdAttempt) await holdCompleter.future;

    return [request.pageIndex * 1000 + attempt];
  });

  return (fetchPage: fetchPage, attempts: attempts);
}

// Each page yields one item stamped `page * 1000 + attempt`, so a test can tell a refetched page
// from its 1st load. `attempts` records how many times each index was fetched.
({PageFetcher<int> fetchPage, Map<int, int> attempts}) valuedFetcher() {
  final attempts = <int, int>{};
  final fetchPage = PageFetcher<int>((request) async {
    final attempt = attempts[request.pageIndex] = (attempts[request.pageIndex] ?? 0) + 1;

    return [request.pageIndex * 1000 + attempt];
  });

  return (fetchPage: fetchPage, attempts: attempts);
}

Future<void> pumpList(
  WidgetTester tester, {
  required PageFetcher<int> fetchPage,
  required ListSmithController? controller,
  int pageCount = 1,
  Refresh refresh = const PullToRefresh(),
  Search<int> search = const NoSearch(),
  String query = '',
  ListSmithObserver? observer,
}) => pumpListSmith(
  tester,
  ListSmith.async(
    fetchPage: fetchPage,
    itemIdGetter: (item) => item,
    endPolicy: FixedPageCountPolicy(pageCount: pageCount),
    refresh: refresh,
    search: search,
    query: query,
    controller: controller,
    observer: observer,
    itemBuilder: (_, item, _) => Text('item $item'),
  ),
);
