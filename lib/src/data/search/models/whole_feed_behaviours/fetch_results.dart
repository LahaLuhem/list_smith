part of '../whole_feed_behaviour.dart';

/// Every query fetches results, however much of the feed is loaded. The default.
final class const FetchResults() extends WholeFeedBehaviour<Never> {
  /// Creates it.
  this;

  @override
  String toString() => 'FetchResults()';
}
