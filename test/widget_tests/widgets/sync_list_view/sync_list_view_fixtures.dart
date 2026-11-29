import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../support/support.dart';

double topOf(WidgetTester tester, int item) =>
    tester.getTopLeft(find.text('item $item', skipOffstage: false)).dy;

Future<void> pumpSync(
  WidgetTester tester, {
  required List<String> items,
  required SyncSearchPredicate<String> searchBy,
  String query = '',
  int minSearchLength = 0,
  IndexedWidgetBuilder? separatorBuilder,
  ListScrollConfig scrollConfig = const ListScrollConfig(),
}) => pumpListSmith(
  tester,
  ListSmith.sync(
    items: items,
    itemIdGetter: (item) => item,
    searchBy: searchBy,
    query: query,
    minSearchLength: minSearchLength,
    separatorBuilder: separatorBuilder,
    scroll: scrollConfig,
    itemBuilder: (_, item, _) => Text(item),
  ),
);
