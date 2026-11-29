// Test-local fixtures share the file with the scenarios that use them.
// ignore_for_file: prefer-match-file-name

import 'package:checks/checks.dart';
import 'package:collection/collection.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../../support/support.dart';

void main() {
  feature('ListSmith.async observer', () {
    scenarioWidgets('onPageLoaded fires with the page index and item count', (tester) async {
      final observer = RecordingListSmithObserver();
      await _pumpObserved(
        tester,
        observer,
        fetchPage: PageFetcher(
          (request) async => request.pageIndex == 0 ? const [1, 2, 3] : const <int>[],
        ),
      );
      await drain(tester);

      check(observer.events).contains('pageLoaded(index: 0, count: 3, search: false)');
    });

    scenarioWidgets('onError fires with the thrown error when a fetch fails', (tester) async {
      final observer = RecordingListSmithObserver();
      final exception = Exception('network');
      await _pumpObserved(tester, observer, fetchPage: PageFetcher((_) async => throw exception));
      await drain(tester);

      check(observer.lastException).isNotNull().identicalTo(exception);
    });

    scenarioOutlineWidgets<FetchTrigger>(
      'onReload fires before any page of that reload is asked for',
      examples: const {
        // Its 1st page goes out with no wait, so only the run's own order puts the event 1st.
        'a refresh, on a cursor list': .refresh,
        // The commit's events fire after it starts the reload, so its page has to wait for them.
        'a query change': .queryChanged,
      },
      outline: (tester, trigger) async {
        final observer = RecordingListSmithObserver();
        final controller = ListSmithController<int>();
        // The fetchers write into the observer's log, so one list holds the order of both.
        void logFetch(int pageIndex, FetchTrigger trigger) =>
            observer.events.add('fetch($pageIndex:${trigger.name})');
        Future<void> pump(String query) => _pumpObserved(
          tester,
          observer,
          fetchPage: PageFetcher.withSignal((request) async {
            logFetch(request.pageIndex, request.trigger);

            return request.pageIndex == 0 ? (const [1, 2, 3], 'next') : (const <int>[], null);
          }),
          search: AsyncSearch(
            fetchPage: SearchPageFetcher((request) async {
              logFetch(request.pageIndex, request.trigger);

              return request.pageIndex == 0 ? const [99] : const <int>[];
            }),
            searchDebounce: const Duration(milliseconds: 20),
          ),
          query: query,
          controller: controller,
        );

        await pump('');
        await drain(tester);
        if (trigger == .refresh) {
          await controller.refresh();
        } else {
          await pump('ab');
          await settle(tester);
        }
        await drain(tester);

        final reloadAt = observer.events.indexOf('reload(${trigger.name})');
        final firstFetchAt = observer.events.indexWhere(
          (event) => event.endsWith(':${trigger.name})'),
        );
        check(reloadAt).isGreaterOrEqual(0);
        check(firstFetchAt).isGreaterThan(reloadAt);
      },
    );

    scenarioWidgets('a committed query change reports its reload after the commit events', (
      tester,
    ) async {
      final observer = RecordingListSmithObserver();
      final search = AsyncSearch(
        fetchPage: SearchPageFetcher((_) async => const [99]),
        searchDebounce: const Duration(milliseconds: 20),
      );
      await _pumpObserved(
        tester,
        observer,
        fetchPage: PageFetcher((_) async => const [1, 2, 3]),
        search: search,
      );
      await drain(tester);

      await _pumpObserved(
        tester,
        observer,
        fetchPage: PageFetcher((_) async => const [1, 2, 3]),
        search: search,
        query: 'ab',
      );
      await settle(tester);

      // Cause, then the mode edge, then the reload it started. Page loads left out.
      check(observer.events.whereNot((event) => event.startsWith('pageLoaded')))
          .deepEquals(['queryCommitted(ab)', 'searchModeChanged(true)', 'reload(queryChanged)']);
    });

    scenarioWidgets('a clean KeepCache restore fires no reload, it fetches nothing', (
      tester,
    ) async {
      final observer = RecordingListSmithObserver();
      // Both sources end after one page, so nothing keeps paging after the restore.
      final search = AsyncSearch(
        fetchPage: SearchPageFetcher(
          (request) async => request.pageIndex == 0 ? const [99] : const <int>[],
        ),
        cachePolicy: const KeepCachePolicy(),
        searchDebounce: const Duration(milliseconds: 20),
      );
      Future<void> pump(String query) => _pumpObserved(
        tester,
        observer,
        fetchPage: PageFetcher(
          (request) async => request.pageIndex == 0 ? const [1, 2, 3] : const <int>[],
        ),
        search: search,
        query: query,
      );

      await pump('');
      await drain(tester);
      await pump('ab');
      await settle(tester);
      await pump('');
      await settle(tester);

      // Entering search reloaded. Leaving it restored the snapshot, which is not a reload.
      check(observer.events.where((event) => event == 'reload(queryChanged)')).length.equals(1);
      check(observer.events.last).equals('searchModeChanged(false)');
    });

    scenarioWidgets('a feed cut off in its 1st load comes back from search without a reload', (
      tester,
    ) async {
      final observer = RecordingListSmithObserver();
      final server = FakeServer<int>([1, 2, 3]);
      final firstLoadHoldCompleter = server.hold(0, attempt: 1);
      final search = AsyncSearch(
        fetchPage: SearchPageFetcher(
          (request) async => request.pageIndex == 0 ? const [99] : const <int>[],
        ),
        cachePolicy: const KeepCachePolicy(),
        searchDebounce: const Duration(milliseconds: 20),
      );
      Future<void> pump(String query) => _pumpObserved(
        tester,
        observer,
        fetchPage: server.offsetLateFetcher,
        search: search,
        query: query,
      );

      await pump('');
      await drain(tester);
      // Search starts while the feed's 1st page is still out, and ends before it lands.
      await pump('ab');
      await settle(tester);
      await pump('');
      await settle(tester);
      await release(tester, [firstLoadHoldCompleter]);

      // Only entering search was a reload. The feed's own 1st load was nobody's ask.
      check(observer.events.where((event) => event.startsWith('reload')))
          .deepEquals(['reload(queryChanged)']);
      check(find.text('item 1').evaluate()).length.equals(1);
    });

    scenarioWidgets('a KeepCache restore owing a refresh fires it, after the query facts', (
      tester,
    ) async {
      final observer = RecordingListSmithObserver();
      final controller = ListSmithController<int>();
      final search = AsyncSearch(
        fetchPage: SearchPageFetcher(
          (request) async => request.pageIndex == 0 ? const [99] : const <int>[],
        ),
        cachePolicy: const KeepCachePolicy(),
        searchDebounce: const Duration(milliseconds: 20),
      );
      Future<void> pump(String query) => _pumpObserved(
        tester,
        observer,
        fetchPage: PageFetcher(
          (request) async => request.pageIndex == 0 ? const [1, 2, 3] : const <int>[],
        ),
        search: search,
        query: query,
        controller: controller,
      );

      await pump('');
      await drain(tester);
      await pump('ab');
      await settle(tester);
      await controller.refresh();
      await drain(tester);
      observer.events.clear();
      await pump('');
      await settle(tester);

      check(observer.events.whereNot((event) => event.startsWith('pageLoaded')))
          .deepEquals(['queryCommitted()', 'searchModeChanged(false)', 'reload(refresh)']);
    });

    scenarioWidgets('taking search away reports leaving search mode', (tester) async {
      final observer = RecordingListSmithObserver();
      final fetchPage = PageFetcher<int>(
        (request) async => request.pageIndex == 0 ? const [1, 2, 3] : const <int>[],
      );
      await _pumpObserved(
        tester,
        observer,
        fetchPage: fetchPage,
        search: AsyncSearch(
          fetchPage: SearchPageFetcher(
            (request) async => request.pageIndex == 0 ? const [99] : const <int>[],
          ),
        ),
        query: 'ab',
      );
      await drain(tester);
      observer.events.clear();

      await _pumpObserved(tester, observer, fetchPage: fetchPage);
      await settle(tester);

      check(observer.events.where((event) => event.startsWith('searchModeChanged')))
          .deepEquals(['searchModeChanged(false)']);
    });

    scenarioWidgets('a local search reports a committed query and nothing else', (tester) async {
      final observer = RecordingListSmithObserver();
      Future<void> pump(String query) => _pumpObserved(
        tester,
        observer,
        fetchPage: PageFetcher(
          (request) async => request.pageIndex == 0 ? const [1, 2, 3] : const <int>[],
        ),
        search: LocalSearch(searchBy: (item, query) => '$item' == query),
        query: query,
      );
      await pump('');
      await drain(tester);
      observer.events.clear();

      await pump('2');
      await settle(tester);

      check(observer.events.whereNot((event) => event.startsWith('pageLoaded')))
          .deepEquals(['queryCommitted(2)']);
    });

    scenarioWidgets('a search changing kind reports its query once, under the new kind', (
      tester,
    ) async {
      final observer = RecordingListSmithObserver();
      final fetchPage = PageFetcher<int>(
        (request) async => request.pageIndex == 0 ? const [1, 2, 3] : const <int>[],
      );
      await _pumpObserved(
        tester,
        observer,
        fetchPage: fetchPage,
        search: AsyncSearch(
          fetchPage: SearchPageFetcher(
            (request) async => request.pageIndex == 0 ? const [99] : const <int>[],
          ),
        ),
        query: '2',
      );
      await drain(tester);
      observer.events.clear();

      await _pumpObserved(
        tester,
        observer,
        fetchPage: fetchPage,
        search: LocalSearch(searchBy: (item, query) => '$item' == query),
        query: '2',
      );
      await settle(tester);

      check(observer.events.where((event) => event.startsWith('queryCommitted')))
          .deepEquals(['queryCommitted(2)']);
    });

    scenarioWidgets('onReload reports invalidated for invalidate() and reset(), once each', (
      tester,
    ) async {
      final observer = RecordingListSmithObserver();
      final controller = ListSmithController<int>();
      await _pumpObserved(
        tester,
        observer,
        fetchPage: PageFetcher(
          (request) async => request.pageIndex == 0 ? const [1, 2, 3] : const <int>[],
        ),
        controller: controller,
      );
      await drain(tester);

      await controller.invalidate();
      await drain(tester);
      await controller.reset();
      await drain(tester);

      check(observer.events.where((event) => event == 'reload(invalidated)')).length.equals(2);
    });

    scenarioWidgets('an observer that overrides only onError still gets its errors', (
      tester,
    ) async {
      final reportedExceptions = <Exception>[];
      final observer = _ErrorsOnlyObserver(reportedExceptions);
      Future<void> pumpWith(String query) => _pumpObserved(
        tester,
        observer,
        fetchPage: PageFetcher(
          (request) async => request.pageIndex == 0 ? const [1, 2, 3] : const <int>[],
        ),
        search: AsyncSearch(
          fetchPage: SearchPageFetcher((_) async => throw Exception('down')),
          searchDebounce: const Duration(milliseconds: 20),
        ),
        query: query,
      );

      // Loads, then searches into a failure, so every event fires and only onError is overridden.
      await pumpWith('');
      await drain(tester);
      await pumpWith('ab');
      await settle(tester);

      check(reportedExceptions).length.equals(1);
    });
  });
}

Future<void> _pumpObserved(
  WidgetTester tester,
  ListSmithObserver? observer, {
  required PageFetcher<int> fetchPage,
  Search<int> search = const NoSearch(),
  String query = '',
  ListSmithController<int>? controller,
}) => pumpListSmith(
  tester,
  ListSmith.async(
    fetchPage: fetchPage,
    itemIdGetter: (item) => item,
    search: search,
    query: query,
    observer: observer,
    controller: controller,
    itemBuilder: (_, item, _) => Text('item $item'),
  ),
);

/// Overrides only `onError`, like the README's observer, so every other event runs its no-op default.
final class _ErrorsOnlyObserver(final List<Exception> _reportedExceptions)
    extends ListSmithObserver {
  @override
  void onError(Exception exception, StackTrace stackTrace) => _reportedExceptions.add(exception);
}
