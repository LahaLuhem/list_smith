import 'package:checks/checks.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoTheme;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Theme;

import '../support/support.dart';

void main() {
  feature('Example hub', () {
    scenarioWidgets('home lists the demos, and the basic feed loads its items', (tester) async {
      await pumpExampleApp(tester);

      check(find.text('Basic feed').evaluate()).length.equals(1);

      await tester.tap(find.text('Basic feed'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      check(find.text('Item 1').evaluate()).length.equals(1);
    });

    scenarioOutlineWidgets<
      ({TargetPlatform platform, Brightness Function(BuildContext context) brightnessOf})
    >(
      'the brightness toggle cycles light, then dark, then back to following the device',
      examples: {
        'Material': (platform: .android, brightnessOf: (context) => Theme.of(context).brightness),
        'Cupertino': (platform: .iOS, brightnessOf: CupertinoTheme.brightnessOf),
      },
      outline: (tester, example) async {
        // On the hub, the app bar's only icon.
        final toggleFinder = find.descendant(
          of: find.byType(NavigationToolbar),
          matching: find.byType(Icon),
        );
        Brightness shownBrightness() =>
            example.brightnessOf(tester.element(find.text('Basic feed')));

        debugDefaultTargetPlatformOverride = example.platform;
        tester.platformDispatcher.platformBrightnessTestValue = .dark;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        await pumpExampleApp(tester);

        final shownBrightnesses = [shownBrightness()];
        for (var tap = 0; tap < 3; tap++) {
          await tester.tap(toggleFinder);
          await drain(tester, frames: 3, step: const Duration(milliseconds: 100));
          shownBrightnesses.add(shownBrightness());
        }
        tester.platformDispatcher.platformBrightnessTestValue = .light;
        await drain(tester, frames: 3, step: const Duration(milliseconds: 100));
        shownBrightnesses.add(shownBrightness());
        debugDefaultTargetPlatformOverride = null;

        // The last turns light with the device.
        check(shownBrightnesses).deepEquals([
          Brightness.dark,
          Brightness.light,
          Brightness.dark,
          Brightness.dark,
          Brightness.light,
        ]);
      },
    );
  });
}
