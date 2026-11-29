import 'package:meta/meta.dart';

/// What a committed query shows, as its search decides.
@internal
enum DisplayKind() {
  /// The feed: no query, or a search that takes none.
  feed,

  /// A search's results, fetched for the query.
  results,

  /// The feed, filtered by the query.
  filtered;

  /// Whether the pages are a search's results, which keep the server's order and take no new item.
  bool get isResults => this == results;

  /// Whether a query shows, so an empty list gets the no-results surface.
  bool get showsQuery => this != feed;
}
