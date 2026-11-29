/// @docImport 'list_smith.dart';
library;

import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show AsyncValueSetter, kDebugMode;
import 'package:flutter/widgets.dart';
import 'package:meta/meta.dart';
import 'package:multi_value_listenable_builder_typed/multi_value_listenable_builder_typed.dart';

import '/src/data/control/control.dart';
import '/src/data/edits/edits.dart';
import '/src/data/grouping/grouping.dart';
import '/src/data/observer/observer.dart';
import '/src/data/pagination/pagination.dart';
import '/src/data/presentation/presentation.dart';
import '/src/data/refresh/refresh.dart';
import '/src/data/search/search.dart';
import '/src/data/source/source.dart';
import '/src/utils/query_debouncer.dart';
import '/src/utils/report_bad_data.dart';
import '/src/utils/tripwire.dart';
import 'paged_view.dart';
import 'refresh_binding.dart';
import 'reload_error_motion.dart';
import 'row_transitions_notifier.dart';

/// The async engine behind [ListSmith.async]: owns the paging state and every fetch into it, wires
/// pull-to-refresh, and runs feed and search as 2 views on that one state.
@internal
class const AsyncListView<T extends Object>({
  /// The fetchers, end policy and search cache policy.
  required final AsyncSource<T> source,

  /// Builds the widget for each item.
  required final ItemBuilder<T> itemBuilder,

  /// Splits the visible items into sections. [NoGrouping] (the default) renders a flat list.
  required final Grouping<T> grouping,

  /// The current search query. Empty, or shorter than [minSearchLength], runs the feed.
  required final String query,

  /// Minimum trimmed query length before a search runs. Below it the query counts as empty.
  required final int minSearchLength,

  /// How long to wait after [query] changes before it takes effect. [Duration.zero] is immediate.
  required final Duration searchDebounce,

  /// The async-only override surfaces: page loading and error, end-of-list footer.
  required final AsyncListSurfaces surfaces,

  /// Scroll and layout configuration for the underlying scrollable.
  required final ListScrollConfig scrollConfig,

  /// Builds the separator between items. Null for none.
  final IndexedWidgetBuilder? separatorBuilder,

  /// Builds the surface shown when the source yields no items. Null uses the neutral default.
  final WidgetBuilder? emptyBuilder,

  /// Builds the surface shown when a search matches nothing. Null uses the neutral default.
  final NoResultsBuilder? noResultsBuilder,

  /// Lifecycle events for logging or telemetry. Null is silent.
  final ListSmithObserver? observer,

  /// Drives this list from code. Null leaves it to gestures.
  final ListSmithController<T>? controller,
  super.key,
}) extends StatefulWidget {
  /// Creates it.
  this;

  @override
  State<AsyncListView<T>> createState() => _AsyncListViewState<T>();
}

