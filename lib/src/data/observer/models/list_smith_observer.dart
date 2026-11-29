// No-op defaults are the design: a subclass overrides only what it cares about.
// ignore_for_file: no-empty-block

/// @docImport '/src/data/control/control.dart';
/// @docImport '/src/data/search/search.dart';
/// @docImport '/src/widgets/list_smith.dart';
library;

import 'dart:developer' as developer;

import '/src/data/pagination/pagination.dart';

part 'sinks/logging_list_smith_observer.dart';

/// Lifecycle sink for a [ListSmith.async] list: logging, telemetry, analytics.
///
/// Pass it as `ListSmith.async(observer: ...)`. Every method has a no-op default, so override only what
/// you care about. [LoggingListSmithObserver] is the ready-made one.
///
/// ```dart
/// final class _MyObserver extends ListSmithObserver {
///   const _MyObserver(this._log);
///   final void Function(String) _log;
///
///   @override
///   void onError(Exception exception, StackTrace stackTrace) => _log('list load failed: $exception');
/// }
/// ```
///
/// Callbacks run synchronously on the fetch, reload and query-commit paths, never during `build`, so
/// keep them cheap or you stall the list. Async only: a `.sync` list has nothing to watch.
abstract base class const ListSmithObserver() {
  /// Const default constructor.
  this;

  /// A page came back, before it reaches the list. [pageIndex] is 0-based.
  ///
  /// An empty page still fires. Whether that's the end is the end policy's call.
  void onPageLoaded(int pageIndex, int itemCount, {required bool isSearchMode}) {}

  // An empty default.
  // coverage:ignore-start
  /// A page fetch threw [exception], even one the list moved on from and so never shows. An [Error]
  /// never comes here: it's a bug, so it goes on to the app.
  void onError(Exception exception, StackTrace stackTrace) {}
  // coverage:ignore-end

  /// A reload started, before any of its pages is asked for. [trigger] is what those pages report.
  ///
  /// Joining a reload already running fires nothing, and neither does a restored cached feed unless
  /// it owes a reload asked while searching.
  void onReload(FetchTrigger trigger) {}

  /// A search [query] took effect, after trimming, gating and debounce. Empty means back to the feed.
  ///
  /// Fires on a change, a `search:` of another kind included, and on every [ListSmithController.search],
  /// not on the query a list starts with.
  void onQueryCommitted(String query) {}

  /// The list went from its feed to a search's fetched results, or back. A [LocalSearch] only filters
  /// the feed, so it never fires this. Every query change, one search swapping for another included,
  /// goes to [onQueryCommitted].
  void onSearchModeChanged({required bool isSearchMode}) {}
}
