part of '../search.dart';

/// Async search on: a non-empty query switches the list to results fetched by [fetchPage].
///
/// [cachePolicy] decides what happens to the feed while you search. A clean reload each way by default.
final class const AsyncSearch<T extends Object>({
  /// Fetches each page of results for the committed query, unless a [ListSmithController.search] call
  /// passed its own.
  required final SearchPageFetcher<T> fetchPage,

  /// What happens to cached items when the list enters or leaves search. Defaults to [ReplaceCachePolicy].
  final SearchCachePolicy cachePolicy = const ReplaceCachePolicy(),

  /// How long typing waits to settle before the query takes effect, so a keystroke isn't a request. A
  /// [ListSmithController.search] call can pass its own.
  final Duration searchDebounce = const Duration(milliseconds: 300),

  /// Minimum trimmed query length before a search runs. Below it the query counts as empty. A
  /// [ListSmithController.search] call can pass its own.
  final int minSearchLength = 0,

  /// What a query does once the list holds its whole feed. [FetchResults] (the default) fetches
  /// anyway, [FilterLoaded] filters the rows held, with no request.
  final WholeFeedBehaviour<T> wholeFeedBehaviour = const FetchResults(),
}) extends Search<T> {
  /// Creates it.
  this;

  @override
  String toString() =>
      'AsyncSearch('
      'cachePolicy: $cachePolicy, '
      'searchDebounce: $searchDebounce, '
      'minSearchLength: $minSearchLength, '
      'wholeFeedBehaviour: $wholeFeedBehaviour'
      ')';
}
