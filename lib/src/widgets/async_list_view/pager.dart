import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/widgets.dart';
import 'package:meta/meta.dart';

import '/src/data/edits/edits.dart';
import '/src/data/observer/observer.dart';
import '/src/data/pagination/pagination.dart';
import '/src/data/refresh/refresh.dart';
import '/src/data/search/search.dart';
import '/src/data/source/source.dart';
import '/src/utils/report_bad_data.dart';
import '/src/utils/tripwire.dart';
import '../row_transitions_notifier.dart';
import 'search_session.dart';

/// The async engine's pages: what's loaded, where the stream stands, and every fetch into it, feed or
/// search, re-reads included.
@internal
final class Pager<T extends Object>({
  /// The fetchers, page size, order and end policy, as the list holds them now.
  required final ValueGetter<AsyncSource<T>> sourceGetter,

  /// Hears each page and failure. Null is silent.
  required final ValueGetter<ListSmithObserver?> observerGetter,

  /// What the stream serves: the feed, or a search's results.
  required final ValueGetter<CommittedSearch<T>> committedSearchGetter,

  /// The edits, whose counter stamps each read and whose removals cost re-reads.
  required final EditStoreNotifier<T> editStoreNotifier,

  /// The rows edits animate, settled by a restart and counted while they leave.
  required final RowTransitionsNotifier<T> rowTransitionsNotifier,
}) {
  /// The pages and where the stream stands. Only the engine writes it, so a fetch starts only when the
  /// engine asks for one.
  final pagingStateNotifier = ValueNotifier(PagingState<T>());

  /// The current stream's last end signal, fed to the end policy. Not derivable from the paging state,
  /// so it lives here: resets on refresh, and rides a parked feed across a search toggle.
  Object? _lastPageSignal;

  /// Bumped by everything that makes in-flight work stale: a reset, a query change, a commit, dispose.
  /// Every write after an await compares against it.
  var _generation = 0;

  /// The page whose last attempt threw, so its re-fetch reports [FetchTrigger.retry]. Outlives the
  /// exception on the paging state: a depth reload's commit clears that, and the page is still a retry.
  int? _lastFailedPageIndex;

  /// Whether a row near the end already booked the next page this frame.
  var _isNextPageBooked = false;

  /// Tripped by [dispose], after which no page is reserved.
  final _disposeTripwire = Tripwire();

  /// Creates it.
  this;

  /// Which stream the pages belong to. A run compares it to its own to know the list moved on.
  int get generation => _generation;

  /// The current stream's last end signal, which a parked feed keeps.
  Object? get lastPageSignal => _lastPageSignal;

  /// The committed results' fetcher, null on the feed. The live search's while its kind holds, else
  /// the one they were committed under.
  SearchPageFetcher<T>? get _searchFetcher {
    final committedSearch = committedSearchGetter();
    if (!committedSearch.displayKind.isResults) return null;

    return committedSearch.fetchPage ??
        sourceGetter().search.resultsFetcher ??
        committedSearch.search.resultsFetcher;
  }

  /// What the current mode's fetcher returns beside its items.
  SignalKind get signalKind => _searchFetcher?.signalKind ?? sourceGetter().fetchPage.signalKind;

  /// Fetches the next page into the current stream, unless one is already on its way or the stream has
  /// ended. [trigger] is what a restart's 1st page reports, otherwise each page derives its own.
  /// Completes with the failure it put on the list, if any.
  Future<Exception?> fetchNextPage({FetchTrigger? trigger}) async {
    final pageIndex = _reserveNextPage();
    if (pageIndex == null) return null;

    final generation = _generation;
    final pages = pagingStateNotifier.value.pages ?? const [];
    final readStamp = editStoreNotifier.value; // before the await, so a later edit is newer
    final previousSignal = !signalKind.threadsSignal ? null : _lastPageSignal;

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
      final latestState = pagingStateNotifier.value;
      final landedPages = [
        ...?latestState.pages,
        LoadedPage(items: items, readStamp: readStamp, previousSignal: previousSignal),
      ];
      pagingStateNotifier.value = latestState.copyWith(
        pages: landedPages,
        hasNextPage: hasMoreAfter(landedPages),
        isLoading: false,
      );

      return null;
    } on Exception catch (exception) {
      // Only Exceptions: an Error is a bug in the fetcher, so it goes on to the app and the list waits.
      if (generation != _generation) return null;

      pagingStateNotifier.value = pagingStateNotifier.value.failed(exception);

      return exception;
    }
  }

  /// Marks the next page loading and returns its index. Null when none may load: disposed, one already
  /// on its way, or past the end.
  int? _reserveNextPage() {
    final state = pagingStateNotifier.value;
    if (_disposeTripwire.hasTripped || state.isLoading || !state.hasNextPage) return null;

    pagingStateNotifier.value = state.loading();

    return state.pages?.length ?? 0;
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
    late final loadedItemsById = firstItemsById(pages.expand((page) => page.items));
    final lastReadStamp = pages.lastOrNull?.readStamp ?? readStamp;
    int rereadCountFor(RemovalStamps removalStamps) => rereadPageCount(
      removalStamps.after(lastReadStamp).length,
      pageSize: sourceGetter().pageSize,
      maxCount: pages.length,
    );
    final removalStamps = removalStampsSince(lastReadStamp, () => loadedItemsById);
    // A removal still out can reach the server between 2 reads sent together, so the page goes 1st.
    final isRemovalOut = removalStamps.after(readStamp).isNotEmpty;
    final rereadCount = isRemovalOut ? 0 : rereadCountFor(removalStamps);

    final pageFuture = fetchPageRaw(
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

    final landedRemovalStamps = removalStampsSince(lastReadStamp, () => loadedItemsById);
    // Then the pages before, if a removal was out or came in while the page was.
    final lateRereadCount = isRemovalOut || landedRemovalStamps.after(readStamp).isNotEmpty
        ? rereadCountFor(landedRemovalStamps)
        : 0;
    final rereads = lateRereadCount == 0
        ? pageReads.take(rereadCount)
        : await Future.wait(_rereadsBefore(pages, lateRereadCount), eagerError: true);
    if (generation != _generation) return null;

    final (items, signal) = pageReads.last;
    final itemIdGetter = sourceGetter().itemIdGetter;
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
  void onNearEnd() {
    if (_isNextPageBooked) return;

    _isNextPageBooked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _isNextPageBooked = false;
      unawaited(fetchNextPage());
    });
  }

  /// Fetches one page in the current mode, leaving [lastPageSignal] to the caller: [fetchNextPage]
  /// threads it forward, a reload threads its own and commits via [commit].
  ///
  /// A superseded page stays silent and leaves the retry marker alone, since the list drops it. An
  /// exception still fires `onError`: the request did fail, whoever was waiting.
  Future<(List<T>, Object?)> fetchPageRaw(
    int pageIndex,
    Object? previousSignal,
    FetchTrigger trigger,
  ) async {
    final generation = _generation;
    final isSearchMode = committedSearchGetter().displayKind.isResults;

    try {
      final (items, signal) = await _requestPage(pageIndex, previousSignal, trigger);
      final pageItems = items.toList(growable: false);
      if (kDebugMode) {
        _reportIfOutOfOrder(pageIndex, pageItems, comparatorFor(isSearchMode: isSearchMode));
      }
      if (generation == _generation) {
        // Only its own, since a read beside it may have just failed.
        if (_lastFailedPageIndex == pageIndex) _lastFailedPageIndex = null;
        observerGetter()?.onPageLoaded(pageIndex, pageItems.length, isSearchMode: isSearchMode);
      }

      return (pageItems, signal);
    } on Exception catch (exception, stackTrace) {
      if (generation == _generation) _lastFailedPageIndex = pageIndex;
      observerGetter()?.onError(exception, stackTrace);

      rethrow;
    }
  }

  /// Asks the current mode's fetcher for page [pageIndex].
  Future<(Iterable<T>, Object?)> _requestPage(
    int pageIndex,
    Object? previousSignal,
    FetchTrigger trigger,
  ) {
    final source = sourceGetter();
    final searchFetcher = _searchFetcher;

    return searchFetcher == null
        ? source.fetchPage(
            PageRequest(
              pageIndex: pageIndex,
              pageSize: source.pageSize,
              trigger: trigger,
              previousSignal: previousSignal,
            ),
          )
        : searchFetcher(
            SearchPageRequest(
              query: committedSearchGetter().query,
              pageIndex: pageIndex,
              pageSize: source.pageSize,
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
  Comparator<T>? comparatorFor({required bool isSearchMode}) =>
      isSearchMode ? null : sourceGetter().order.comparator;

  /// The rows that left their place after [readStamp]: removed, going out, or sorted elsewhere by an
  /// edit. The loaded rows and new items count. Only an edit reads [loadedItemsByIdGetter], once.
  RemovalStamps removalStampsSince(
    int readStamp,
    ValueGetter<Map<Object, T>> loadedItemsByIdGetter,
  ) {
    final comparator = comparatorFor(isSearchMode: committedSearchGetter().displayKind.isResults);
    late final loadedItemsById = loadedItemsByIdGetter();

    return editStoreNotifier.removalStampsSince(
      readStamp,
      goingOutIds: rowTransitionsNotifier.findLeavingIds(),
      leavesPlacePredicate: (itemId, replacedItem, editedItem) {
        final listedItem = loadedItemsById[itemId] ?? replacedItem;
        if (listedItem == null) return false;

        return editedItem == null ||
            (comparator != null && comparator(listedItem, editedItem) != 0);
      },
    );
  }

  /// Each row's 1st copy, since a row read either side of its move down sits in 2 pages.
  Map<Object, T> firstItemsById(Iterable<T> items) => items.groupFoldBy<Object, T>(
    sourceGetter().itemIdGetter,
    (firstItem, item) => firstItem ?? item,
  );

  Iterable<Future<(List<T>, Object?)>> _rereadsBefore(List<LoadedPage<T>> pages, int count) =>
      Iterable.generate(count, (offset) => pages.length - count + offset).map(
        (rereadPageIndex) => fetchPageRaw(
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

  /// Whether pages follow [pages], by [AsyncSource.endPolicy] or the last page's signal. Asked as each
  /// page lands and each reload commits, so the paging state knows its end without waiting for a row.
  bool hasMoreAfter(List<LoadedPage<T>> pages) {
    if (pages.isEmpty) return true;

    final source = sourceGetter();
    final endContext = EndContext(
      // A view, not a copy, so the check stays O(1). Pages lists never change once built.
      pageItemCounts: UnmodifiableListView(pages.map((page) => page.items.length)),
      pageSize: source.pageSize,
      lastPageSignal: _lastPageSignal,
    );

    return !source.endPolicy.hasReachedEnd(endContext) && !signalKind.endsList(_lastPageSignal);
  }

  /// Whether [state] holds every row: ended where the data does, not at a page cap.
  bool isWhole(PagingState<T> state) =>
      !state.hasNextPage && sourceGetter().endPolicy.stopsAtDataEnd;

  /// Restarts the stream: invalidates in-flight writes, clears the end signal so a signal policy can't
  /// read the old stream's last one, and fetches the new 1st page, which reports [trigger]. Completes
  /// with that page's failure, if any.
  Future<Exception?> reset(FetchTrigger trigger) {
    rowTransitionsNotifier.settle();
    final generation = ++_generation;
    _lastFailedPageIndex = null;
    _lastPageSignal = null;
    pagingStateNotifier.value = PagingState();

    // Once the current work is done, so a reload's events fire before its page is asked for, and resets
    // made in one go send one request.
    return .microtask(() => generation != _generation ? null : fetchNextPage(trigger: trigger));
  }

  /// Replaces the loaded pages with [pages] atomically, recording [lastSignal] as the new end signal.
  void commit(List<LoadedPage<T>> pages, {Object? lastSignal}) {
    _generation++;
    _lastPageSignal = lastSignal;
    pagingStateNotifier.value = PagingState(pages: pages, hasNextPage: hasMoreAfter(pages));
  }

  /// Puts back a stream parked while searching: its [state], and the end [signal] it had.
  void restore(PagingState<T> state, {required Object? signal}) {
    rowTransitionsNotifier.settle();
    _generation++;
    _lastFailedPageIndex = null;
    _lastPageSignal = signal;
    pagingStateNotifier.value = state;
  }

  /// Leaves the work in flight stale and reserves no more pages. Call from the list's `dispose`.
  void dispose() {
    _generation++; // a reload outliving the list must not write into it
    _disposeTripwire.trip();
    pagingStateNotifier.dispose();
  }
}