class _AsyncListViewState<T extends Object>()
    extends State<AsyncListView<T>>
    with TickerProviderStateMixin
    implements ListSmithControllerHost<T> {
  late final _debouncer = QueryDebouncer(onCommitted: _onSearchCommitted);

  /// The committed search. Search mode is read off it, never off the live `search:`.
  late final ValueNotifier<_CommittedSearch<T>> _committedSearchNotifier;

  /// The pages and where the stream stands. Only the engine writes it, so a fetch starts only when the
  /// engine asks for one.
  final _pagingStateNotifier = ValueNotifier(PagingState<T>());

  /// The normal-mode stream kept aside while searching, for [KeepCachePolicy].
  _NormalSnapshot<T>? _normalSnapshot;

  /// The current stream's last end signal, fed to the end policy. Not derivable from the paging state,
  /// so it lives here: resets on refresh, and rides [_normalSnapshot] across a search toggle.
  Object? _lastPageSignal;

  /// Bumped by everything that makes in-flight work stale: a reset, a query change, a commit, dispose.
  /// Every write after an await compares against it.
  var _generation = 0;

  /// The page whose last attempt threw, so its re-fetch reports [FetchTrigger.retry]. Outlives the
  /// exception on the paging state: a depth reload's commit clears that, and the page is still a retry.
  int? _lastFailedPageIndex;

  /// Whether a row near the end already booked the next page this frame.
  var _isNextPageBooked = false;

  /// Tripped by the 1st [didChangeDependencies], which attaches the controller.
  final _attachTripwire = Tripwire();

  /// Memo for [_displayFor], keyed on the paging state, the edit counter, the committed search and,
  /// while edits are pending, the grouping. One cell, so the parts can't drift.
  ({
    PagingState<T> raw,
    int editStamp,
    _CommittedSearch<T> committedSearch,
    Grouping<T>? editGrouping,
    _Display<T> display,
  })?
  _displayMemo;

  /// Memo for [_sectionsFor], keyed on the shown state and the grouping. Its own cell, so an inline
  /// grouping doesn't re-run [_displayFor].
  ({PagingState<T> shownState, Grouping<T> grouping, Sections<T> sections})? _sectionsMemo;

  /// Memo for [_shouldAdvancePastEmpty], keyed on the display it reads. A drag asks on every update.
  ({_Display<T> display, bool shouldAdvance})? _advancePastEmptyMemo;

  final _editStoreNotifier = EditStoreNotifier<T>();

  /// The run in flight, a reload or a 1st-page load, null when there is none.
  _ReloadRun<T>? _runningReload;

  /// The rows edits are animating. Idle unless the source has an [EditTransition].
  late final _rowTransitionsNotifier = RowTransitionsNotifier<T>(vsync: this);

  /// The reload error coming and going.
  late final _reloadErrorMotion = ReloadErrorMotion(vsync: this);

  /// How far a pull pushes the list now. The refresh binding writes it, the rows hold still against it.
  final _pullExtentNotifier = ValueNotifier<double>(0);

  @override
  void initState() {
    super.initState();

    final query = QueryDebouncer.searchQueryOf(
      widget.query,
      minSearchLength: widget.minSearchLength,
    );
    _committedSearchNotifier = ValueNotifier(_CommittedSearch(query, search: widget.source.search));
    _pagingStateNotifier
      ..addListener(_dropDeadEdits)
      ..addListener(_maybeAdvancePastEmptyPage)
      ..addListener(_followReloadError);
    _editStoreNotifier.addListener(_maybeAdvancePastEmptyPage);
    // A run too, so a reload asked meanwhile meets this load instead of cutting it.
    _startRun(.initialLoad, (reloadRun) => reloadRun.reset());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    if (!_attachTripwire.trip()) return;
    // Not initState, since a held save books its draft here, which reads MediaQuery.
    widget.controller?.attach(this);
  }

  @override
  void didUpdateWidget(AsyncListView<T> oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (widget.controller != oldWidget.controller) {
      oldWidget.controller?.detach();
      widget.controller?.attach(this);
    }
    final committedSearch = _committedSearchNotifier.value;
    if (widget.source.search.displayKindFor(committedSearch.query) != committedSearch.displayKind) {
      // The search changed kind under the query, so the field's lands again under the new one.
      unawaited(_landOnField());
    } else if (widget.query != oldWidget.query) {
      _debouncer.schedule(
        widget.query,
        widget.searchDebounce,
        minSearchLength: widget.minSearchLength,
        committedQuery: committedSearch.query,
      );
    }
    // Turned off mid-animation: a leaving row would otherwise build its deleted item again.
    if (widget.source.editTransition is NoEditTransition) _rowTransitionsNotifier.settle();
  }

  @override
  void dispose() {
    _generation++; // a reload outliving the list must not write into it
    widget.controller?.detach();
    _debouncer.cancel();
    _pagingStateNotifier.dispose();
    _committedSearchNotifier.dispose();
    _editStoreNotifier.dispose();
    _rowTransitionsNotifier.dispose();
    _reloadErrorMotion.dispose();
    _pullExtentNotifier.dispose();

    super.dispose();
  }

  /// The committed results' fetcher, null on the feed. The live search's while its kind holds, else
  /// the one they were committed under.
  SearchPageFetcher<T>? get _searchFetcher {
    final committedSearch = _committedSearchNotifier.value;
    if (!committedSearch.displayKind.isResults) return null;

    return committedSearch.fetchPage ??
        widget.source.search.resultsFetcher ??
        committedSearch.search.resultsFetcher;
  }

  /// What the current mode's fetcher returns beside its items.
  SignalKind get _signalKind => _searchFetcher?.signalKind ?? widget.source.fetchPage.signalKind;

  /// Fetches the next page into the current stream, unless one is already on its way or the stream has
  /// ended. [trigger] is what a restart's 1st page reports, otherwise each page derives its own.
  /// Completes with the failure it put on the list, if any.
  Future<Exception?> _fetchNextPage({FetchTrigger? trigger}) async {
    final pageIndex = _reserveNextPage();
    if (pageIndex == null) return null;

    final generation = _generation;
    final pages = _pagingStateNotifier.value.pages ?? const [];
    final readStamp = _editStoreNotifier.value; // before the await, so a later edit is newer
    final previousSignal = !_signalKind.threadsSignal ? null : _lastPageSignal;

    try {
      final pageRead = await _readWithRereads(
        pages,
        pageIndex,
        readStamp: readStamp,
        previousSignal: previousSignal,
        trigger: trigger,
      );
      if (pageRead == null) return null;

      final (:items, :signal) = pageRead;
      _lastPageSignal = signal;
      final latestState = _pagingStateNotifier.value;
      _pagingStateNotifier.value = latestState.copyWith(
        pages: [
          ...?latestState.pages,
          LoadedPage(items: items, readStamp: readStamp, previousSignal: previousSignal),
        ],
        isLoading: false,
      );

      return null;
    } on Exception catch (exception) {
      // Only Exceptions: an Error is a bug in the fetcher, so it goes on to the app and the list waits.
      if (generation != _generation) return null;

      _pagingStateNotifier.value = _pagingStateNotifier.value.failed(exception);

      return exception;
    }
  }

  /// Marks the next page loading and returns its index. Null when none may load: unmounted, one already
  /// on its way, or past the end, which it marks.
  int? _reserveNextPage() {
    final state = _pagingStateNotifier.value;
    if (!mounted || state.isLoading || !state.hasNextPage) return null;

    final loadingState = state.loading();
    _pagingStateNotifier.value = loadingState;
    final pageIndex = _nextPageIndex(loadingState.pages);
    if (pageIndex == null) {
      _pagingStateNotifier.value = loadingState.copyWith(hasNextPage: false, isLoading: false);
    }

    return pageIndex;
  }

  /// Reads page [pageIndex], plus the rows that removals since [pages] were read shifted into the pages
  /// before it. Null once the list moved on.
  Future<({List<T> items, Object? signal})?> _readWithRereads(
    List<LoadedPage<T>> pages,
    int pageIndex, {
    required int readStamp,
    required Object? previousSignal,
    required FetchTrigger? trigger,
  }) async {
    final generation = _generation;
    // Late, since most reads have no edit to check it against.
    late final loadedItemsById = _firstItemsById(pages.expand((page) => page.items));
    final lastReadStamp = pages.lastOrNull?.readStamp ?? readStamp;
    int rereadCountFor(RemovalStamps removalStamps) => rereadPageCount(
      removalStamps.after(lastReadStamp).length,
      pageSize: widget.source.pageSize,
      maxCount: pages.length,
    );
    final removalStamps = _removalStampsSince(lastReadStamp, () => loadedItemsById);
    // A removal still out can reach the server between 2 reads sent together, so the page goes 1st.
    final isRemovalOut = removalStamps.after(readStamp).isNotEmpty;
    final rereadCount = isRemovalOut ? 0 : rereadCountFor(removalStamps);

    final pageFuture = _fetchPageRaw(
      pageIndex,
      previousSignal,
      resolveTrigger(
        pageIndex: pageIndex,
        pending: trigger,
        lastFailedPageIndex: _lastFailedPageIndex,
      ),
    );
    // Future.wait, not .wait, so a failed read reaches the error surface as itself.
    final pageReads = await Future.wait(
      _rereadsBefore(pages, rereadCount).followedBy([pageFuture]),
      eagerError: true,
    );
    if (generation != _generation) return null;

    final landedRemovalStamps = _removalStampsSince(lastReadStamp, () => loadedItemsById);
    // Then the pages before, if a removal was out or came in while the page was.
    final lateRereadCount = isRemovalOut || landedRemovalStamps.after(readStamp).isNotEmpty
        ? rereadCountFor(landedRemovalStamps)
        : 0;
    final rereads = lateRereadCount == 0
        ? pageReads.take(rereadCount)
        : await Future.wait(_rereadsBefore(pages, lateRereadCount), eagerError: true);
    if (generation != _generation) return null;

    final (items, signal) = pageReads.last;
    final itemIdGetter = widget.source.itemIdGetter;
    late final knownIds = loadedItemsById.keys.followedBy(items.map(itemIdGetter)).toSet();

    return (
      // Only the rows the list lacks, so the end policy still counts what this page sent.
      items: rereads
          .expand((read) => read.$1)
          .whereNot((item) => knownIds.contains(itemIdGetter(item)))
          .followedBy(items)
          .toList(growable: false),
      signal: signal,
    );
  }

  /// Books the next page for after this frame, since a row's build is what asks. Once per frame.
  void _onNearEnd() {
    if (_isNextPageBooked) return;

    _isNextPageBooked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _isNextPageBooked = false;
      unawaited(_fetchNextPage());
    });
  }

  /// Asks again for the page that failed, from an error surface.
  void _retryPage() {
    if (_pagingStateNotifier.value.pages == null) {
      _startRun(.retry, (reloadRun) => reloadRun.reset()); // a run, like every 1st-page load
    } else {
      unawaited(_fetchNextPage());
    }
  }

  /// Fetches one page in the current mode, leaving [_lastPageSignal] to the caller: [_fetchNextPage]
  /// threads it forward, a reload threads its own and commits via [_commit].
  ///
  /// A superseded page stays silent and leaves the retry marker alone, since the list drops it. An
  /// exception still fires `onError`: the request did fail, whoever was waiting.
  Future<(List<T>, Object?)> _fetchPageRaw(
    int pageIndex,
    Object? previousSignal,
    FetchTrigger trigger,
  ) async {
    final generation = _generation;
    final isSearchMode = _committedSearchNotifier.value.displayKind.isResults;

    try {
      final (items, signal) = await _requestPage(pageIndex, previousSignal, trigger);
      final pageItems = items.toList(growable: false);
      if (kDebugMode) {
        _reportIfOutOfOrder(pageIndex, pageItems, _comparatorFor(isSearchMode: isSearchMode));
      }
      if (generation == _generation) {
        // Only its own, since a read beside it may have just failed.
        if (_lastFailedPageIndex == pageIndex) _lastFailedPageIndex = null;
        widget.observer?.onPageLoaded(pageIndex, pageItems.length, isSearchMode: isSearchMode);
      }

      return (pageItems, signal);
    } on Exception catch (exception, stackTrace) {
      if (generation == _generation) _lastFailedPageIndex = pageIndex;
      widget.observer?.onError(exception, stackTrace);

      rethrow;
    }
  }

  /// Asks the current mode's fetcher for page [pageIndex].
  Future<(Iterable<T>, Object?)> _requestPage(
    int pageIndex,
    Object? previousSignal,
    FetchTrigger trigger,
  ) {
    final searchFetcher = _searchFetcher;

    return searchFetcher == null
        ? widget.source.fetchPage(
            PageRequest(
              pageIndex: pageIndex,
              pageSize: widget.source.pageSize,
              trigger: trigger,
              previousSignal: previousSignal,
            ),
          )
        : searchFetcher(
            SearchPageRequest(
              query: _committedSearchNotifier.value.query,
              pageIndex: pageIndex,
              pageSize: widget.source.pageSize,
              trigger: trigger,
              previousSignal: previousSignal,
            ),
          );
  }

  /// Reports a page not strictly in [comparator]'s order, rather than throwing, so it still lands.
  void _reportIfOutOfOrder(int pageIndex, List<T> pageItems, Comparator<T>? comparator) {
    // A tie is out of order too.
    if (comparator == null || pageItems.isSorted((a, b) => comparator(a, b) < 0 ? -1 : 1)) return;

    reportBadData("Page $pageIndex isn't in the list's order. Match the server's, ties included.");
  }

  /// The order rows keep. Search results come in the server's own order, so they have none.
  Comparator<T>? _comparatorFor({required bool isSearchMode}) =>
      isSearchMode ? null : widget.source.order.comparator;

  /// The rows that left their place after [readStamp]: removed, going out, or sorted elsewhere by an
  /// edit. The loaded rows and new items count. Only an edit reads [loadedItemsByIdGetter], once.
  RemovalStamps _removalStampsSince(
    int readStamp,
    ValueGetter<Map<Object, T>> loadedItemsByIdGetter,
  ) {
    final comparator = _comparatorFor(
      isSearchMode: _committedSearchNotifier.value.displayKind.isResults,
    );
    late final loadedItemsById = loadedItemsByIdGetter();

    return _editStoreNotifier.removalStampsSince(
      readStamp,
      goingOutIds: _rowTransitionsNotifier.findLeavingIds(),
      leavesPlacePredicate: (itemId, replacedItem, editedItem) {
        final listedItem = loadedItemsById[itemId] ?? replacedItem;
        if (listedItem == null) return false;

        return editedItem == null ||
            (comparator != null && comparator(listedItem, editedItem) != 0);
      },
    );
  }

  /// Each row's 1st copy, since a row read either side of its move down sits in 2 pages.
  Map<Object, T> _firstItemsById(Iterable<T> items) => items.groupFoldBy<Object, T>(
    widget.source.itemIdGetter,
    (firstItem, item) => firstItem ?? item,
  );

  Iterable<Future<(List<T>, Object?)>> _rereadsBefore(List<LoadedPage<T>> pages, int count) =>
      Iterable.generate(count, (offset) => pages.length - count + offset).map(
        (rereadPageIndex) => _fetchPageRaw(
          rereadPageIndex,
          pages[rereadPageIndex].previousSignal,
          resolveTrigger(
            pageIndex: rereadPageIndex,
            pending: null,
            lastFailedPageIndex: _lastFailedPageIndex,
            isReread: true,
          ),
        ),
      );

  /// The index of the page after [pages], which is their count, or null once [AsyncSource.endPolicy]
  /// reports the end.
  int? _nextPageIndex(List<LoadedPage<T>>? pages) {
    if (pages == null || pages.isEmpty) return 0;

    final endContext = EndContext(
      // A view, not a copy, so the check stays O(1). Pages lists never change once built.
      pageItemCounts: UnmodifiableListView(pages.map((page) => page.items.length)),
      pageSize: widget.source.pageSize,
      lastPageSignal: _lastPageSignal,
    );

    return widget.source.endPolicy.hasReachedEnd(endContext) ||
            _signalKind.endsList(_lastPageSignal)
        ? null
        : pages.length;
  }

  /// What renders and the ids in it: [pagingState] with local edits applied, overlap duplicates
  /// dropped and a local query's filter last. The pages stay raw, why in APPENDIX.md, `overlap-dedup`.
  _Display<T> _displayFor(PagingState<T> pagingState) {
    final pages = pagingState.pages;
    if (pages == null) return (pagingState: pagingState, shownIds: const {});

    // Only edits read it, so an inline grouping keeps de-dup cached.
    final editGrouping = _editStoreNotifier.isEmpty ? null : widget.grouping;
    // Not keyed on the filter, so a new one waits for the next commit or data change.
    final committedSearch = _committedSearchNotifier.value;
    final displayMemo = _displayMemo;
    if (displayMemo != null &&
        identical(pagingState, displayMemo.raw) &&
        displayMemo.editStamp == _editStoreNotifier.value &&
        identical(committedSearch, displayMemo.committedSearch) &&
        identical(editGrouping, displayMemo.editGrouping)) {
      return displayMemo.display;
    }

    final editedDisplay = _editStoreNotifier.isEmpty
        ? _dedupedDisplay(pagingState)
        : _editedDisplay(pagingState, pages, isSearchMode: committedSearch.displayKind.isResults);
    final filter = committedSearch.displayKind != .filtered
        ? null
        : widget.source.search.filter ?? committedSearch.search.filter;
    final display = filter == null
        ? editedDisplay
        : _filteredDisplay(editedDisplay, filter, committedSearch.query);
    _displayMemo = (
      raw: pagingState,
      editStamp: _editStoreNotifier.value,
      committedSearch: committedSearch,
      editGrouping: editGrouping,
      display: display,
    );

    return display;
  }

  /// No edits keeps the plain de-dup pass, the one benchmark/micro/dedup_scaling.dart measures.
  _Display<T> _dedupedDisplay(PagingState<T> pagingState) {
    final seenIds = <Object>{};

    return (
      pagingState: pagingState.filterItems((item) => seenIds.add(widget.source.itemIdGetter(item))),
      shownIds: seenIds,
    );
  }

  _Display<T> _editedDisplay(
    PagingState<T> pagingState,
    List<LoadedPage<T>> pages, {
    required bool isSearchMode,
  }) {
    final comparator = _comparatorFor(isSearchMode: isSearchMode);
    final (pages: displayPages, :shownIds) = _editStoreNotifier.applyTo(
      pages,
      itemIdGetter: widget.source.itemIdGetter,
      groupOf: widget.grouping.groupOf,
      acceptsNewItems: !isSearchMode, // only the server knows what matches the query
      sortedPlacement: comparator == null
          ? null
          : (
              comparator: comparator,
              mayHaveRowsAfter: pagingState.hasNextPage || !widget.source.endPolicy.stopsAtDataEnd,
            ),
    );

    return (pagingState: pagingState.copyWith(pages: displayPages), shownIds: shownIds);
  }

  /// [display] keeping the rows [filter] matches to [query].
  _Display<T> _filteredDisplay(
    _Display<T> display,
    ({SyncSearchPredicate<T> predicate, bool holdsPaging}) filter,
    String query,
  ) {
    final (:predicate, :holdsPaging) = filter;
    final itemIdGetter = widget.source.itemIdGetter;
    final shownIds = <Object>{};
    final filteredState = display.pagingState.filterItems((item) {
      final isMatch = predicate(item, query);
      if (isMatch) shownIds.add(itemIdGetter(item));

      return isMatch;
    });

    return (
      // Ended at what's loaded, so no row near the end asks for more and the end footer shows.
      pagingState: holdsPaging ? filteredState.copyWith(hasNextPage: false) : filteredState,
      shownIds: shownIds,
    );
  }

  /// Parked pages count too, so a feed kept while searching comes back with its edits.
  void _dropDeadEdits() {
    if (_editStoreNotifier.isEmpty) return;

    _editStoreNotifier.dropCaughtUp(
      // Mapped first: a `const []` is a list of `Never`, so `followedBy` would reject the parked pages.
      (_pagingStateNotifier.value.pages ?? const [])
          .map((page) => page.readStamp)
          .followedBy((_normalSnapshot?.state.pages ?? const []).map((page) => page.readStamp)),
    );
  }

  /// Pages past an empty page when [EmptyPageBehaviour.shouldAdvance] says so, since with no rows on
  /// screen no row near the end ever asks for the next one.
  void _maybeAdvancePastEmptyPage() {
    if (!_shouldAdvancePastEmpty(_pagingStateNotifier.value)) return;

    // Deferred so it never re-enters the state's own notification, re-checked since the state can move
    // in between.
    scheduleMicrotask(() {
      if (mounted && _shouldAdvancePastEmpty(_pagingStateNotifier.value)) {
        unawaited(_fetchNextPage());
      }
    });
  }

  /// Whether to page past an empty screen. Emptiness comes off what the user sees, more-available off
  /// the raw pages unless what shows has ended. Gates both the auto-fetch and the loading surface, so
  /// the two can't disagree.
  bool _shouldAdvancePastEmpty(PagingState<T> state) {
    final display = _displayFor(state);
    final advancePastEmptyMemo = _advancePastEmptyMemo;
    if (advancePastEmptyMemo != null && identical(display, advancePastEmptyMemo.display)) {
      return advancePastEmptyMemo.shouldAdvance;
    }

    // No page yet isn't an empty list.
    final isEmpty = state.pages != null && display.shownIds.isEmpty;
    final isMoreAvailable = display.pagingState.hasNextPage && _nextPageIndex(state.pages) != null;
    final shouldAdvance =
        // The user emptied it, not the server, so there's more to show.
        (isEmpty && state.flattenItems().isNotEmpty && isMoreAvailable) ||
        widget.source.onEmptyPage.shouldAdvance(
          EmptyPageContext(
            isEmpty: isEmpty,
            isMoreAvailable: isMoreAvailable,
            pagesLoaded: state.pages?.length ?? 0,
          ),
        );
    _advancePastEmptyMemo = (display: display, shouldAdvance: shouldAdvance);

    return shouldAdvance;
  }

  /// The run the commit starts, or null when the feed stays or a kept one comes back owing nothing.
  _ReloadRun<T>? _onSearchCommitted(String query, {SearchPageFetcher<T>? fetchPage}) {
    final wasSearching = _committedSearchNotifier.value.displayKind.isResults;
    final committedSearch = _CommittedSearch(
      query,
      search: widget.source.search,
      fetchPage: fetchPage,
    );
    final isSearching = committedSearch.displayKind.isResults;

    _committedSearchNotifier.value = committedSearch;
    if (!wasSearching && !isSearching) {
      // The feed stays, so nothing parks, restores or reloads.
      widget.observer?.onQueryCommitted(query);
      // Nothing else hears a filter change, and the screen it leaves may need the next page.
      _maybeAdvancePastEmptyPage();

      return null;
    }

    final (:keptSnapshot, :reloadRun) = _runCacheAction(
      widget.source.search.cacheActionFor(wasSearching: wasSearching, isSearching: isSearching),
    );

    widget.observer?.onQueryCommitted(query);
    if (wasSearching != isSearching) {
      widget.observer?.onSearchModeChanged(isSearchMode: isSearching);
    }
    if (keptSnapshot == null) {
      widget.observer?.onReload(.queryChanged); // reset, not restored

      return reloadRun;
    }
    // Paid after the query facts, so the observer's events stay in order.
    final debtFetchTrigger = keptSnapshot.debtFetchTrigger;

    return debtFetchTrigger == null
        ? reloadRun
        : _runReload(debtFetchTrigger, reload: const ReloadToCurrentDepth()).reloadRun;
  }

  /// Parks, restores or restarts the stream as [cacheAction] says. Returns the feed it put back, if
  /// any, and the run it started.
  ({_NormalSnapshot<T>? keptSnapshot, _ReloadRun<T>? reloadRun}) _runCacheAction(
    CacheAction cacheAction,
  ) {
    final keptSnapshot = cacheAction != .restoreNormal ? null : _normalSnapshot;
    if (keptSnapshot != null) {
      return (keptSnapshot: keptSnapshot, reloadRun: _restoreFeed(keptSnapshot));
    }

    if (cacheAction == .snapshotThenRefresh) _parkFeed();

    return (
      keptSnapshot: null,
      reloadRun: _startRun(.queryChanged, (reloadRun) => reloadRun.reset()),
    );
  }

  /// Puts the feed aside while searching. Settled, since a restore re-fetches over both flags anyway.
  void _parkFeed() {
    final runningReload = _runningReload;
    _normalSnapshot = _NormalSnapshot(
      state: _pagingStateNotifier.value.settled(),
      signal: _lastPageSignal,
      // The restart strands a live run, so the feed inherits its ask.
      debtFetchTrigger: runningReload == null || runningReload.isStale
          ? null
          : runningReload.pendingAsk,
    );
  }

  /// Puts the feed kept while searching back. The run that loads its owed 1st page, if any.
  _ReloadRun<T>? _restoreFeed(_NormalSnapshot<T> snapshot) {
    _rowTransitionsNotifier.settle();
    _generation++;
    _lastFailedPageIndex = null;
    _lastPageSignal = snapshot.signal;
    _normalSnapshot = null;
    _pagingStateNotifier.value = snapshot.state;
    // Parked before its 1st page landed, so that page is still owed, unless a debt's reload fetches it
    // anyway.
    if (snapshot.state.resolveStatus() == .loadingFirstPage && snapshot.debtFetchTrigger == null) {
      return _startRun(.initialLoad, (reloadRun) => reloadRun.reset());
    }

    return null;
  }

  /// Restarts the stream: invalidates in-flight writes, clears the end signal so a signal policy can't
  /// read the old stream's last one, and fetches the new 1st page, which reports [trigger]. Completes
  /// with that page's failure, if any.
  Future<Exception?> _resetPaging(FetchTrigger trigger) {
    _rowTransitionsNotifier.settle();
    final generation = ++_generation;
    _lastFailedPageIndex = null;
    _lastPageSignal = null;
    _pagingStateNotifier.value = PagingState();

    // Once the current work is done, so a reload's events fire before its page is asked for, and resets
    // made in one go send one request.
    return .microtask(() => generation != _generation ? null : _fetchNextPage(trigger: trigger));
  }

  // The engine side of a reload, reached through a [_ReloadRun].

  /// Replaces the loaded pages with [pages] atomically, recording [lastSignal] as the new end signal.
  void _commit(List<LoadedPage<T>> pages, {Object? lastSignal}) {
    _generation++;
    _lastPageSignal = lastSignal;
    _pagingStateNotifier.value = PagingState(
      pages: pages,
      hasNextPage: _nextPageIndex(pages) != null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final pagedList = TripleValueListenableBuilder(
      firstListenable: _pagingStateNotifier,
      secondListenable: _committedSearchNotifier,
      // An edit only needs the rebuild, _displayFor reads the edits.
      thirdListenable: _editStoreNotifier,
      builder: (context, state, committedSearch, _, _) {
        final shownState = _shownPagingStateFor(state);

        return ValueListenableBuilder(
          valueListenable: _reloadErrorMotion.shownFailureListenable,
          builder: (context, reloadFailure, _) => PagedView(
            state: shownState,
            sections: _sectionsFor(shownState),
            onNearEnd: _onNearEnd,
            onRetry: _retryPage,
            onReloadRetry: _retryReload,
            reloadErrorSizeFactor: _reloadErrorMotion.sizeFactor,
            itemBuilder: switch (widget.source.editTransition) {
              NoEditTransition() => widget.itemBuilder,
              AnimatedEditTransition(:final transitionBuilder) => _rowTransitionsNotifier.decorate(
                widget.itemBuilder,
                itemIdGetter: widget.source.itemIdGetter,
                transitionBuilder: transitionBuilder,
              ),
            },
            itemIdGetter: widget.source.itemIdGetter,
            scrollConfig: widget.scrollConfig,
            refresh: widget.source.refresh,
            showsSurfaceGetter: _showsSurface,
            takesPullGetter: _takesPull,
            pullExtentListenable: _pullExtentNotifier,
            shouldKeepPosition: widget.source.shouldKeepPosition,
            showsQuery: committedSearch.displayKind.showsQuery,
            query: committedSearch.query,
            startKey: committedSearch,
            reloadFailure: reloadFailure,
            separatorBuilder: widget.separatorBuilder,
            firstPageLoadingBuilder: widget.surfaces.firstPageLoadingBuilder,
            newPageLoadingBuilder: widget.surfaces.newPageLoadingBuilder,
            firstPageErrorBuilder: widget.surfaces.firstPageErrorBuilder,
            newPageErrorBuilder: widget.surfaces.newPageErrorBuilder,
            reloadErrorBuilder: widget.surfaces.reloadErrorBuilder,
            emptyBuilder: widget.emptyBuilder,
            noResultsBuilder: widget.noResultsBuilder,
            noMoreItemsBuilder: widget.surfaces.noMoreItemsBuilder,
          ),
        );
      },
    );

    return switch (widget.source.refresh) {
      NoRefresh() => pagedList,
      PullToRefresh(:final indicatorBuilder, :final indicatorExtent) => RefreshBinding(
        onRefresh: _refreshFromPull,
        takesPullGetter: _takesPull,
        indicatorExtent: indicatorExtent,
        indicatorBuilder: indicatorBuilder,
        pullExtentNotifier: _pullExtentNotifier,
        child: pagedList,
      ),
    };
  }

  /// Reads the state as a drag starts, which can be a frame ahead of the screen. None while the reload
  /// error's loader shows a reload, as on the 1st-page loader.
  bool _takesPull() =>
      !(_pagingStateNotifier.value.reloadFailure?.isRetrying ?? false) &&
      widget.source.refresh.takesPull(_shownStatus());

  bool _showsSurface() => switch (_shownStatus()) {
    .loadingFirstPage || .firstPageError || .noItemsFound => true,
    .ongoing || .subsequentPageError || .completed => false,
  };

  PagingStatus _shownStatus() => _shownPagingStateFor(_pagingStateNotifier.value).resolveStatus();

  /// What the list shows of [pagingState]. While it pages past an empty page, that's the loader, and the
  /// empty surface waits for the true end (or the maxPages give-up).
  PagingState<T> _shownPagingStateFor(PagingState<T> pagingState) =>
      _shouldAdvancePastEmpty(pagingState) ? PagingState() : _displayFor(pagingState).pagingState;

  /// [shownState]'s rows, in sections.
  Sections<T> _sectionsFor(PagingState<T> shownState) {
    final sectionsMemo = _sectionsMemo;
    if (sectionsMemo != null &&
        identical(shownState, sectionsMemo.shownState) &&
        identical(widget.grouping, sectionsMemo.grouping)) {
      return sectionsMemo.sections;
    }

    final sections = widget.grouping.sectionsOver(
      // A view, not a copy. Pages never change once built.
      UnmodifiableListView((shownState.pages ?? const []).map((page) => page.items)),
    );
    _sectionsMemo = (shownState: shownState, grouping: widget.grouping, sections: sections);

    return sections;
  }

  @override
  Future<Exception?> refresh() => _runReload(.refresh).outcomeFuture;

  @override
  Future<Exception?> invalidate() => _runReload(.invalidated).outcomeFuture;

  @override
  Future<void> reset() {
    widget.observer?.onReload(.invalidated);
    _normalSnapshot = null; // the kept feed starts over too: the restore falls through to page 0
    final doneFuture = _startRun(.invalidated, (reloadRun) => reloadRun.reset()).doneFuture;
    // After the run settles held exits, so none books into the fresh list.
    _editStoreNotifier.clear();

    return doneFuture;
  }

  @override
  Future<void> search(
    String query, {
    SearchPageFetcher<T>? fetchPage,
    Duration? searchDebounce,
    int? minSearchLength,
  }) {
    assert(
      widget.source.supportsSearch,
      'search() needs a list with search. Pass search: AsyncSearch(...) or LocalSearch(...) to '
      'ListSmith.async.',
    );
    assert(
      fetchPage == null || widget.source.search.resultsFetcher != null,
      'A LocalSearch filters the rows the list holds, so search() takes no fetchPage there.',
    );
    assert(
      fetchPage == null || !widget.source.endPolicy.requiresSignal || fetchPage.signalKind != .none,
      'This end policy needs a signal-reporting search fetcher. Build the one passed to search() '
      'with SearchPageFetcher.withSignal.',
    );
    if (!widget.source.supportsSearch) return Future.syncValue(null);

    return _debouncer.scheduleFromCode(
      query,
      searchDebounce ?? widget.searchDebounce,
      minSearchLength: minSearchLength ?? widget.minSearchLength,
      committedQuery: _committedSearchNotifier.value.query,
      onCommitted: (query) => _commitFromCode(query, fetchPage: fetchPage),
    );
  }

  @override
  Future<void> endSearch() {
    final searchQuery = QueryDebouncer.searchQueryOf(
      widget.query,
      minSearchLength: widget.minSearchLength,
    );
    final committedSearch = _committedSearchNotifier.value;
    if (committedSearch.query == searchQuery && committedSearch.fetchPage == null) {
      _debouncer.cancel(); // a call still waiting

      return Future.syncValue(null);
    }

    return _landOnField();
  }

  /// Commits what the field holds on the next tick, as its own event, whatever shows now.
  Future<void> _landOnField() => _debouncer.scheduleFromCode(
    widget.query,
    .zero,
    minSearchLength: widget.minSearchLength,
    committedQuery: _committedSearchNotifier.value.query,
    onCommitted: _commitFromCode,
  );

  /// Completes once the run committing [query] starts is done.
  Future<void> _commitFromCode(String query, {SearchPageFetcher<T>? fetchPage}) =>
      _onSearchCommitted(query, fetchPage: fetchPage)?.doneFuture ?? Future.syncValue(null);

  /// Completes once the list shows fresh rows or its own loader, so the indicator never spins beside
  /// that loader.
  Future<void> _refreshFromPull() {
    final reloadRun = _runReload(.refresh).reloadRun;
    reloadRun.pullTripwire.trip();

    return reloadRun.handOverFuture;
  }

  /// From a failed reload's error: asks again with its trigger, or waits on the reload already running,
  /// the error showing a loader meanwhile.
  void _retryReload() {
    final pagingState = _pagingStateNotifier.value;
    final reloadFailure = pagingState.reloadFailure;
    if (reloadFailure == null) return; // the list moved on since the frame the tap hit

    final runningReload = _runningReload;
    final liveReload = runningReload == null || runningReload.isStale ? null : runningReload;
    if (liveReload?.pullTripwire.hasTripped ?? false) return; // its indicator shows it already

    _pagingStateNotifier.value = pagingState.reloadRetrying();
    if (liveReload == null) _runReload(reloadFailure.trigger);
  }

  @override
  void upsert(T item) => _bookGrowingIn(item, () => _edit(item, item));

  @override
  Future<void> upsertAsync(
    T draft, {
    required Future<T> commit,
    ValueSetter<Exception>? onFailure,
  }) async {
    final itemIdGetter = widget.source.itemIdGetter;
    final draftId = itemIdGetter(draft);
    final pendingEdit = _editStoreNotifier.pendingEdit(draftId, draft);
    final isNewRow = _bookGrowingIn(draft, pendingEdit.book);
    void rollBack() {
      // A create that didn't stick leaves like a remove.
      if (isNewRow && pendingEdit.isNewest) {
        _bookShrinkingOut(draft, pendingEdit.drop);
      } else {
        pendingEdit.drop();
      }
    }

    final T savedItem;
    try {
      savedItem = await commit;
      assert(
        itemIdGetter(savedItem) == draftId,
        "upsertAsync needs the saved item to keep the draft's id.",
      );
    } on Exception catch (exception) {
      rollBack();
      onFailure?.call(exception);

      return;
    } on Object {
      rollBack(); // an Error is a bug, so it goes on to the app after

      rethrow;
    }
    pendingEdit.settle(savedItem);
  }

  @override
  Future<void> removeAsync(
    T item, {
    required Future<void> commit,
    ValueSetter<Exception>? onFailure,
  }) async {
    final pendingEdit = _editStoreNotifier.pendingEdit(widget.source.itemIdGetter(item), null);
    _bookShrinkingOut(item, pendingEdit.book);
    // Comes back like an upsert.
    void rollBack() => _bookGrowingIn(item, pendingEdit.drop);

    try {
      await commit;
    } on Exception catch (exception) {
      rollBack();
      onFailure?.call(exception);

      return;
    } on Object {
      rollBack(); // an Error is a bug, so it goes on to the app after

      rethrow;
    }
    pendingEdit.settle(null);
  }

  /// Whether [book] brought in a new row.
  bool _bookGrowingIn(T item, VoidCallback book) {
    final animation = _resolveEditAnimation();
    if (animation == null) {
      book();

      return false;
    }

    final id = widget.source.itemIdGetter(item);
    final wasShown = _isShown(id);
    book();
    final isNewRow = !wasShown && _isShown(id);
    _rowTransitionsNotifier.upsert(id, isNewRow: isNewRow, duration: animation.duration);

    return isNewRow;
  }

  @override
  void remove(T item) => _bookShrinkingOut(item, () => _edit(item, null));

  void _bookShrinkingOut(T item, VoidCallback book) {
    final animation = _resolveEditAnimation();
    final id = widget.source.itemIdGetter(item);
    if (animation == null || !_isShown(id)) {
      book();

      return;
    }

    _rowTransitionsNotifier.remove(
      id,
      bookRemoval: book,
      duration: animation.duration,
      axis: widget.scrollConfig.scrollDirection,
    );
  }

  /// The edit transition, unless there is none or no motion is allowed.
  AnimatedEditTransition? _resolveEditAnimation() => switch (widget.source.editTransition) {
    final AnimatedEditTransition transition when _isMotionAllowed() => transition,
    AnimatedEditTransition() || NoEditTransition() => null,
  };

  /// False when the platform asks for less motion, or once the list is gone, as when a save answers late.
  bool _isMotionAllowed() => mounted && !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  void _followReloadError() => _reloadErrorMotion.follow(
    _pagingStateNotifier.value.reloadFailure,
    isMotionAllowedGetter: _isMotionAllowed,
  );

  /// Whether the item with [id] has a row in what renders now.
  bool _isShown(Object id) => _displayFor(_pagingStateNotifier.value).shownIds.contains(id);

  void _edit(T item, T? editedItem) =>
      _editStoreNotifier.book(widget.source.itemIdGetter(item), editedItem);

  /// The one reload entry point, gesture or code. Join and book rules: APPENDIX reload-run. [reload]
  /// overrides what [_reloadFor] would pick, for a restore paying its debt to depth. The outcome comes
  /// from the run doing the ask: the one started or joined, or the rerun booked.
  ({_ReloadRun<T> reloadRun, Future<Exception?> outcomeFuture}) _runReload(
    FetchTrigger trigger, {
    Reload? reload,
  }) {
    _normalSnapshot?.owe(trigger); // asked while searching, so the parked feed owes it too
    final runningReload = _runningReload;
    if (runningReload != null && !runningReload.isStale) {
      return (
        reloadRun: runningReload,
        outcomeFuture: runningReload.trigger == .refresh && trigger == .refresh
            ? runningReload.doneFuture
            : runningReload.book(trigger),
      );
    }

    final startedReloadRun = _startRun(
      trigger,
      // Nothing loaded is nothing to keep, whatever the reload.
      (reloadRun) =>
          reloadRun.depth == 0 ? reloadRun.reset() : (reload ?? _reloadFor(trigger)).run(reloadRun),
      announces: true,
    );

    return (reloadRun: startedReloadRun, outcomeFuture: startedReloadRun.doneFuture);
  }

  /// Called directly it cuts in, since [_runReload] is where a caller meets the live run.
  _ReloadRun<T> _startRun(
    FetchTrigger trigger,
    AsyncValueSetter<_ReloadRun<T>> work, {
    bool announces = false,
  }) {
    final reloadRun = _ReloadRun(this, trigger);
    _runningReload = reloadRun;
    if (announces) widget.observer?.onReload(trigger);
    unawaited(
      work(reloadRun).whenComplete(() {
        if (identical(_runningReload, reloadRun)) _runningReload = null;
        reloadRun.finish();
        final rerun = reloadRun.rerun;
        if (rerun == null) return;

        rerun.outcomeCompleter.complete(
          reloadRun.isStale ? null : _runReload(rerun.trigger).outcomeFuture,
        );
      }),
    );

    return reloadRun;
  }

  /// A re-read keeps the user's place. A refresh does what the pull is configured to do, falling back
  /// to the pager's own reset when there is no gesture to read it off.
  Reload _reloadFor(FetchTrigger trigger) => switch (trigger) {
    .invalidated => const ReloadToCurrentDepth(),
    _ => switch (widget.source.refresh) {
      PullToRefresh(:final reload) => reload,
      NoRefresh() => const ResetToFirstPage(),
    },
  };
}

