import 'package:meta/meta.dart';

import '../enums/cache_action.dart';
import '../enums/search_view.dart';
import '../models/search.dart';
import '../models/search_page_fetcher.dart';
import 'search_cache_policy_resolver_extension.dart';

/// Maps a [Search] and a committed query to what the list shows and runs.
@internal
extension SearchResolverExtension<T extends Object> on Search<T> {
  /// The action for a move from [wasSearching] to [isSearching]. Search taken away lands like a cleared
  /// query: on the kept feed if there is one.
  CacheAction cacheActionFor({required bool wasSearching, required bool isSearching}) =>
      switch (this) {
        AsyncSearch(:final cachePolicy) => cachePolicy.actionFor(
          wasSearching: wasSearching,
          isSearching: isSearching,
        ),
        NoSearch() => .restoreNormal,
      };

  /// What this search makes of a committed [query].
  SearchView viewFor(String query) => switch (this) {
    AsyncSearch() when query.isNotEmpty => .results,
    AsyncSearch() || NoSearch() => .feed,
  };

  /// The fetcher this search's results come from, null for one that fetches none.
  SearchPageFetcher<T>? get resultsFetcher => switch (this) {
    AsyncSearch<T>(:final fetchPage) => fetchPage,
    NoSearch() => null,
  };
}
