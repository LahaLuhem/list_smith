part of '../search.dart';

/// No search: a plain paginated feed. The default. Pass an [AsyncSearch] or a [LocalSearch] to turn
/// search on.
final class const NoSearch() extends Search<Never> {
  /// Creates it.
  this;

  @override
  String toString() => 'NoSearch()';
}
