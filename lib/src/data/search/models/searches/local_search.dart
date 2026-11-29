part of '../search.dart';

/// Search over the rows the list holds: the committed query filters them with [searchBy] on the
/// device, so drafts and edits are matched as they show. The query never reaches the server.
///
/// Rows not loaded yet stay out, unless [shouldLoadMore] is on.
final class const LocalSearch<T extends Object>({
  /// Whether a row matches the committed query.
  required final SyncSearchPredicate<T> searchBy,

  /// How long typing waits to settle before the query filters. None by default, since a filter sends
  /// no request. A [ListSmithController.search] call can pass its own.
  final Duration searchDebounce = .zero,

  /// Minimum trimmed query length before the rows filter. Below it the query counts as empty. A
  /// [ListSmithController.search] call can pass its own.
  final int minSearchLength = 0,

  /// Whether the list keeps loading the feed's pages under a query, as it does without one, to reach
  /// rows not loaded yet. Off by default, since a rare query on a long feed could read all of it.
  final bool shouldLoadMore = false,
}) extends Search<T> {
  /// Creates it.
  this;

  @override
  String toString() =>
      'LocalSearch('
      'searchDebounce: $searchDebounce, '
      'minSearchLength: $minSearchLength, '
      'shouldLoadMore: $shouldLoadMore'
      ')';
}
