// Test-local fixtures share the file with the scenarios that use them.
// ignore_for_file: prefer-match-file-name

import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';

import '../../../../../support/support.dart';
import 'list_smith_controller_fixtures.dart';

void main() {
  feature('ListSmithController meeting a live run', () {
    scenarioWidgets('a refresh() re-entered from the reload event joins the one starting', (
      tester,
    ) async {
      final fetcher = valuedFetcher();
      final controller = ListSmithController();
      final observer = _ReentrantObserver(controller);

      await pumpList(
        tester,
        fetchPage: fetcher.fetchPage,
        controller: controller,
        pageCount: 3,
        refresh: const PullToRefresh(reload: ReloadToCurrentDepth(concurrency: null)),
        observer: observer,
      );
      await drain(tester, frames: 12);

      await controller.refresh();
      await drain(tester);

      check(observer.fired).equals(1);
      check(fetcher.attempts).deepEquals({0: 2, 1: 2, 2: 2});
    });

    scenarioWidgets('a refresh() right after one finished runs its own', (tester) async {
      final fetcher = valuedFetcher();
      final controller = ListSmithController();

      await pumpList(
        tester,
        fetchPage: fetcher.fetchPage,
        controller: controller,
        pageCount: 3,
        refresh: const PullToRefresh(reload: ReloadToCurrentDepth(concurrency: null)),
      );
      await drain(tester, frames: 12);

      // No frame between them: the 2nd call runs in the 1st one's continuation.
      await controller.refresh();
      await controller.refresh();
      await drain(tester);

      check(fetcher.attempts).deepEquals({0: 3, 1: 3, 2: 3});
    });

    scenarioWidgets('an invalidate() meeting a live one runs again, so a write mid-read lands', (
      tester,
    ) async {
      final holdCompleter = Completer<void>();
      final store = {0: 10, 1: 20, 2: 30};
      final attempts = <int, int>{};
      final fetchPage = PageFetcher<int>((request) async {
        final attempt = attempts[request.pageIndex] = (attempts[request.pageIndex] ?? 0) + 1;
        // The re-read stalls on page 1.
        if (request.pageIndex == 1 && attempt == 2) await holdCompleter.future;

        return [store[request.pageIndex]!];
      });
      final controller = ListSmithController();
      final observer = RecordingListSmithObserver();

      await pumpList(
        tester,
        fetchPage: fetchPage,
        controller: controller,
        pageCount: 3,
        refresh: const NoRefresh(),
        observer: observer,
      );
      await drain(tester, frames: 12);

      final firstReloadFuture = controller.invalidate(); // reads page 0 at once, then stalls
      await drain(tester);
      store[0] = 11; // a write lands on a page the run already read
      final secondReloadFuture = controller.invalidate();
      await drain(tester);

      holdCompleter.complete();
      await tester.idle();
      await drain(tester, frames: 12);
      await (firstReloadFuture, secondReloadFuture).wait;

      check(find.text('item 11').evaluate()).length.equals(1);
      check(observer.events.where((event) => event == 'reload(invalidated)')).length.equals(2);
    });

    scenarioWidgets('a reset() during a depth re-read wins, and that re-read commits nothing', (
      tester,
    ) async {
      final holdCompleter = Completer<void>();
      final fetcher = heldFetcher(holdCompleter, holdAttempt: 2);
      final controller = ListSmithController();

      await pumpList(tester, fetchPage: fetcher.fetchPage, controller: controller, pageCount: 3);
      await drain(tester, frames: 12);

      final invalidateFuture = controller.invalidate(); // every page held
      await drain(tester);
      await controller.reset();
      await drain(tester, frames: 12);
      check(find.text('item 3').evaluate()).length.equals(1); // the reset's stream is in

      holdCompleter.complete();
      await tester.idle();
      await drain(tester, frames: 12);
      await invalidateFuture;

      check(find.text('item 3').evaluate()).length.equals(1);
      check(find.text('item 2').evaluate()).length.equals(0);
    });

    scenarioWidgets('an invalidate() right after a cut-in reset() is not lost', (tester) async {
      final holdCompleter = Completer<void>();
      final fetcher = heldFetcher(holdCompleter, holdAttempt: 2);
      final controller = ListSmithController();
      final observer = RecordingListSmithObserver();

      await pumpList(
        tester,
        fetchPage: fetcher.fetchPage,
        controller: controller,
        pageCount: 3,
        observer: observer,
      );
      await drain(tester, frames: 12);

      final firstReloadFuture = controller.invalidate(); // held, about to be superseded
      await drain(tester);
      await controller.reset();
      final secondReloadFuture = controller
          .invalidate(); // must not join a run that will commit nothing
      await drain(tester, frames: 12);

      holdCompleter.complete();
      await tester.idle();
      await drain(tester, frames: 12);
      await (firstReloadFuture, secondReloadFuture).wait;

      // 3 reloads started: the held one, the reset, and the invalidate that refused to join.
      check(observer.events.where((event) => event == 'reload(invalidated)')).length.equals(3);
      check(find.text('item 2').evaluate()).length.equals(0);
    });

    scenarioWidgets('a refresh() joining a live invalidate() gets its refresh afterwards', (
      tester,
    ) async {
      final holdCompleter = Completer<void>();
      final fetcher = heldFetcher(holdCompleter, holdAttempt: 2);
      final controller = ListSmithController();
      final observer = RecordingListSmithObserver();

      await pumpList(
        tester,
        fetchPage: fetcher.fetchPage,
        controller: controller,
        pageCount: 3,
        observer: observer,
      );
      await drain(tester, frames: 12);

      final invalidateFuture = controller.invalidate();
      await drain(tester);
      final refreshFuture = controller.refresh(); // fresh data wanted, a store re-read won't do
      await drain(tester);

      holdCompleter.complete();
      await tester.idle();
      await drain(tester, frames: 12);
      await (invalidateFuture, refreshFuture).wait;

      check(observer.events.where((event) => event.startsWith('reload(')))
          .deepEquals(['reload(invalidated)', 'reload(refresh)']);
    });

    scenarioWidgets(
      'a refresh pending behind a live re-read is not downgraded by a later invalidate',
      (tester) async {
        final holdCompleter = Completer<void>();
        final fetcher = heldFetcher(holdCompleter, holdAttempt: 2);
        final controller = ListSmithController();
        final observer = RecordingListSmithObserver();

        await pumpList(
          tester,
          fetchPage: fetcher.fetchPage,
          controller: controller,
          pageCount: 3,
          observer: observer,
        );
        await drain(tester, frames: 12);

        final invalidateFuture = controller.invalidate();
        await drain(tester);
        final refreshFuture = controller.refresh();
        final secondInvalidateFuture = controller
            .invalidate(); // both pending: one rerun, and it is the refresh
        await drain(tester);

        holdCompleter.complete();
        await tester.idle();
        await drain(tester, frames: 12);
        await (invalidateFuture, refreshFuture, secondInvalidateFuture).wait;

        check(observer.events.where((event) => event.startsWith('reload(')))
            .deepEquals(['reload(invalidated)', 'reload(refresh)']);
      },
    );
  });
}

/// Calls `refresh()` back from the reload event, once, as a consumer chaining work off it might.
final class _ReentrantObserver(final ListSmithController controller) extends ListSmithObserver {
  var fired = 0;

  @override
  void onReload(FetchTrigger trigger) {
    fired++;
    if (fired == 1) unawaited(controller.refresh());
  }
}
