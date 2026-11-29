import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith/list_smith.dart';
import 'package:list_smith/src/widgets/defaults/defaults.dart';

import '../../../support/support.dart';
import 'stale_response_fixtures.dart';

void main() {
  feature('ListSmith.async reloads a moved-on list drops', () {
    scenarioWidgets('a reload a reset cuts off fails without leaving its error', (tester) async {
      final server = FakeServer([1, 2, 3])..failing.add((0, 2));
      final failingHoldCompleter = server.hold(0, attempt: 2);
      final controller = ListSmithController<int>();
      await pumpListSmith(
        tester,
        ListSmith.async(
          fetchPage: server.offsetLateFetcher,
          itemIdGetter: (item) => item,
          controller: controller,
          itemBuilder: (_, item, _) => Text('item $item'),
        ),
      );
      await drain(tester);

      final refreshFuture = controller.refresh();
      await drain(tester);
      await controller.reset(); // cuts in, and its page 0 lands
      await drain(tester);
      await release(tester, [failingHoldCompleter]);
      await refreshFuture;

      check(find.text('item 1').evaluate()).length.equals(1);
      check(find.byType(NeutralErrorIndicator).evaluate()).isEmpty;
    });

    scenarioWidgets('a depth reload does not commit over a list that moved on under it', (
      tester,
    ) async {
      final holdCompleter = Completer<void>();
      final source = stampedSource(
        holdFor: (_, attempt) => attempt != 2 ? null : holdCompleter.future,
      );
      final controller = ListSmithController();

      await pumpStamped(tester, source, controller: controller);
      await drain(tester, frames: 12);
      check(shown(tester)).deepEquals([1, 1001, 2001]);

      final refreshFuture = controller.refresh();
      await drain(tester);
      await pumpStamped(tester, source, controller: controller, query: 'x');
      await settle(tester);
      await drain(tester, frames: 12);
      // Premise: the query change restarted the stream and it loaded, while the reload still hangs.
      check(shown(tester)).deepEquals([3, 1003, 2003]);

      holdCompleter.complete();
      await tester.idle();
      await drain(tester, frames: 12);
      await refreshFuture;

      check(shown(tester)).deepEquals([3, 1003, 2003]);
    });

    scenarioWidgets("a superseded depth reload leaves the new stream's first page alone", (
      tester,
    ) async {
      final reloadHoldCompleter = Completer<void>();
      final firstPageHoldCompleter = Completer<void>();
      final source = stampedSource(
        holdFor: (pageIndex, attempt) => switch ((pageIndex, attempt)) {
          (_, 2) => reloadHoldCompleter.future,
          (0, 3) => firstPageHoldCompleter.future,
          _ => null,
        },
      );
      final controller = ListSmithController();

      await pumpStamped(tester, source, controller: controller);
      await drain(tester, frames: 12);
      final refreshFuture = controller.refresh();
      await drain(tester);
      await pumpStamped(tester, source, controller: controller, query: 'x');
      await settle(tester);
      // Premise: the list is cleared and the new stream's page 0 is out there, held.
      check(shown(tester)).isEmpty;

      // The reload lands first, and its commit mustn't cancel that page 0, or stale rows stay for good.
      reloadHoldCompleter.complete();
      await tester.idle();
      await drain(tester);
      firstPageHoldCompleter.complete();
      await tester.idle();
      await drain(tester, frames: 12);
      await refreshFuture;

      check(shown(tester)).deepEquals([3, 1003, 2003]);
    });

    scenarioWidgets('a refresh that meets a superseded reload starts its own', (tester) async {
      final holdCompleter = Completer<void>();
      final source = stampedSource(
        holdFor: (_, attempt) => attempt != 2 ? null : holdCompleter.future,
      );
      final controller = ListSmithController();

      await pumpStamped(tester, source, controller: controller);
      await drain(tester, frames: 12);
      final firstReloadFuture = controller.refresh();
      await drain(tester);
      await pumpStamped(tester, source, controller: controller, query: 'x');
      await settle(tester);
      await drain(tester, frames: 12);
      check(shown(tester)).deepEquals([3, 1003, 2003]);

      final before = source.log.length;
      final secondReloadFuture = controller.refresh();
      await drain(tester, frames: 12);
      // A live reload would have been joined. A stale one is not worth joining: nothing it does lands.
      check(source.log.skip(before).where((entry) => entry.endsWith(':refresh')).length).equals(3);

      holdCompleter.complete();
      await tester.idle();
      await drain(tester, frames: 12);
      await (firstReloadFuture, secondReloadFuture).wait;

      check(shown(tester)).deepEquals([4, 1004, 2004]);
    });

    scenarioWidgets('a superseded reload stops asking for the pages it had left', (tester) async {
      final holdCompleter = Completer<void>();
      final source = stampedSource(
        holdFor: (pageIndex, attempt) =>
            (pageIndex, attempt) != (0, 2) ? null : holdCompleter.future,
      );
      final controller = ListSmithController();

      await pumpStamped(
        tester,
        source,
        controller: controller,
        reload: const ReloadToCurrentDepth(),
      );
      await drain(tester, frames: 12);
      final refreshFuture = controller.refresh();
      await drain(tester);
      await pumpStamped(
        tester,
        source,
        controller: controller,
        reload: const ReloadToCurrentDepth(),
        query: 'x',
      );
      await settle(tester);
      await drain(tester, frames: 12);

      holdCompleter.complete();
      await tester.idle();
      await drain(tester, frames: 12);
      await refreshFuture;

      // Page 0 was in flight when the list moved on. Pages 1 and 2 were never asked for.
      check(source.log.where((entry) => entry.endsWith(':refresh'))).deepEquals(['0#2:refresh']);
      check(shown(tester)).deepEquals([3, 1002, 2002]);
    });

    scenarioWidgets('a superseded withSignal reload stops asking too', (tester) async {
      // A signal source reloads in order through its own loop, so that loop needs the same check.
      final holdCompleter = Completer<void>();
      final source = stampedSource(
        holdFor: (pageIndex, attempt) =>
            (pageIndex, attempt) != (0, 2) ? null : holdCompleter.future,
        isSignalBased: true,
      );
      final controller = ListSmithController();

      await pumpStamped(tester, source, controller: controller);
      await drain(tester, frames: 12);
      final refreshFuture = controller.refresh();
      await drain(tester);
      await pumpStamped(tester, source, controller: controller, query: 'x');
      await settle(tester);
      await drain(tester, frames: 12);

      holdCompleter.complete();
      await tester.idle();
      await drain(tester, frames: 12);
      await refreshFuture;

      check(source.log.where((entry) => entry.endsWith(':refresh'))).deepEquals(['0#2:refresh']);
      check(shown(tester)).deepEquals([3, 1002, 2002]);
    });

    scenarioWidgets('a depth reload finishing after the list is gone stays silent', (tester) async {
      final holdCompleter = Completer<void>();
      final source = stampedSource(
        holdFor: (_, attempt) => attempt != 2 ? null : holdCompleter.future,
      );
      final controller = ListSmithController();

      await pumpStamped(tester, source, controller: controller);
      await drain(tester, frames: 12);
      final refreshFuture = controller.refresh();
      await drain(tester);

      await pumpListSmith(tester, const SizedBox.shrink());
      holdCompleter.complete();
      await tester.idle();
      await drain(tester);
      await refreshFuture;

      check(tester.takeException()).isNull;
    });
  });
}
