import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Icons, ThemeMode;
import 'package:platform_adaptive_widgets/platform_adaptive_widgets.dart';

import '/app/theme_scope.dart';

/// Every demo's shell. Its brightness toggle shows the neutral surfaces light and dark from any screen.
class const DemoScaffold({
  required final String title,
  required final Widget list,
  final String? hint,
  final List<Widget> controls = const [],
  final List<Widget> footer = const [],
  super.key,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final hint = this.hint;
    final themeModeNotifier = ThemeScope.of(context);

    return PlatformScaffold(
      appBarData: PlatformAppBar(
        title: Text(title),
        actions: [
          PlatformBarAction(
            label: 'Brightness',
            icon: Icon(_brightnessIcon(themeModeNotifier.value)),
            onPressed: () => themeModeNotifier.value = _nextThemeMode(themeModeNotifier.value),
          ),
        ],
      ),
      useSafeArea: true,
      body: Column(
        crossAxisAlignment: .stretch,
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (_, constraints) => Column(
                crossAxisAlignment: .stretch,
                children: [
                  if (hint != null || controls.isNotEmpty)
                    ConstrainedBox(
                      // Under the keyboard the controls scroll, rather than squeeze the list out.
                      constraints: BoxConstraints(
                        maxHeight: math.max(0, constraints.maxHeight - _minListHeight),
                      ),
                      child: SingleChildScrollView(
                        padding: const .all(16),
                        child: Column(
                          crossAxisAlignment: .stretch,
                          spacing: 8,
                          children: [if (hint != null) Text(hint), ...controls],
                        ),
                      ),
                    ),
                  Expanded(child: list),
                ],
              ),
            ),
          ),
          ...footer,
        ],
      ),
    );
  }

  static const _minListHeight = 160.0;
}

// No brightness glyphs in platform_icons, so fall back to platformValue.
IconData _brightnessIcon(ThemeMode mode) => switch (mode) {
  .system => platformValue(
    material: Icons.brightness_auto,
    cupertino: CupertinoIcons.circle_lefthalf_fill,
  ),
  .light => platformValue(material: Icons.light_mode, cupertino: CupertinoIcons.sun_max),
  .dark => platformValue(material: Icons.dark_mode, cupertino: CupertinoIcons.moon_fill),
};

ThemeMode _nextThemeMode(ThemeMode mode) => switch (mode) {
  .system => .light,
  .light => .dark,
  .dark => .system,
};
