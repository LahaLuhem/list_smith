/// Scenario: searching a list_smith async list.
///
/// Per-frame build and raster timing while queries commit, their results page in and the feed comes
/// back, so the search commit and the results paging show up as real frames. `isp_scroll` pages the
/// feed alone.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:list_smith/list_smith.dart';

import 'support/frame_scenario.dart';
import 'support/host_frame.dart';
import 'support/scroll_bench_item.dart';

const _iterations = int.fromEnvironment('ITERATIONS', defaultValue: 10);
const _pageSize = int.fromEnvironment('PAGE_SIZE', defaultValue: 20);
const _outputPath = String.fromEnvironment('OUTPUT');

const _itemCount = 2000;

/// One per pass, each matching a different share of the items.
const _queries = ['1', '23', '4', '56', '7'];

// Fixed pumps settle the 1st page, so every run warms up over the same frames.
const _warmupPumps = 10;

// Past AsyncSearch's default debounce, so each query commits within its pass.
const _settlePumps = 30;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('searching a list_smith async list', (tester) async {
    final queryNotifier = ValueNotifier('');
    addTearDown(queryNotifier.dispose);

    await tester.pumpWidget(
      HostFrame(
        child: ValueListenableBuilder(
          valueListenable: queryNotifier,
          builder: (_, query, _) => ListSmith<int>.async(
            fetchPage: PageFetcher(
              (request) async => _pageOf(Iterable.generate(_itemCount), request.pageIndex),
            ),
            itemIdGetter: (item) => item,
            pageSize: _pageSize,
            refresh: const NoRefresh(),
            search: AsyncSearch(
              fetchPage: SearchPageFetcher(
                (request) async => _pageOf(
                  Iterable<int>.generate(_itemCount)
                      .where((item) => '$item'.contains(request.query)),
                  request.pageIndex,
                ),
              ),
            ),
            query: query,
            itemBuilder: (_, item, _) => ScrollBenchItem(index: item),
          ),
        ),
      ),
    );
    await _pumpFrames(tester, _warmupPumps);

    final scrollableFinder = find.byType(Scrollable).first;
    final summary = await captureFrames(binding, () async {
      for (var pass = 0; pass < _iterations; pass++) {
        queryNotifier.value = _queries[pass % _queries.length];
        await _pumpFrames(tester, _settlePumps);
        await flingThrough(tester, scrollable: scrollableFinder, passes: 1);
        queryNotifier.value = '';
        await _pumpFrames(tester, _settlePumps);
        await flingThrough(tester, scrollable: scrollableFinder, passes: 1);
      }
    });

    binding.reportData = <String, dynamic>{
      'output_path': _outputPath,
      'records': <Map<String, dynamic>>[
        buildFrameRecord(scenario: 'async_search', iterations: _iterations, summary: summary),
      ],
    };
  });
}

Iterable<int> _pageOf(Iterable<int> items, int pageIndex) =>
    items.skip(pageIndex * _pageSize).take(_pageSize);

Future<void> _pumpFrames(WidgetTester tester, int frameCount) async {
  for (var frame = 0; frame < frameCount; frame++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}
