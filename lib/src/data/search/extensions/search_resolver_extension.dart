import 'package:meta/meta.dart';

import '../enums/cache_action.dart';
import '../enums/display_kind.dart';
import '../models/search.dart';
import '../models/search_page_fetcher.dart';
import '../models/whole_feed_behaviour.dart';
import '../typedefs/sync_search_predicate.dart';
import 'search_cache_policy_resolver_extension.dart';

/// Maps a [Search] and a committed query to what the list shows and runs.
@internal
extension SearchResolverExtension<T extends Object> on Search<T> {
  /// The action for a move from [wasSearching] to [isSearching]. A search that fetches no results lands
  /// like a cleared query: on the kept feed if there is one.
  CacheAction cacheActionFor({required bool wasSearching, required bool isSearching}) =>
      switch (this) {
        AsyncSearch(:final cachePolicy) => cachePolicy.actionFor(
          wasSearching: wasSearching,
          isSearching: isSearching,
        ),
        LocalSearch() || NoSearch() => .restoreNormal,
      };

  /// What this search makes of a committed [query], given whether the list holds its whole feed.
  DisplayKind displayKindFor(String query, {required bool isFeedWhole}) => switch (this) {
    AsyncSearch(wholeFeedBehaviour: FilterLoaded()) when query.isNotEmpty && isFeedWhole =>
      .filtered,
    AsyncSearch() when query.isNotEmpty => .results,
    LocalSearch() when query.isNotEmpty => .filtered,
    AsyncSearch() || LocalSearch() || NoSearch() => .feed,
  };

  /// How long this search lets typing settle before a query commits, none for one that takes no query.
  Duration get searchDebounce => switch (this) {
    AsyncSearch(:final searchDebounce) || LocalSearch(:final searchDebounce) => searchDebounce,
    NoSearch() => .zero,
  };

  /// The shortest trimmed query this search runs, none for one that takes no query.
  int get minSearchLength => switch (this) {
    AsyncSearch(:final minSearchLength) || LocalSearch(:final minSearchLength) => minSearchLength,
    NoSearch() => 0,
  };

  /// The fetcher this search's results come from, null for one that fetches none.
  SearchPageFetcher<T>? get resultsFetcher => switch (this) {
    AsyncSearch<T>(:final fetchPage) => fetchPage,
    LocalSearch() || NoSearch() => null,
  };

  /// What this search filters the rows it holds by, and whether the list loads no more pages under
  /// that filter. Null for one that filters none.
  ({SyncSearchPredicate<T> predicate, bool holdsPaging})? get filter => switch (this) {
    LocalSearch<T>(:final searchBy, :final shouldLoadMore) => (
      predicate: searchBy,
      holdsPaging: !shouldLoadMore,
    ),
    // Pages on, so a feed that stops being whole fills in again before its end shows.
    AsyncSearch<T>(wholeFeedBehaviour: FilterLoaded<T>(:final searchBy)) => (
      predicate: searchBy,
      holdsPaging: false,
    ),
    AsyncSearch() || NoSearch() => null,
  };
}
