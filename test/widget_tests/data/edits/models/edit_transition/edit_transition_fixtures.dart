import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../../../support/support.dart';

/// Pumps a list of [ToggleRow]s that grow in and out from their top edge, so a half-grown row still
/// shows its top half.
Future<ListSmithController<int>> pumpRows(
  WidgetTester tester, {
  List<int> items = const [1, 2, 3],
  PageFetcher<int>? fetchPage,
  int pageCount = 1,
  ListSmithController<int>? controller,
  Refresh refresh = const NoRefresh(),
  Grouping<int>? grouping,
  Search<int> search = const NoSearch(),
  String query = '',
  ListScrollConfig scrollConfig = const ListScrollConfig(),
  Duration duration = const Duration(milliseconds: 300),
  DismissDirection? dismissDirection,
  List<int>? dismissed,
  WidgetBuilder? emptyBuilder,
  bool isMotionReduced = false,
  bool isTransitionOn = true,
  bool isDrained = true,
}) async {
  final handle = controller ?? ListSmithController<int>();
  final axis = scrollConfig.scrollDirection;
  final listSmith = ListSmith.async(
    fetchPage: fetchPage ?? pagedFetcher([items]),
    itemIdGetter: (item) => item,
    endPolicy: FixedPageCountPolicy(pageCount: pageCount),
    refresh: refresh,
    grouping: grouping,
    search: search,
    query: query,
    scroll: scrollConfig,
    emptyBuilder: emptyBuilder,
    controller: handle,
    editTransition: !isTransitionOn
        ? const NoEditTransition()
        : EditTransition(
            duration: duration,
            transitionBuilder: (child, animation) => SizeTransition(
              sizeFactor: animation,
              axis: axis,
              alignment: .topStart,
              child: child,
            ),
          ),
    itemBuilder: (_, item, _) => dismissDirection == null
        ? ToggleRow(item)
        : Dismissible(
            key: ValueKey(item),
            direction: dismissDirection,
            onDismissed: (_) {
              dismissed?.add(item);
              handle.remove(item);
            },
            child: ToggleRow(item),
          ),
  );
  await pumpListSmith(
    tester,
    isMotionReduced
        ? MediaQuery(data: const MediaQueryData(disableAnimations: true), child: listSmith)
        : listSmith,
  );
  if (isDrained) await drain(tester);

  return handle;
}

/// A feed of 1 to 6 kept by [KeepCachePolicy] under a search that returns the even rows.
Future<void> pumpKept(
  WidgetTester tester,
  ListSmithController<int> controller, {
  required String query,
}) => pumpRows(
  tester,
  items: range(1, 6),
  controller: controller,
  query: query,
  search: AsyncSearch(
    fetchPage: pagedSearchFetcher(const [
      [2, 4, 6],
    ]),
    cachePolicy: const KeepCachePolicy(),
    searchDebounce: const Duration(milliseconds: 20),
  ),
);

/// Pumps the frame that checks whether a removed row shrank itself, then the exit's 1st frame.
Future<void> startExit(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

/// A row that hasn't grown yet has no height, which the list counts as offstage, hence
/// `skipOffstage: false`.
Finder rowOf(int item) => find.byWidgetPredicate(
  (widget) => widget is ToggleRow && widget.item == item,
  skipOffstage: false,
);

/// How much of [item]'s row shows: its transition's size while one runs, the row's own otherwise.
double heightOf(int item) {
  final row = rowOf(item);
  final transitionElement = find
      .ancestor(of: row, matching: find.byType(SizeTransition, skipOffstage: false))
      .evaluate()
      .firstOrNull;

  return (transitionElement ?? row.evaluate().single).size!.height;
}

List<int> range(int from, int to) => List.generate(to - from + 1, (index) => from + index);
