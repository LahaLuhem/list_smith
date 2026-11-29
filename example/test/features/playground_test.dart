import 'package:checks/checks.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/support.dart';

void main() {
  feature('Playground demo', () {
    scenarioOutlineWidgets<({AsyncValueSetter<WidgetTester> turnKnob, Finder shownFinder})>(
      'a playground knob read only as the list is built gives a fresh list that uses it',
      examples: {
        'page size, up to 40': (
          turnKnob: (tester) => tester.drag(knobSliderFinder('Page size'), const Offset(1000, 0)),
          shownFinder: find.text('Item 41'),
        ),
        // The empty 1st page then ends the list.
        'empty pages before end, down to 1': (
          turnKnob: (tester) =>
              tester.drag(knobSliderFinder('Empty pages before end'), const Offset(-1000, 0)),
          shownFinder: find.text('No items'),
        ),
        'page past empty pages, off': (
          turnKnob: (tester) => tester.tap(knobSwitchFinder('Page past empty pages')),
          shownFinder: find.text('No items'),
        ),
      },
      outline: (tester, example) async {
        await openDemo(tester, 'Playground', surfaceSize: tallSurfaceSize);
        // Page 0 is empty, so the list pages past it to page 1.
        await drain(tester, frames: 12, step: const Duration(milliseconds: 300));
        check(find.text('Item 21').evaluate()).length.equals(1);

        await example.turnKnob(tester);
        await drain(tester, frames: 12, step: const Duration(milliseconds: 300));

        check(find.text('Item 21').evaluate()).isEmpty;
        check(example.shownFinder.evaluate()).length.equals(1);
      },
    );
  });
}
