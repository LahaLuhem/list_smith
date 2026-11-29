import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../support/support.dart';
import 'stale_response_fixtures.dart';

void main() {
  feature('ListSmith.async the feed parked while searching', () {
    scenarioWidgets('a KeepCache restore puts the normal cursor back, not the search one', (
      tester,
    ) async {
      final page2HoldCompleter = Completer<void>();
      final normalCursors = <int, List<Object?>>{};
      final fetchPage = PageFetcher<int>.withSignal((request) async {
        final pageIndex = request.pageIndex;
        normalCursors.putIfAbsent(pageIndex, () => []).add(request.previousSignal);
        // Page 2 never answers, so pagination parks there and the list keeps wanting it.
        if (pageIndex == 2) await page2HoldCompleter.future;

        return ([pageIndex], 'ncursor$pageIndex');
      });
      final searchFetchPage = SearchPageFetcher<int>.withSignal(
        (request) async => ([99], 'scursor${request.pageIndex}'),
      );

      Widget build(String query) => ListSmith.async(
        fetchPage: fetchPage,
        itemIdGetter: (item) => item,
        search: AsyncSearch(
          fetchPage: searchFetchPage,
          cachePolicy: const KeepCachePolicy(),
          searchDebounce: const Duration(milliseconds: 20),
        ),
        query: query,
        endPolicy: const StopOnNullSignalPolicy(),
        refresh: const NoRefresh(),
        itemBuilder: (_, item, _) => Text('item $item'),
      );

      await pumpListSmith(tester, build(''));
      await settle(tester);

      // Premise: pages 0 and 1 are in and page 2 is parked, asked once with page 1's cursor.
      check(normalCursors[2]).isNotNull().deepEquals(const ['ncursor1']);

      await pumpListSmith(tester, build('q'));
      await settle(tester);
      await pumpListSmith(tester, build(''));
      await settle(tester);
      await drain(tester, frames: 16);

      // The restore brings back the pages and the cursor that goes with them. Page 2 is asked again
      // from the same place, so the feed does not resume from the search's cursor or from scratch.
      check(normalCursors[2]).isNotNull().deepEquals(const ['ncursor1', 'ncursor1']);
      check(find.text('item 0').evaluate()).length.equals(1);
      check(find.text('item 99').evaluate()).length.equals(0);
    });

    scenarioWidgets('a KeepCache snapshot taken mid-fetch does not restore a spinner', (
      tester,
    ) async {
      final holdCompleter = Completer<List<int>>();
      final fetchPage = PageFetcher<int>((request) {
        if (request.pageIndex == 0) return Future.syncValue(const [1, 2, 3]);

        return request.pageIndex == 1 ? holdCompleter.future : Future.syncValue(const <int>[]);
      });

      Widget build(String query) => ListSmith.async(
        fetchPage: fetchPage,
        itemIdGetter: (item) => item,
        search: AsyncSearch(
          fetchPage: SearchPageFetcher(
            (request) async => request.pageIndex == 0 ? const [99] : const <int>[],
          ),
          cachePolicy: const KeepCachePolicy(),
          searchDebounce: const Duration(milliseconds: 20),
        ),
        query: query,
        refresh: const NoRefresh(),
        surfaces: AsyncListSurfaces(newPageLoadingBuilder: (_) => const Text('loading more')),
        itemBuilder: (_, item, _) => Text('item $item'),
      );

      // Page 1 is left in flight, so the snapshot is taken while isLoading is true.
      await pumpListSmith(tester, build(''));
      await settle(tester);
      await pumpListSmith(tester, build('q'));
      await settle(tester);
      await pumpListSmith(tester, build(''));
      await settle(tester);

      holdCompleter.complete(const [4, 5, 6]);
      await tester.idle();
      await drain(tester, frames: 16);

      // Pins the end state, not how it gets there: leaving search mid-fetch has to settle, not spin.
      check(find.text('loading more').evaluate()).length.equals(0);
      check(find.text('item 1').evaluate()).length.equals(1);
      check(find.text('item 4').evaluate()).length.equals(1);
    });

    scenarioWidgets('leaving search under a hung search reload drops it and re-reads the feed', (
      tester,
    ) async {
      // Under KeepCache the search's 1st load is attempt 2 and its reload attempt 3, so the feed's re-read
      // on the way back is attempt 4.
      final holdCompleter = Completer<void>();
      final source = stampedSource(
        holdFor: (_, attempt) => attempt != 3 ? null : holdCompleter.future,
        cachePolicy: const KeepCachePolicy(),
      );
      final controller = ListSmithController();

      await pumpStamped(tester, source, controller: controller);
      await drain(tester, frames: 12);
      await pumpStamped(tester, source, controller: controller, query: 'x');
      await settle(tester);
      await drain(tester, frames: 12);
      check(shown(tester)).deepEquals([2, 1002, 2002]);

      final refreshFuture = controller.refresh();
      await drain(tester);
      await pumpStamped(tester, source, controller: controller);
      await settle(tester);
      await drain(tester, frames: 12);
      // Premise: leaving search paid the refresh to the feed while the search reload still hangs.
      check(shown(tester)).deepEquals([4, 1004, 2004]);

      holdCompleter.complete();
      await tester.idle();
      await drain(tester, frames: 12);
      await refreshFuture;

      check(shown(tester)).deepEquals([4, 1004, 2004]);
    });

    scenarioWidgets('leaving search after a reset() reloads the feed from page 0', (tester) async {
      final source = stampedSource(holdFor: (_, _) => null, cachePolicy: const KeepCachePolicy());
      final controller = ListSmithController();

      await pumpStamped(tester, source, controller: controller);
      await drain(tester, frames: 12);
      await pumpStamped(tester, source, controller: controller, query: 'x');
      await settle(tester);
      await drain(tester, frames: 12);
      check(shown(tester)).deepEquals([2, 1002, 2002]);

      await controller.reset();
      await drain(tester, frames: 12);
      // Premise: reset() restarted the search.
      check(shown(tester)).deepEquals([3, 1003, 2003]);

      await pumpStamped(tester, source, controller: controller);
      await settle(tester);
      await drain(tester, frames: 12);

      // The kept feed went with the reset, so coming back is a query change from page 0.
      check(shown(tester)).deepEquals([4, 1004, 2004]);
      check(source.log).contains('0#4:queryChanged');
    });

    scenarioOutlineWidgets(
      'an ask made while searching is paid to the feed on the way back, as the ask it was',
      examples: {
        'refresh()': (
          ask: (ListSmithController controller) => controller.refresh(),
          trigger: 'refresh',
          feed: [4, 1004, 2004],
        ),
        'invalidate()': (
          ask: (ListSmithController controller) => controller.invalidate(),
          trigger: 'invalidated',
          feed: [4, 1004, 2004],
        ),
        'invalidate() then refresh(), and the refresh outranks': (
          ask: (ListSmithController controller) async {
            await controller.invalidate();
            await controller.refresh();
          },
          trigger: 'refresh',
          feed: [5, 1005, 2005],
        ),
      },
      outline: (tester, example) async {
        final source = stampedSource(holdFor: (_, _) => null, cachePolicy: const KeepCachePolicy());
        final controller = ListSmithController();

        await pumpStamped(tester, source, controller: controller);
        await drain(tester, frames: 12);
        await pumpStamped(tester, source, controller: controller, query: 'x');
        await settle(tester);
        await drain(tester, frames: 12);
        await example.ask(controller);
        await drain(tester, frames: 12);

        final before = source.log.length;
        await pumpStamped(tester, source, controller: controller);
        await settle(tester);
        await drain(tester, frames: 12);

        check(shown(tester)).deepEquals(example.feed);
        check(
          source.log.skip(before).where((entry) => entry.endsWith(':${example.trigger}')).length,
        ).equals(3);
      },
    );

    scenarioWidgets('the debt is paid to depth even when the pull is configured to reset', (
      tester,
    ) async {
      final source = stampedSource(holdFor: (_, _) => null, cachePolicy: const KeepCachePolicy());
      final controller = ListSmithController();
      const reload = ResetToFirstPage();

      await pumpStamped(tester, source, controller: controller, reload: reload);
      await drain(tester, frames: 12);
      await pumpStamped(tester, source, controller: controller, reload: reload, query: 'x');
      await settle(tester);
      await drain(tester, frames: 12);
      await controller.refresh();
      await drain(tester, frames: 12);

      final before = source.log.length;
      await pumpStamped(tester, source, controller: controller, reload: reload);
      await settle(tester);
      await drain(tester, frames: 12);

      // All 3 pages re-read as a refresh. Depth is what KeepCache keeps, whatever the pull does.
      check(source.log.skip(before).where((entry) => entry.endsWith(':refresh')).length).equals(3);
    });

    scenarioWidgets('a paid debt is gone, so the next search round restores the feed for free', (
      tester,
    ) async {
      final source = stampedSource(holdFor: (_, _) => null, cachePolicy: const KeepCachePolicy());
      final controller = ListSmithController();

      await pumpStamped(tester, source, controller: controller);
      await drain(tester, frames: 12);
      await pumpStamped(tester, source, controller: controller, query: 'x');
      await settle(tester);
      await drain(tester, frames: 12);
      await controller.refresh();
      await drain(tester, frames: 12);
      await pumpStamped(tester, source, controller: controller);
      await settle(tester);
      await drain(tester, frames: 12);
      // Premise: the refresh was paid, attempt 4.
      check(shown(tester)).deepEquals([4, 1004, 2004]);

      await pumpStamped(tester, source, controller: controller, query: 'y');
      await settle(tester);
      await drain(tester, frames: 12);
      final before = source.log.length;
      await pumpStamped(tester, source, controller: controller);
      await settle(tester);
      await drain(tester, frames: 12);

      check(shown(tester)).deepEquals([4, 1004, 2004]);
      check(source.log.length).equals(before);
    });

    scenarioOutlineWidgets<({AsyncValueSetter<ListSmithController>? liveAsk, int heldAttempt})>(
      'a refresh booked behind a load that entering search cuts off is paid on the way back',
      examples: {
        'a live invalidate()': (liveAsk: (controller) => controller.invalidate(), heldAttempt: 2),
        'the 1st-page load': (liveAsk: null, heldAttempt: 1),
      },
      outline: (tester, example) async {
        final holdCompleter = Completer<void>();
        final source = stampedSource(
          holdFor: (pageIndex, attempt) =>
              (pageIndex, attempt) != (0, example.heldAttempt) ? null : holdCompleter.future,
          cachePolicy: const KeepCachePolicy(),
        );
        final controller = ListSmithController();
        await pumpStamped(tester, source, controller: controller);
        await drain(tester, frames: 12);
        unawaited(example.liveAsk?.call(controller));
        await drain(tester);
        unawaited(controller.refresh());
        await drain(tester);
        await pumpStamped(tester, source, controller: controller, query: 'x');
        await settle(tester);
        holdCompleter.complete();
        await tester.idle();
        await drain(tester, frames: 12);

        final before = source.log.length;
        await pumpStamped(tester, source, controller: controller);
        await settle(tester);
        await drain(tester, frames: 12);

        check(source.log.skip(before).first).endsWith(':refresh');
      },
    );

    scenarioWidgets('a debt reload cut off by a new search is owed again', (tester) async {
      // The 1st restore's re-read is sequential and hangs on p0#4, so the next search cuts it off.
      final holdCompleter = Completer<void>();
      final source = stampedSource(
        holdFor: (pageIndex, attempt) =>
            (pageIndex, attempt) != (0, 4) ? null : holdCompleter.future,
        cachePolicy: const KeepCachePolicy(),
      );
      final controller = ListSmithController();

      await pumpStamped(tester, source, controller: controller);
      await drain(tester, frames: 12);
      await pumpStamped(tester, source, controller: controller, query: 'x');
      await settle(tester);
      await drain(tester, frames: 12);
      await controller.refresh();
      await drain(tester, frames: 12);
      await pumpStamped(tester, source, controller: controller);
      await settle(tester);
      // Premise: the feed is back while its re-read hangs on the 1st page.
      check(shown(tester)).deepEquals([1, 1001, 2001]);

      await pumpStamped(tester, source, controller: controller, query: 'y');
      await settle(tester);
      await drain(tester, frames: 12);
      holdCompleter.complete();
      await tester.idle();
      await drain(tester, frames: 12);

      final before = source.log.length;
      await pumpStamped(tester, source, controller: controller);
      await settle(tester);
      await drain(tester, frames: 12);

      // The 2nd restore pays the refresh the 1st one never finished.
      check(source.log.skip(before).where((entry) => entry.endsWith(':refresh')).length).equals(3);
      check(shown(tester)).not(.it()..deepEquals([1, 1001, 2001]));
    });
  });
}