/// One run's handle onto the engine, the [ReloadContext] a [Reload] runs through.
///
/// One per run rather than the State itself, so a run knows its own facts: the trigger its pages
/// report, and whether the list moved on since it began.
final class _ReloadRun<T extends Object>(
  final _AsyncListViewState<T> _engine,

  /// What every page fetched through this run reports.
  final FetchTrigger trigger,
) implements ReloadContext<T> {
  final _doneCompleter = Completer<Exception?>();
  final _handOverCompleter = Completer<void>();

  /// The generation this run belongs to. Its own writes move it along, so only another writer can make
  /// it stale.
  int _epoch = _engine._generation;

  final PagingState<T> _startState = _engine._pagingStateNotifier.value;

  /// Booked by callers that met this run live and must not be lost. Runs once this one is done.
  _Rerun? rerun;

  /// Completes with the run's failure once the engine has let go of it, null if it landed or the list
  /// moved on.
  Future<Exception?> get doneFuture => _doneCompleter.future;

  /// Completes once the list shows this run's result or its own loader, whichever comes 1st.
  Future<void> get handOverFuture => _handOverCompleter.future;

  /// What a caller asked of this run that cutting it off would lose: a booked rerun, or the run itself
  /// when a caller asked for it. A 1st-page load the engine started is nobody's ask.
  FetchTrigger? get pendingAsk => switch (trigger) {
    .refresh || .invalidated => _stronger(rerun?.trigger, trigger),
    .initialLoad || .nextPage || .retry || .queryChanged => rerun?.trigger,
  };

  @override
  bool get isStale => _engine._generation != _epoch;

  /// When each re-fetch went out.
  final _readStamps = <int, int>{};

  /// The signal each re-fetch went out with.
  final _previousSignals = <int, Object?>{};

  /// What a fetch through this run last threw, null while none has.
  Exception? _exception;

  /// What page 1 threw after a [reset]. The error screen shows it, so it stays out of [_exception].
  Exception? _firstPageException;

  /// Tripped once a pull's indicator shows this run, so a Retry leaves it to the indicator.
  final pullTripwire = Tripwire();

  @override
  int get depth => _startState.pages?.length ?? 0;

  @override
  bool get isSignalBased => _engine._signalKind.threadsSignal;

  @override
  Future<(List<T>, Object?)> fetch(int index, Object? previousSignal) async {
    _readStamps[index] = _engine._editStoreNotifier.value;
    _previousSignals[index] = previousSignal;

    try {
      return await _engine._fetchPageRaw(index, previousSignal, trigger);
    } on Exception catch (exception) {
      _exception = exception;

      rethrow;
    }
  }

  @override
  Future<void> commit(List<List<T>> pages, {Object? lastSignal}) async {
    if (isStale) return;
    final source = _engine.widget.source;
    final rereadIndexes = resolveRereadIndexes(
      oldPages: (_startState.pages ?? const []).map((page) => page.items),
      freshPages: pages,
      readStamps: _readStamps,
      removalStamps: _engine._removalStampsSince(
        _readStamps.values.min,
        () => _engine._firstItemsById(pages.flattened),
      ),
      itemIdGetter: source.itemIdGetter,
      pageSize: source.pageSize,
    );
    final Map<int, List<T>> rereadItemsByIndex;
    if (rereadIndexes.isEmpty) {
      rereadItemsByIndex = const {};
    } else {
      try {
        // After every page landed, so each read sees whatever the pages either side of it saw.
        final rereads = await Future.wait(
          rereadIndexes.map(
            (index) => _engine._fetchPageRaw(index, _previousSignals[index], trigger),
          ),
          eagerError: true,
        );
        rereadItemsByIndex = Map.fromIterables(rereadIndexes, rereads.map((read) => read.$1));
      } on Exception catch (exception) {
        _exception = exception;

        return; // the old list stays
      }
      if (isStale) return;
    }

    _engine._commit(
      resolveLinedUpPages(
            freshPages: pages,
            rereadItemsByIndex: rereadItemsByIndex,
            itemIdGetter: source.itemIdGetter,
          )
          .mapIndexed(
            (index, items) => LoadedPage(
              items: items,
              readStamp: _readStamps[index]!, // every page came through [fetch]
              previousSignal: _previousSignals[index],
            ),
          )
          .toList(growable: false),
      lastSignal: lastSignal,
    );
    _epoch = _engine._generation;
  }

  /// The engine's own restart, out of a [Reload]'s reach. Completes once page 1 lands or fails, or
  /// the list moves on.
  Future<void> reset() async {
    final firstPageFuture = _engine._resetPaging(trigger);
    _epoch = _engine._generation;
    _handOver(); // the loader shows from here
    _firstPageException = await firstPageFuture;
  }

  /// Books [trigger] to run once this one is done, completing with how that rerun goes.
  Future<Exception?> book(FetchTrigger trigger) {
    final rerun = this.rerun ??= _Rerun(trigger);
    rerun.trigger = _stronger(rerun.trigger, trigger);

    return rerun.outcomeCompleter.future;
  }

  /// Marks the run finished, putting a failed reload's error on the pages it kept unless the list moved
  /// on. The engine calls it once it has let go of the run.
  void finish() {
    final exception = _exception;
    if (exception != null && !isStale) {
      final pagingStateNotifier = _engine._pagingStateNotifier;
      pagingStateNotifier.value = pagingStateNotifier.value.reloadFailed(exception, trigger);
    }
    _handOver();
    _doneCompleter.complete(isStale ? null : exception ?? _firstPageException);
  }

  void _handOver() {
    if (!_handOverCompleter.isCompleted) _handOverCompleter.complete();
  }
}

