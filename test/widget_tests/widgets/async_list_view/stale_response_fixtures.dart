import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../support/support.dart';

/// Pumps a three-page list over [source], with the pull's [reload].
Future<void> pumpStamped(
  WidgetTester tester,
  StampedSource source, {
  required ListSmithController controller,
  Reload reload = const ReloadToCurrentDepth(concurrency: null),
  String query = '',
}) => pumpListSmith(
  tester,
  ListSmith.async(
    fetchPage: source.fetchPage,
    itemIdGetter: (item) => item,
    endPolicy: const FixedPageCountPolicy(pageCount: 3),
    refresh: PullToRefresh(reload: reload),
    search: source.search,
    controller: controller,
    query: query,
    itemBuilder: (_, item, _) => Text('item $item'),
  ),
);

/// Stamps each page `page * 1000 + attempt`, so a re-fetched page is told from its 1st load, and blocks
/// the fetches [holdFor] picks. The feed and the search share the counter, so a query change restarts
/// the stream with the next stamp: the stand-in for anything that moves the list on under a reload.
/// `log` records every request as `page#attempt:trigger`. [isSignalBased] makes the feed a
/// `withSignal` source (always a null signal), which reloads through the in-order path.
StampedSource stampedSource({
  required HoldFor holdFor,
  SearchCachePolicy cachePolicy = const ReplaceCachePolicy(),
  bool isSignalBased = false,
}) {
  final attempts = <int, int>{};
  final log = <String>[];
  Future<List<int>> fetch(PageRequest request) async {
    final attempt = attempts[request.pageIndex] = (attempts[request.pageIndex] ?? 0) + 1;
    log.add('${request.pageIndex}#$attempt:${request.trigger.name}');
    final holdCompleter = holdFor(request.pageIndex, attempt);
    if (holdCompleter != null) await holdCompleter;

    return [request.pageIndex * 1000 + attempt];
  }

  return (
    fetchPage: isSignalBased
        ? PageFetcher.withSignal((request) async => (await fetch(request), null))
        : PageFetcher(fetch),
    search: AsyncSearch(
      fetchPage: SearchPageFetcher(fetch),
      cachePolicy: cachePolicy,
      searchDebounce: const Duration(milliseconds: 20),
    ),
    attempts: attempts,
    log: log,
  );
}

/// The stamps on screen, in order.
List<int> shown(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((text) => text.data ?? '')
    .where((data) => data.startsWith('item '))
    .map((data) => int.parse(data.split(' ').last))
    .toList(growable: false);

typedef HoldFor = Future<void>? Function(int pageIndex, int attempt);

typedef StampedSource = ({
  PageFetcher<int> fetchPage,
  AsyncSearch<int> search,
  Map<int, int> attempts,
  List<String> log,
});
