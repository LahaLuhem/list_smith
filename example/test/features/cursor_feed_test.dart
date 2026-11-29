import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/support.dart';

void main() {
  feature('Cursor feed demo', () {
    scenarioWidgets('the cursor feed pages on from where the last page ended', (tester) async {
      await openDemo(tester, 'Cursor feed', surfaceSize: tallSurfaceSize);
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

      await tester.drag(find.text('Item 1'), const Offset(0, -800));
      await drain(tester, frames: 8, step: const Duration(milliseconds: 300));

      check(find.text('Item 21').evaluate()).length.equals(1);
    });
  });
}