/// The run booked behind a live one: one however many callers book it, the strongest trigger winning.
final class _Rerun(var FetchTrigger trigger) {
  /// Every booking caller's outcome: how the rerun went, or null if it never ran.
  final outcomeCompleter = Completer<Exception?>();
}

/// What the list shows, the feed when [query] is empty. A new one per commit, for the scroll start
/// to key on.
final class _CommittedSearch<T extends Object>(
  final String query, {

  /// The search it was committed under, which serves it until a kind change lands.
  required final Search<T> search,

  /// Where its pages come from, null for the search's own.
  final SearchPageFetcher<T>? fetchPage,
}) {
  /// What [search] made of [query].
  late final displayKind = search.displayKindFor(query);
}

/// The normal-mode stream parked while searching, put back as it was when the query clears.
final class _NormalSnapshot<T extends Object>({
  required final PagingState<T> state,

  /// The stream's last end signal, restored with [state] so a signal policy reads its own.
  required final Object? signal,

  /// An ask made while the feed sat here, paid by a re-read once it is put back.
  var FetchTrigger? debtFetchTrigger,
}) {
  /// Books [trigger] against the feed. A refresh is never downgraded to a re-read.
  void owe(FetchTrigger trigger) => debtFetchTrigger = _stronger(debtFetchTrigger, trigger);
}

/// What renders, and the ids in it.
typedef _Display<T extends Object> = ({PagingState<T> pagingState, Set<Object> shownIds});

/// The stronger of a [pending] ask and the [next] one: a refresh outranks a re-read.
FetchTrigger _stronger(FetchTrigger? pending, FetchTrigger next) =>
    pending == .refresh ? .refresh : next;
