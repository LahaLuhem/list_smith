import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../support/support.dart';

typedef LabelledRow = ({int id, String label});

Future<ListSmithController<T>> pumpList<T extends Object>(
  WidgetTester tester, {
  required PageFetcher<T> fetchPage,
  required ItemIdGetter<T> itemIdGetter,
  ListSmithController<T>? controller,
  String Function(T item)? labelOf,
  int pageSize = 3,
  PaginationEndPolicy endPolicy = const StopOnEmptyPagesPolicy(),
  EmptyPageBehaviour onEmptyPage = const ShowEmptySurface(),
  Refresh refresh = const PullToRefresh(),
  EditTransition editTransition = const NoEditTransition(),
  Grouping<T>? grouping,
  Search<T> search = const NoSearch(),
  String query = '',
  double rowHeight = 20,
  ScrollController? scrollController,
  ItemBuilder<T>? itemBuilder,
}) async {
  final handle = controller ?? ListSmithController<T>();
  await pumpListSmith(
    tester,
    ListSmith<T>.async(
      fetchPage: fetchPage,
      pageSize: pageSize,
      endPolicy: endPolicy,
      onEmptyPage: onEmptyPage,
      refresh: refresh,
      editTransition: editTransition,
      itemIdGetter: itemIdGetter,
      grouping: grouping,
      search: search,
      query: query,
      scroll: ListScrollConfig(controller: scrollController),
      controller: handle,
      itemBuilder:
          itemBuilder ??
          (_, item, _) =>
              SizedBox(height: rowHeight, child: Text('item ${labelOf?.call(item) ?? item}')),
    ),
  );

  return handle;
}

/// The rows on screen, top to bottom.
List<String> shownRows() => find
    .textContaining(RegExp('^item '))
    .evaluate()
    .map((element) => (element.widget as Text).data)
    .nonNulls
    .toList(growable: false);

Iterable<String> rows(Iterable<Object> labels) => labels.map((label) => 'item $label');

List<int> range(int from, int to) => List.generate(to - from + 1, (index) => from + index);

Object byValue(Object item) => item;

Object byRowId(LabelledRow item) => item.id;

String rowLabel(LabelledRow item) => '${item.id} ${item.label}';
