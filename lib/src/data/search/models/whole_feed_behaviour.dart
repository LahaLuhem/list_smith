/// @docImport 'search.dart';
library;

import '../typedefs/sync_search_predicate.dart';

part 'whole_feed_behaviours/fetch_results.dart';
part 'whole_feed_behaviours/filter_loaded.dart';

/// What an [AsyncSearch] query does once the list holds its whole feed, loaded to where the data ends
/// rather than a page cap. [FetchResults] (the default) still fetches, [FilterLoaded] filters instead.
sealed class const WholeFeedBehaviour<T extends Object>() {
  /// Const base constructor.
  this;
}
