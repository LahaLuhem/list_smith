part of '../search.dart';

/// Search over the rows the list holds: the committed query filters them with [searchBy] and fetches
/// nothing, so drafts and edits are matched as they show.
///
/// While nothing loaded matches, the list keeps loading pages, so a rare query on a long feed can read
/// all of it. A feed like that wants [AsyncSearch].
final class const LocalSearch<T extends Object>({
  /// Whether a row matches the committed query.
  required final SyncSearchPredicate<T> searchBy,

  /// How long typing waits to settle before the query filters. None by default, since a filter sends
  /// no request. A [ListSmithController.search] call can pass its own.
  final Duration searchDebounce = .zero,

  /// Minimum trimmed query length before the rows filter. Below it the query counts as empty. A
  /// [ListSmithController.search] call can pass its own.
  final int minSearchLength = 0,
}) extends Search<T> {
  /// Creates it.
  this;

  @override
  String toString() =>
      'LocalSearch('
      'searchDebounce: $searchDebounce, '
      'minSearchLength: $minSearchLength'
      ')';
}
