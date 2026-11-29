/// @docImport '../list_smith.dart';
library;

import 'dart:async';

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
import '/src/utils/tripwire.dart';
import '../paged_view.dart';
import '../refresh_binding.dart';
import '../reload_error_motion.dart';
import '../row_transitions_notifier.dart';
import 'display_pass.dart';
import 'edit_booking.dart';
import 'pager.dart';
import 'run_slot.dart';
import 'search_session.dart';

/// The async engine behind [ListSmith.async]. Its parts own the pages and their fetches, what shows,
/// the reloads, the search and the edits, and this widget wires them to the screen and the controller.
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
  final _editStoreNotifier = EditStoreNotifier<T>();

  /// The rows edits are animating. Idle unless the source has an [EditTransition].
  late final _rowTransitionsNotifier = RowTransitionsNotifier<T>(vsync: this);

  late final Pager<T> _pager;
  late final RunSlot<T> _runSlot;
  late final SearchSession<T> _searchSession;
  late final DisplayPass<T> _displayPass;
  late final EditBooking<T> _editBooking;

  /// Tripped by the 1st [didChangeDependencies], which attaches the controller.
  final _attachTripwire = Tripwire();

  /// The reload error coming and going.
  late final _reloadErrorMotion = ReloadErrorMotion(vsync: this);

  /// How far a pull pushes the list now. The refresh binding writes it, the rows hold still against it.
  final _pullExtentNotifier = ValueNotifier<double>(0);

  @override
  void initState() {
    super.initState();

    // The pager reads the committed search the session holds, and the session drives the pager, so
    // the parts reach each other through getters.
    _pager = Pager(
      sourceGetter: () => widget.source,
      observerGetter: () => widget.observer,
      committedSearchGetter: () => _searchSession.committedSearchNotifier.value,
      editStoreNotifier: _editStoreNotifier,
      rowTransitionsNotifier: _rowTransitionsNotifier,
    );
    _runSlot = RunSlot(
      pager: _pager,
      observerGetter: () => widget.observer,
      onAsked: (trigger) => _searchSession.oweParkedFeed(trigger),
    );
    _searchSession = SearchSession(
      pager: _pager,
      runSlot: _runSlot,
      sourceGetter: () => widget.source,
      observerGetter: () => widget.observer,
      fieldQueryGetter: () => widget.query,
      searchDebounceGetter: () => widget.searchDebounce,
      minSearchLengthGetter: () => widget.minSearchLength,
      onFeedKept: _maybeAdvancePastEmptyPage,
    );
    _displayPass = DisplayPass(
      pager: _pager,
      sourceGetter: () => widget.source,
      groupingGetter: () => widget.grouping,
      committedSearchGetter: () => _searchSession.committedSearchNotifier.value,
      editStoreNotifier: _editStoreNotifier,
    );
    _editBooking = EditBooking(
      editStoreNotifier: _editStoreNotifier,
      rowTransitionsNotifier: _rowTransitionsNotifier,
      displayPass: _displayPass,
      sourceGetter: () => widget.source,
      scrollDirectionGetter: () => widget.scrollConfig.scrollDirection,
      isMotionAllowedGetter: _isMotionAllowed,
    );
    _pager.pagingStateNotifier
      ..addListener(_dropDeadEdits)
      ..addListener(_maybeAdvancePastEmptyPage)
      ..addListener(_followReloadError);
    _editStoreNotifier.addListener(_maybeAdvancePastEmptyPage);
    // A run too, so a reload asked meanwhile meets this load instead of cutting it.
    _runSlot.startRun(.initialLoad, (reloadRun) => reloadRun.reset());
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
    final committedSearch = _searchSession.committedSearchNotifier.value;
    // Each kind's own route, since a new wholeFeedBehaviour waits for the next commit.
    if (widget.source.search.displayKindFor(committedSearch.query, isFeedWhole: false) !=
        committedSearch.search.displayKindFor(committedSearch.query, isFeedWhole: false)) {
      // The search changed kind under the query, so the field's lands again under the new one.
      unawaited(_searchSession.landOnField());
    } else if (widget.query != oldWidget.query) {
      _searchSession.scheduleTyped();
    }
    // Turned off mid-animation: a leaving row would otherwise build its deleted item again.
    if (widget.source.editTransition is NoEditTransition) _rowTransitionsNotifier.settle();
  }

  @override
  void dispose() {
    _pager.pagingStateNotifier
      ..removeListener(_dropDeadEdits)
      ..removeListener(_maybeAdvancePastEmptyPage)
      ..removeListener(_followReloadError);
    _pager.dispose(); // before the rest, so a reload outliving the list can't write into it
    widget.controller?.detach();
    _searchSession.dispose();
    _editStoreNotifier.dispose();
    _rowTransitionsNotifier.dispose();
    _reloadErrorMotion.dispose();
    _pullExtentNotifier.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pagedList = TripleValueListenableBuilder(
      firstListenable: _pager.pagingStateNotifier,
      secondListenable: _searchSession.committedSearchNotifier,
      // An edit only needs the rebuild, the display pass reads the edits.
      thirdListenable: _editStoreNotifier,
      builder: (context, state, committedSearch, _, _) {
        final shownState = _displayPass.shownStateFor(state);

        return ValueListenableBuilder(
          valueListenable: _reloadErrorMotion.shownFailureListenable,
          builder: (context, reloadFailure, _) => PagedView(
            state: shownState,
            sections: _displayPass.sectionsFor(shownState),
            onNearEnd: _pager.onNearEnd,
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

  @override
  Future<Exception?> refresh() => _runSlot.runReload(.refresh).outcomeFuture;

  @override
  Future<Exception?> invalidate() => _runSlot.runReload(.invalidated).outcomeFuture;

  @override
  Future<void> reset() {
    widget.observer?.onReload(.invalidated);
    // The kept feed starts over too: the restore falls through to page 0.
    _searchSession.dropParkedFeed();
    final doneFuture = _runSlot.startRun(.invalidated, (reloadRun) => reloadRun.reset()).doneFuture;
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
  }) => _searchSession.search(
    query,
    fetchPage: fetchPage,
    searchDebounce: searchDebounce,
    minSearchLength: minSearchLength,
  );

  @override
  Future<void> endSearch() => _searchSession.endSearch();

  @override
  void upsert(T item) => _editBooking.upsert(item);

  @override
  Future<void> upsertAsync(
    T draft, {
    required Future<T> commit,
    ValueSetter<Exception>? onFailure,
  }) => _editBooking.upsertAsync(draft, commit: commit, onFailure: onFailure);

  @override
  void remove(T item) => _editBooking.remove(item);

  @override
  Future<void> removeAsync(
    T item, {
    required Future<void> commit,
    ValueSetter<Exception>? onFailure,
  }) => _editBooking.removeAsync(item, commit: commit, onFailure: onFailure);

  /// Reads the state as a drag starts, which can be a frame ahead of the screen. None while the reload
  /// error's loader shows a reload, as on the 1st-page loader.
  bool _takesPull() =>
      !(_pager.pagingStateNotifier.value.reloadFailure?.isRetrying ?? false) &&
      widget.source.refresh.takesPull(_shownStatus());

  bool _showsSurface() => switch (_shownStatus()) {
    .loadingFirstPage || .firstPageError || .noItemsFound => true,
    .ongoing || .subsequentPageError || .completed => false,
  };

  PagingStatus _shownStatus() =>
      _displayPass.shownStateFor(_pager.pagingStateNotifier.value).resolveStatus();

  /// Completes once the list shows fresh rows or its own loader, so the indicator never spins beside
  /// that loader.
  Future<void> _refreshFromPull() {
    final reloadRun = _runSlot.runReload(.refresh).reloadRun;
    reloadRun.pullTripwire.trip();

    return reloadRun.handOverFuture;
  }

  /// From a failed reload's error: asks again with its trigger, or waits on the reload already running,
  /// the error showing a loader meanwhile.
  void _retryReload() {
    final pagingStateNotifier = _pager.pagingStateNotifier;
    final pagingState = pagingStateNotifier.value;
    final reloadFailure = pagingState.reloadFailure;
    if (reloadFailure == null) return; // the list moved on since the frame the tap hit

    final runningReload = _runSlot.runningReload;
    final liveReload = runningReload == null || runningReload.isStale ? null : runningReload;
    if (liveReload?.pullTripwire.hasTripped ?? false) return; // its indicator shows it already

    pagingStateNotifier.value = pagingState.reloadRetrying();
    if (liveReload == null) _runSlot.runReload(reloadFailure.trigger);
  }

  /// Asks again for the page that failed, from an error surface.
  void _retryPage() {
    if (_pager.pagingStateNotifier.value.pages == null) {
      _runSlot.startRun(
        .retry,
        (reloadRun) => reloadRun.reset(),
      ); // a run, like every 1st-page load
    } else {
      unawaited(_pager.fetchNextPage());
    }
  }

  /// Pages past an empty page when [EmptyPageBehaviour.shouldAdvance] says so, since with no rows on
  /// screen no row near the end ever asks for the next one.
  void _maybeAdvancePastEmptyPage() {
    if (!_displayPass.shouldAdvancePastEmpty(_pager.pagingStateNotifier.value)) return;

    // Deferred so it never re-enters the state's own notification, re-checked since the state can move
    // in between.
    scheduleMicrotask(() {
      if (mounted && _displayPass.shouldAdvancePastEmpty(_pager.pagingStateNotifier.value)) {
        unawaited(_pager.fetchNextPage());
      }
    });
  }

  /// Parked pages count too, so a feed kept while searching comes back with its edits.
  void _dropDeadEdits() {
    if (_editStoreNotifier.isEmpty) return;

    _editStoreNotifier.dropCaughtUp(
      (_pager.pagingStateNotifier.value.pages ?? const [])
          .map((page) => page.readStamp)
          .followedBy(_searchSession.parkedReadStamps),
    );
  }

  /// False when the platform asks for less motion, or once the list is gone, as when a save answers late.
  bool _isMotionAllowed() => mounted && !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  void _followReloadError() => _reloadErrorMotion.follow(
    _pager.pagingStateNotifier.value.reloadFailure,
    isMotionAllowedGetter: _isMotionAllowed,
  );
}
