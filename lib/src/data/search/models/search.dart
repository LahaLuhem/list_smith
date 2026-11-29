/// @docImport '/src/data/control/control.dart';
/// @docImport '/src/widgets/list_smith.dart';
library;

import '../typedefs/sync_search_predicate.dart';
import 'search_cache_policy.dart';
import 'search_page_fetcher.dart';
import 'whole_feed_behaviour.dart';

part 'searches/async_search.dart';
part 'searches/local_search.dart';
part 'searches/no_search.dart';

/// Whether an async list is searchable, and how search behaves.
///
/// [NoSearch] (the default) is a plain paginated list. [AsyncSearch] fetches results for a query and
/// [LocalSearch] filters the rows the list holds, each with its own settings, so none can be set on
/// a list that doesn't search. [ListSmith.async] only: a `.sync` list is search by definition and takes
/// its predicate directly.
sealed class const Search<T extends Object>() {
  /// Const base constructor.
  this;
}
