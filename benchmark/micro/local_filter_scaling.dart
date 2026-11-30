/// Micro-benchmark: a filter's cost over the rows an async list holds, as the list grows.
///
/// The display pass's last step under a `LocalSearch`, or `FilterLoaded` on a whole feed. Every row
/// matches, the worst case, since each one is kept and its id added.
library;

import 'package:benchmark_harness/benchmark_harness.dart';
import 'package:list_smith/src/data/pagination/pagination.dart';
import 'package:list_smith/src/data/search/models/sync_search_predicates.dart';

import '../harness/measure.dart';
import '../harness/result_writer.dart';
import '../harness/scenario_arguments.dart';

/// Loaded row counts the filter is measured against, `dedup_scaling`'s so the curves read side by
/// side.
const _itemCounts = [1000, 10000, 100000];
const _itemsPerPage = 20;

/// Matches every row's name.
const _query = 'item';

final _searchBy = SyncSearchPredicates.fields<_Item>([(item) => item.name]);

final class _LocalFilterScaling(final int itemCount) extends BenchmarkBase {
  this : super('local_filter_scaling_n$itemCount');

  late final PagingState<_Item> _state;
  var lastCount = 0;

  @override
  void setup() {
    _state = PagingState(
      pages: _pagesOf(itemCount)
          .map((items) => LoadedPage(items: items, readStamp: 0))
          .toList(growable: false),
    );
  }

  @override
  void run() {
    final shownIds = <Object>{};
    _state.filterItems((item) {
      final isMatch = _searchBy(item, _query);
      if (isMatch) shownIds.add(item.id);

      return isMatch;
    });

    lastCount = shownIds.length;
  }
}

final class const _Item(final int id, final String name);

List<List<_Item>> _pagesOf(int itemCount) {
  final pageCount = (itemCount / _itemsPerPage).ceil();

  return List<List<_Item>>.generate(
    pageCount,
    (page) => List<_Item>.generate(_itemsPerPage, (index) {
      final id = page * _itemsPerPage + index;

      return _Item(id, 'Item $id');
    }, growable: false),
    growable: false,
  );
}

Future<void> main(List<String> arguments) async {
  final scenarioArguments = ScenarioArguments.parse(arguments);

  final writer = await ResultWriter.open(
    outputPath: scenarioArguments.outputPath,
    scenario: 'local_filter_scaling',
    sdkVersion: ScenarioArguments.sdkVersion,
    packageVersion: scenarioArguments.packageVersion,
    gitSha: scenarioArguments.gitSha,
  );

  for (var i = 0; i < scenarioArguments.iterations; i++) {
    for (final itemCount in _itemCounts) {
      final benchmark = _LocalFilterScaling(itemCount);

      final microseconds = measureWindowed(benchmark, millis: scenarioArguments.measureMillis);

      writer.writeRecord(
        iteration: i,
        samples: {
          'microseconds_per_filter': [microseconds],
        },
        summary: {
          'item_count': itemCount,
          'microseconds_per_filter': microseconds,
          'matched_count': benchmark.lastCount,
        },
      );
    }
  }

  await writer.close();
}
