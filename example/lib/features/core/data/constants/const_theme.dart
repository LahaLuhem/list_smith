import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoActivityIndicator, CupertinoThemeData;
import 'package:flutter/foundation.dart' show clampDouble;
import 'package:flutter/widgets.dart'
    show Brightness, BuildContext, Center, Color, Opacity, Padding, SizeTransition, Widget;
import 'package:list_smith/list_smith.dart'
    show AsyncListSurfaces, EditTransition, ListSmithRefreshState;
import 'package:material_ui/material_ui.dart' show ColorScheme, ThemeData;
import 'package:platform_adaptive_widgets/platform_adaptive_widgets.dart'
    show PlatformProgressIndicator, designLanguage;

import '../../widgets/demo_error_indicator.dart';

/// One seed colour drives a Material 3 light and dark scheme plus a matching Cupertino theme.
abstract final class ConstTheme._() {
  static const seedColor = Color(0xFF4F46E5);

  static final materialLight = ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: seedColor));

  static final materialDark = ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: seedColor, brightness: Brightness.dark),
  );

  static const motionDuration = Duration(milliseconds: 250);

  static final sizeEditTransition = EditTransition(
    duration: motionDuration,
    transitionBuilder: (child, animation) => SizeTransition(sizeFactor: animation, child: child),
  );

  static final platformSurfaces = AsyncListSurfaces(
    firstPageLoadingBuilder: (_) => const Center(child: PlatformProgressIndicator()),
    newPageLoadingBuilder: (_) => const Padding(
      padding: .all(16),
      child: Center(child: PlatformProgressIndicator()),
    ),
    firstPageErrorBuilder: (_, exception, onRetry) =>
        DemoErrorIndicator(exception: exception, onRetry: onRetry),
    newPageErrorBuilder: (_, exception, onRetry) =>
        DemoErrorIndicator(exception: exception, onRetry: onRetry, isCompact: true),
    reloadErrorBuilder: (_, exception, onRetry) => DemoErrorIndicator(
      exception: exception,
      onRetry: onRetry,
      heading: "Couldn't refresh",
      isCompact: true,
    ),
  );

  static Widget platformRefreshIndicator(BuildContext _, ListSmithRefreshState state) {
    final progress = clampDouble(state.value, 0, 1);

    return Center(
      child: switch (designLanguage) {
        .material => Opacity(opacity: progress, child: const PlatformProgressIndicator()),
        // Ticks in with the pull, as iOS's own refresh control does.
        .cupertino => switch (state.phase) {
          .dragging || .armed => CupertinoActivityIndicator.partiallyRevealed(progress: progress),
          .refreshing || .settling => const CupertinoActivityIndicator(),
        },
      },
    );
  }

  /// A `null` [brightness] follows the device.
  static CupertinoThemeData cupertino(Brightness? brightness) =>
      CupertinoThemeData(brightness: brightness, primaryColor: seedColor);
}
