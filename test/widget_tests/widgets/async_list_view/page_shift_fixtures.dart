import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../support/support.dart';

/// Picks one of the server's `withSignal` fetchers.
typedef SignalFetcherGetter = PageFetcher<int> Function(FakeServer<int> server);

final signalFetchers = <String, SignalFetcherGetter>{
  'paged by number with a hasMore flag': (server) => server.hasMoreSignalFetcher,
  'with an offset as the cursor': (server) => server.offsetCursorFetcher,
};

const pageSize = 3;

/// Tall enough that pages 0 to 2 load at mount and page 3 waits for a scroll.
const rowHeight = 300.0;

/// Short enough that every row fits, so the list asks for each page as soon as the one before lands.
const shortRowHeight = 20.0;

Future<ListSmithController<int>> pumpList(
  WidgetTester tester, {
  required PageFetcher<int> fetchPage,
  required ScrollController scrollController,
  ListSmithController<int>? controller,
  double rowHeight = rowHeight,
  bool isTransitionOn = false,
  PaginationEndPolicy endPolicy = const StopOnEmptyPagesPolicy(),
  Refresh refresh = const PullToRefresh(),
  Search<int> search = const NoSearch(),
  String query = '',
}) async {
  final handle = controller ?? ListSmithController<int>();
  await pumpListSmith(
    tester,
    ListSmith<int>.async(
      fetchPage: fetchPage,
      pageSize: pageSize,
      itemIdGetter: (item) => item,
      editTransition: isTransitionOn
          ? EditTransition(
              duration: const Duration(milliseconds: 300),
              transitionBuilder: (child, animation) =>
                  SizeTransition(sizeFactor: animation, alignment: .topStart, child: child),
            )
          : const NoEditTransition(),
      endPolicy: endPolicy,
      refresh: refresh,
      search: search,
      query: query,
      scroll: ListScrollConfig(controller: scrollController),
      controller: handle,
      itemBuilder: (_, item, _) => SizedBox(height: rowHeight, child: Text('item $item')),
    ),
  );
  await drain(tester, frames: 12);

  return handle;
}

Future<Iterable<int>> allShownItems(WidgetTester tester, ScrollController scrollController) async =>
    (await allShownTexts(tester, scrollController, 'item ')).map(int.parse);

List<int> range(int from, int to) => List.generate(to - from + 1, (index) => from + index);
