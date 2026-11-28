part of '../search.dart';

/// Search over the rows the list holds: the committed query filters them with [searchBy] and fetches
/// nothing, so drafts and edits are matched as they show.
final class const LocalSearch<T extends Object>({
  /// Whether a row matches the committed query.
  required final SyncSearchPredicate<T> searchBy,
}) extends Search<T> {
  /// Creates it.
  this;

  // Structurally covered by to_string_test.dart.
  // coverage:ignore-start
  @override
  String toString() => 'LocalSearch()';
  // coverage:ignore-end
}
