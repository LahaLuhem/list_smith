import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith_example/features/core/widgets/event_log_panel.dart';

import 'support/support.dart';

void main() {
  feature('Event log panel', () {
    scenarioOutlineWidgets<String>(
      'Clear empties the event log',
      examples: const {'async search': 'Async search', 'cache routing': 'Cache routing'},
      outline: (tester, demoTitle) async {
        final loggedEventsFinder = find.descendant(
          of: find.byType(EventLogPanel),
          matching: find.byType(ListView),
        );

        await openDemo(tester, demoTitle, surfaceSize: tallSurfaceSize);
        await drain(tester, frames: 8, step: const Duration(milliseconds: 300));
        check(loggedEventsFinder.evaluate()).isNotEmpty;

        await tester.tap(find.text('Clear'));
        await tester.pump();

        check(loggedEventsFinder.evaluate()).isEmpty;
      },
    );
  });
}
