import 'package:flutter/foundation.dart';

import '/src/data/observer/observer.dart';
import '/src/data/pagination/pagination.dart';
import '/src/data/refresh/refresh.dart';
import '/src/data/search/search.dart';
import '/src/data/source/source.dart';
import '/src/utils/query_debouncer.dart';
import 'pager.dart';
import 'reload_run.dart';
import 'run_slot.dart';

/// The async engine's search side: the committed search, the feed parked while searching, and the
/// commits that move between them, typed or from code.
@internal
final class SearchSession<T extends Object>({
  /// The pages a commit parks, restores or restarts.
  required final Pager<T> pager,

  /// Where a commit's restart or restore runs.
  required final RunSlot<T> runSlot,

  /// The search and end policy, as the list holds them now.
  required final ValueGetter<AsyncSource<T>> sourceGetter,

  /// Hears each commit. Null is silent.
  required final ValueGetter<ListSmithObserver?> observerGetter,

  /// What the search field holds now.
  required final ValueGetter<String> fieldQueryGetter,

  /// How long typing settles before it commits.
  required final ValueGetter<Duration> searchDebounceGetter,

  /// The shortest trimmed query that searches.
  required final ValueGetter<int> minSearchLengthGetter,

  /// Called after a commit that keeps the feed, which nothing else hears.
  required final VoidCallback onFeedKept,
}) {
  late final _debouncer = QueryDebouncer(onCommitted: _onSearchCommitted);

  /// The committed search. Search mode is read off it, never off the live `search:`.
  final committedSearchNotifier = ValueNotifier(
    CommittedSearch(
      QueryDebouncer.searchQueryOf(fieldQueryGetter(), minSearchLength: minSearchLengthGetter()),
      search: sourceGetter().search,
      isFeedWhole: false, // nothing's loaded yet
    ),
  );

  /// The normal-mode stream kept aside while searching, for [KeepCachePolicy].
  _NormalSnapshot<T>? _normalSnapshot;

  /// Creates it.
  this;

  /// When each page of the feed parked while searching was read, none while nothing's parked.
  Iterable<int> get parkedReadStamps =>
      (_normalSnapshot?.state.pages ?? const []).map((page) => page.readStamp);

  /// Books [trigger] against the feed parked while searching, if there is one.
  void oweParkedFeed(FetchTrigger trigger) => _normalSnapshot?.owe(trigger);

  /// Drops the feed parked while searching, so clearing the query reads it from page 0.
  void dropParkedFeed() => _normalSnapshot = null;

  /// Commits what the field holds once typing settles.
  void scheduleTyped() => _debouncer.schedule(
    fieldQueryGetter(),
    searchDebounceGetter(),
    minSearchLength: minSearchLengthGetter(),
    committedQuery: committedSearchNotifier.value.query,
  );

  /// Commits [query] from code, through [fetchPage] if passed, as `ListSmithController.search` does.
  Future<void> search(
    String query, {
    SearchPageFetcher<T>? fetchPage,
    Duration? searchDebounce,
    int? minSearchLength,
  }) {
    final source = sourceGetter();
    assert(
      source.supportsSearch,
      'search() needs a list with search. Pass search: AsyncSearch(...) or LocalSearch(...) to '
      'ListSmith.async.',
    );
    assert(
      fetchPage == null || source.search.resultsFetcher != null,
      'A LocalSearch filters the rows the list holds, so search() takes no fetchPage there.',
    );
    assert(
      fetchPage == null || !source.endPolicy.requiresSignal || fetchPage.signalKind != .none,
      'This end policy needs a signal-reporting search fetcher. Build the one passed to search() '
      'with SearchPageFetcher.withSignal.',
    );
    if (!source.supportsSearch) return Future.syncValue(null);

    return _debouncer.scheduleFromCode(
      query,
      searchDebounce ?? searchDebounceGetter(),
      minSearchLength: minSearchLength ?? minSearchLengthGetter(),
      committedQuery: committedSearchNotifier.value.query,
      onCommitted: (query) => _commitFromCode(query, fetchPage: fetchPage),
    );
  }

  /// Goes back to what the field holds, as `ListSmithController.endSearch` does.
  Future<void> endSearch() {
    final searchQuery = QueryDebouncer.searchQueryOf(
      fieldQueryGetter(),
      minSearchLength: minSearchLengthGetter(),
    );
    final committedSearch = committedSearchNotifier.value;
    if (committedSearch.query == searchQuery && committedSearch.fetchPage == null) {
      _debouncer.cancel(); // a call still waiting

      return Future.syncValue(null);
    }

    return landOnField();
  }

  /// Commits what the field holds on the next tick, as its own event, whatever shows now.
  Future<void> landOnField() => _debouncer.scheduleFromCode(
    fieldQueryGetter(),
    .zero,
    minSearchLength: minSearchLengthGetter(),
    committedQuery: committedSearchNotifier.value.query,
    onCommitted: _commitFromCode,
  );

  /// Lets a caller still waiting go, and stops listening. Call from the list's `dispose`.
  void dispose() {
    _debouncer.cancel();
    committedSearchNotifier.dispose();
  }

  /// Completes once the run committing [query] starts is done.
  Future<void> _commitFromCode(String query, {SearchPageFetcher<T>? fetchPage}) =>
      _onSearchCommitted(query, fetchPage: fetchPage)?.doneFuture ?? Future.syncValue(null);

  /// The run the commit starts, or null when the feed stays or a kept one comes back owing nothing.
  ReloadRun<T>? _onSearchCommitted(String query, {SearchPageFetcher<T>? fetchPage}) {
    final source = sourceGetter();
    final observer = observerGetter();
    final wasSearching = committedSearchNotifier.value.displayKind.isResults;
    // The feed a filter would show: parked while results show, and gone under ReplaceCachePolicy.
    final feedState = wasSearching ? _normalSnapshot?.state : pager.pagingStateNotifier.value;
    final committedSearch = CommittedSearch(
      query,
      search: source.search,
      fetchPage: fetchPage,
      isFeedWhole: feedState != null && pager.isWhole(feedState),
    );
    final isSearching = committedSearch.displayKind.isResults;

    committedSearchNotifier.value = committedSearch;
    if (!wasSearching && !isSearching) {
      // The feed stays, so nothing parks, restores or reloads.
      observer?.onQueryCommitted(query);
      // Nothing else hears a filter change, and the screen it leaves may need the next page.
      onFeedKept();

      return null;
    }

    final (:keptSnapshot, :reloadRun) = _runCacheAction(
      source.search.cacheActionFor(wasSearching: wasSearching, isSearching: isSearching),
    );

    observer?.onQueryCommitted(query);
    if (wasSearching != isSearching) {
      observer?.onSearchModeChanged(isSearchMode: isSearching);
    }
    if (keptSnapshot == null) {
      observer?.onReload(.queryChanged); // reset, not restored

      return reloadRun;
    }
    // Paid after the query facts, so the observer's events stay in order.
    final debtFetchTrigger = keptSnapshot.debtFetchTrigger;

    return debtFetchTrigger == null
        ? reloadRun
        : runSlot.runReload(debtFetchTrigger, reload: const ReloadToCurrentDepth()).reloadRun;
  }

  /// Parks, restores or restarts the stream as [cacheAction] says. Returns the feed it put back, if
  /// any, and the run it started.
  ({_NormalSnapshot<T>? keptSnapshot, ReloadRun<T>? reloadRun}) _runCacheAction(
    CacheAction cacheAction,
  ) {
    final keptSnapshot = cacheAction != .restoreNormal ? null : _normalSnapshot;
    if (keptSnapshot != null) {
      return (keptSnapshot: keptSnapshot, reloadRun: _restoreFeed(keptSnapshot));
    }

    if (cacheAction == .snapshotThenRefresh) _parkFeed();

    return (
      keptSnapshot: null,
      reloadRun: runSlot.startRun(.queryChanged, (reloadRun) => reloadRun.reset()),
    );
  }

  /// Puts the feed aside while searching. Settled, since a restore re-fetches over both flags anyway.
  void _parkFeed() {
    final runningReload = runSlot.runningReload;
    _normalSnapshot = _NormalSnapshot(
      state: pager.pagingStateNotifier.value.settled(),
      signal: pager.lastPageSignal,
      // The restart strands a live run, so the feed inherits its ask.
      debtFetchTrigger: runningReload == null || runningReload.isStale
          ? null
          : runningReload.pendingAsk,
    );
  }

  /// Puts the feed kept while searching back. The run that loads its owed 1st page, if any.
  ReloadRun<T>? _restoreFeed(_NormalSnapshot<T> snapshot) {
    _normalSnapshot = null;
    pager.restore(snapshot.state, signal: snapshot.signal);
    // Parked before its 1st page landed, so that page is still owed, unless a debt's reload fetches it
    // anyway.
    if (snapshot.state.resolveStatus() == .loadingFirstPage && snapshot.debtFetchTrigger == null) {
      return runSlot.startRun(.initialLoad, (reloadRun) => reloadRun.reset());
    }

    return null;
  }
}

/// What the list shows, the feed when [query] is empty. A new one per commit, for the scroll start
/// to key on.
@internal
final class CommittedSearch<T extends Object>(
  /// The committed query, trimmed and gated, empty for the feed.
  final String query, {

  /// The search it was committed under, which serves it until a kind change lands.
  required final Search<T> search,

  /// Whether the list held its whole feed at the commit.
  required bool isFeedWhole,

  /// Where its pages come from, null for the search's own.
  final SearchPageFetcher<T>? fetchPage,
}) {
  /// What [search] made of [query]. A fetcher passed with it names the route, so it fetches.
  final DisplayKind displayKind = search.displayKindFor(
    query,
    isFeedWhole: fetchPage == null && isFeedWhole,
  );

  /// Creates it.
  this;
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
  void owe(FetchTrigger trigger) => debtFetchTrigger = stronger(debtFetchTrigger, trigger);
}
