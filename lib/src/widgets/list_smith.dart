import 'package:flutter/widgets.dart';

import '/src/data/control/control.dart';
import '/src/data/edits/edits.dart';
import '/src/data/grouping/grouping.dart';
import '/src/data/observer/observer.dart';
import '/src/data/pagination/pagination.dart';
import '/src/data/presentation/presentation.dart';
import '/src/data/refresh/refresh.dart';
import '/src/data/search/search.dart';
import '/src/data/source/source.dart';
import 'async_list_view/async_list_view.dart';
import 'sync_list_view.dart';

/// A list that handles async pagination and pull-to-refresh, or sync in-memory search.
///
/// Owns the scrollable and the pager, so you pass data, an [ItemBuilder] and config, never a `ListView`
/// or a paging controller. Every visible surface has a neutral widgets-layer default, so it drops into
/// a Material, Cupertino or bespoke app without dragging in a look you didn't choose.
///
/// [ListSmith.async] paginates over a [PageFetcher], and searches too when given an [AsyncSearch] or a
/// [LocalSearch]. [ListSmith.sync] filters an in-memory list with a [SyncSearchPredicate]. A parameter
/// meant for one mode is never silently inert on the other.
class ListSmith<T extends Object> extends StatelessWidget {
  final ListSource<T> _source;

  /// Builds the widget for each item.
  final ItemBuilder<T> itemBuilder;

  /// Builds the separator between items. Null for none.
  final IndexedWidgetBuilder? separatorBuilder;

  /// Builds the surface shown when the source has no items, sized to the list. Null uses the neutral
  /// default. On the constructor rather than in [surfaces], because every list has an empty state.
  final WidgetBuilder? emptyBuilder;

  /// The async-only override surfaces: page loading and error, end-of-list footer.
  final AsyncListSurfaces surfaces;

  /// Lifecycle events for logging or telemetry. Null is silent. Async only, like [surfaces].
  final ListSmithObserver? observer;

  /// Drives the list from code. Null leaves it to gestures. Async only.
  final ListSmithController<T>? controller;

  /// The current search query, yours to own and pass in. Trimmed, then gated by [minSearchLength].
  final String query;

  /// Minimum trimmed [query] length before a search runs. Below it the query counts as empty. Set on
  /// the search for [ListSmith.async], and a [ListSmithController.search] call can pass its own.
  final int minSearchLength;

  /// How long to wait after [query] changes before it takes effect. [Duration.zero] is immediate. Set
  /// on the search for [ListSmith.async], and a [ListSmithController.search] call can pass its own.
  final Duration searchDebounce;

  /// Builds the surface shown when a search matches nothing, sized to the list. Null uses the neutral
  /// default.
  final NoResultsBuilder? noResultsBuilder;

  /// Scroll and layout configuration for the underlying scrollable.
  final ListScrollConfig scroll;

  /// Splits the list into sections. [NoGrouping] (the default) renders it flat. See [Grouping.by].
  final Grouping<T> grouping;

