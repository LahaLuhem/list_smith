part of '../refresh.dart';

/// Pull-to-refresh on, the default: a pull past the threshold reloads the list, from the 1st page unless
/// [reload] says otherwise. Short content takes a pull too, whatever the scroll setup.
final class const PullToRefresh({
  /// Draws the indicator, built only mid-pull. Null uses the neutral default.
  final RefreshIndicatorBuilder? indicatorBuilder,

  /// The room the indicator gets along the scroll axis, which is also how far a full pull moves the list.
  /// Defaults to `64`.
  final double indicatorExtent = 64,

  /// What the pull does to the pages loaded: [ResetToFirstPage] (the default) reads page 1 again and
  /// shows just that, [ReloadToCurrentDepth] re-reads them all, as any pull under a filter does.
  final Reload reload = const ResetToFirstPage(),

  /// The surfaces shown instead of the rows that a pull still refreshes. The rows always take one and the
  /// loader never does. Defaults to both, so a pull retries an error or asks an empty list again.
  final Set<PullableSurface> pullableSurfaces = const {.error, .empty},
}) extends Refresh {
  /// Creates it.
  this : assert(indicatorExtent > 0, 'indicatorExtent must be positive.');

  /// Always-scrollable, so short content can still be pulled. Below the app's physics in the chain, so a
  /// [NeverScrollableScrollPhysics] there still wins.
  @internal
  @override
  ScrollPhysics scrollPhysics(ListScrollConfig scrollConfig) =>
      scrollConfig.physics?.applyTo(const AlwaysScrollableScrollPhysics()) ??
      const AlwaysScrollableScrollPhysics();

  @internal
  @override
  bool takesPull(PagingStatus status) => switch (status) {
    .loadingFirstPage => false,
    .firstPageError => pullableSurfaces.contains(PullableSurface.error),
    .noItemsFound => pullableSurfaces.contains(PullableSurface.empty),
    .ongoing || .subsequentPageError || .completed => true,
  };

  @override
  String toString() =>
      'PullToRefresh('
      'indicatorExtent: $indicatorExtent, '
      'reload: $reload, '
      'pullableSurfaces: $pullableSurfaces'
      ')';
}
