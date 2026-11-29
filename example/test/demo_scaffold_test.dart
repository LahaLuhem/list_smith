import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:list_smith_example/app/theme_scope.dart';
import 'package:list_smith_example/features/core/widgets/demo_scaffold.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:platform_adaptive_widgets/platform_adaptive_widgets.dart' show PlatformApp;

import 'support/support.dart';

void main() {
  feature('Demo scaffold', () {
    scenarioWidgets('with the keyboard up, the controls scroll so the list still shows', (
      tester,
    ) async {
      await _pumpScaffold(tester, keyboardHeight: 400);

      check(tester.takeException()).isNull;
      check(tester.getSize(find.byKey(_listKey)).height).isGreaterThan(0);
    });

    scenarioWidgets('with room to spare, every control shows above the list', (tester) async {
      await _pumpScaffold(tester, keyboardHeight: 0);

      check(tester.getRect(find.byKey(_lastControlKey)).bottom)
          .isLessOrEqual(tester.getRect(find.byKey(_listKey)).top);
    });
  });
}

const _listKey = Key('list');
const _lastControlKey = Key('last control');

/// A demo with 4 controls 100 tall over its list, and a footer the event log's height.
Future<void> _pumpScaffold(WidgetTester tester, {required double keyboardHeight}) async {
  await tester.binding.setSurfaceSize(const Size(800, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  tester.view.viewInsets = FakeViewPadding(bottom: keyboardHeight * tester.view.devicePixelRatio);
  addTearDown(tester.view.resetViewInsets);
  final themeModeNotifier = ValueNotifier(ThemeMode.light);
  addTearDown(themeModeNotifier.dispose);

  await tester.pumpWidget(
    PlatformApp(
      home: ThemeScope(
        notifier: themeModeNotifier,
        child: const DemoScaffold(
          title: 'Demo',
          controls: [
            SizedBox(height: 100),
            SizedBox(height: 100),
            SizedBox(height: 100),
            SizedBox(key: _lastControlKey, height: 100),
          ],
          list: SizedBox.expand(key: _listKey),
          footer: [SizedBox(height: 184)],
        ),
      ),
    ),
  );
}