  /// Creates an async, paginated list driven by [fetchPage], searchable via [search].
  ///
  /// [fetchPage] gets a [PageRequest] and returns that page's items, and [itemIdGetter] tells them
  /// apart.
  ///
  /// [shouldKeepPosition] keeps the row the user is reading in place when rows above it change, or when
  /// the refresh indicator closes while the list is scrolled away. Turn it off if your app keeps its
  /// own scroll position.
  ///
  /// 2 pairings are asserted: a non-empty [query] needs a search, [AsyncSearch] or [LocalSearch], and a
  /// signal-reading end policy needs `withSignal` fetchers on both the feed and the search.
  new async({
    required PageFetcher<T> fetchPage,
    required ItemIdGetter<T> itemIdGetter,
    required this.itemBuilder,
    int pageSize = 20,
    Refresh refresh = const PullToRefresh(),
    PaginationEndPolicy endPolicy = const StopOnEmptyPagesPolicy(),
    EmptyPageBehaviour onEmptyPage = const ShowEmptySurface(),
    Search<T> search = const NoSearch(),
    EditTransition editTransition = const NoEditTransition(),
    ItemOrder<T> order = const UnknownOrder(),
    bool shouldKeepPosition = true,
    this.query = '',
    @Deprecated('Pass it to AsyncSearch or LocalSearch instead.') int? minSearchLength,
    @Deprecated('Pass it to AsyncSearch or LocalSearch instead.') Duration? searchDebounce,
    this.surfaces = const AsyncListSurfaces(),
    this.scroll = const ListScrollConfig(),
    Grouping<T>? grouping,
    this.emptyBuilder,
    this.noResultsBuilder,
    this.observer,
    this.controller,
    this.separatorBuilder,
    super.key,
  }) : assert(
         search is! NoSearch || query.isEmpty,
         'A query was set without search. Pass search: AsyncSearch(...) or LocalSearch(...) to turn '
         'it on.',
       ),
       assert(
         !endPolicy.requiresSignal || fetchPage.signalKind != .none,
         'This end policy needs a signal-reporting fetcher. Build fetchPage with PageFetcher.withSignal.',
       ),
       assert(
         !endPolicy.requiresSignal ||
             search is! AsyncSearch<T> ||
             search.fetchPage.signalKind != .none,
         'This end policy needs a signal-reporting search fetcher. Build the AsyncSearch fetcher with SearchPageFetcher.withSignal.',
       ),
       minSearchLength = minSearchLength ?? search.minSearchLength,
       searchDebounce = searchDebounce ?? search.searchDebounce,
       grouping = grouping ?? NoGrouping<T>(),
       _source = AsyncSource(
         fetchPage: fetchPage,
         pageSize: pageSize,
         endPolicy: endPolicy,
         onEmptyPage: onEmptyPage,
         refresh: refresh,
         search: search,
         itemIdGetter: itemIdGetter,
         editTransition: editTransition,
         order: order,
         shouldKeepPosition: shouldKeepPosition,
       );

  /// Creates a sync, in-memory searchable list over [items].
  ///
  /// [items] is only read again when you pass a new list, so pass a copy with each change. Editing the
  /// one you passed shows nothing, and is an error in debug.
  ///
  /// [searchBy] is required: there's nothing to paginate or refresh over in-memory data, so search is
  /// the whole point. [searchDebounce] defaults to zero, an in-memory filter being instant.
  ///
  /// [itemIdGetter] tells the items apart, so each row keeps its state as rows come and go. Always pass
  /// it: a later release requires it. Without it, rows follow their position, and the position isn't
  /// kept. Each item needs its own id: a repeat shows only its 1st item, and is reported in debug.
  ///
  /// [shouldKeepPosition] keeps the row the user is reading in place when rows above it change. It's on
  /// whenever [itemIdGetter] is given, which it needs. Turn it off if your app keeps its own scroll
  /// position.
  new sync({
    required Iterable<T> items,
    required SyncSearchPredicate<T> searchBy,
    required this.itemBuilder,
    ItemIdGetter<T>? itemIdGetter,
    bool? shouldKeepPosition,
    this.query = '',
    this.minSearchLength = 0,
    this.searchDebounce = .zero,
    this.scroll = const ListScrollConfig(),
    Grouping<T>? grouping,
    this.emptyBuilder,
    this.noResultsBuilder,
    this.separatorBuilder,
    super.key,
  }) : surfaces = const AsyncListSurfaces(),
       observer = null,
       controller = null,
       assert(
         itemIdGetter != null || shouldKeepPosition != true,
         'Keeping the position needs itemIdGetter.',
       ),
       grouping = grouping ?? NoGrouping<T>(),
       _source = SyncSource(
         items: items,
         searchBy: searchBy,
         shouldKeepPosition: shouldKeepPosition ?? itemIdGetter != null,
         itemIdGetter: itemIdGetter,
       );

  @override
  Widget build(BuildContext context) => switch (_source) {
    final AsyncSource<T> source => AsyncListView<T>(
      source: source,
      itemBuilder: itemBuilder,
      grouping: grouping,
      separatorBuilder: separatorBuilder,
      query: query,
      minSearchLength: minSearchLength,
      searchDebounce: searchDebounce,
      emptyBuilder: emptyBuilder,
      noResultsBuilder: noResultsBuilder,
      surfaces: surfaces,
      scrollConfig: scroll,
      observer: observer,
      controller: controller,
    ),
    final SyncSource<T> source => SyncListView<T>(
      source: source,
      query: query,
      minSearchLength: minSearchLength,
      searchDebounce: searchDebounce,
      itemBuilder: itemBuilder,
      grouping: grouping,
      separatorBuilder: separatorBuilder,
      emptyBuilder: emptyBuilder,
      noResultsBuilder: noResultsBuilder,
      scrollConfig: scroll,
    ),
  };
}
