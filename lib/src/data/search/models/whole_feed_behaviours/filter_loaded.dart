part of '../whole_feed_behaviour.dart';

/// A query on a whole feed filters its rows with [searchBy], as a [LocalSearch] does, and fetches
/// until then. Which one answers depends on how much is loaded, so match as the server does.
final class const FilterLoaded<T extends Object>({
  /// Whether a row matches the committed query.
  required final SyncSearchPredicate<T> searchBy,
}) extends WholeFeedBehaviour<T> {
  /// Creates it.
  this;

  @override
  String toString() => 'FilterLoaded()';
}
