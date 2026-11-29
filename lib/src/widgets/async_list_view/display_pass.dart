import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show ValueGetter;
import 'package:meta/meta.dart';

import '/src/data/edits/edits.dart';
import '/src/data/grouping/grouping.dart';
import '/src/data/pagination/pagination.dart';
import '/src/data/search/search.dart';
import '/src/data/source/source.dart';
import 'pager.dart';
import 'search_session.dart';

/// What renders, and the ids in it.
typedef _Display<T extends Object> = ({PagingState<T> pagingState, Set<Object> shownIds});

/// The async engine's display pass: the loaded pages as the list shows them, in sections, and whether
/// an empty screen pages on.
@internal
final class DisplayPass<T extends Object>({
  /// The pages, and where their stream ends.
  required final Pager<T> pager,

  /// The id getter and the end and empty-page rules, as the list holds them now.
  required final ValueGetter<AsyncSource<T>> sourceGetter,

  /// Sections the rows, and places a new item in its group.
  required final ValueGetter<Grouping<T>> groupingGetter,

  /// What shows: the feed, a search's results, or the feed filtered.
  required final ValueGetter<CommittedSearch<T>> committedSearchGetter,

  /// The edits laid over the pages.
  required final EditStoreNotifier<T> editStoreNotifier,
}) {
  /// Memo for [_displayFor], keyed on the paging state, the edit counter, the committed search and,
  /// while edits are pending, the grouping. One cell, so the parts can't drift.
  ({
    PagingState<T> raw,
    int editStamp,
    CommittedSearch<T> committedSearch,
    Grouping<T>? editGrouping,
    _Display<T> display,
  })?
  _displayMemo;

  /// Memo for [sectionsFor], keyed on the shown state and the grouping. Its own cell, so an inline
  /// grouping doesn't re-run [_displayFor].
  ({PagingState<T> shownState, Grouping<T> grouping, Sections<T> sections})? _sectionsMemo;

  /// Memo for [shouldAdvancePastEmpty], keyed on the display it reads. A drag asks on every update.
  ({_Display<T> display, bool shouldAdvance})? _advancePastEmptyMemo;

  /// Creates it.
  this;

  /// What the list shows of [pagingState]. While it pages past an empty page, that's the loader, and the
  /// empty surface waits for the true end (or the maxPages give-up).
  PagingState<T> shownStateFor(PagingState<T> pagingState) =>
      shouldAdvancePastEmpty(pagingState) ? PagingState() : _displayFor(pagingState).pagingState;

  /// Whether the item with [id] has a row in what renders now.
  bool isShown(Object id) => _displayFor(pager.pagingStateNotifier.value).shownIds.contains(id);

  /// [shownState]'s rows, in sections.
  Sections<T> sectionsFor(PagingState<T> shownState) {
    final grouping = groupingGetter();
    final sectionsMemo = _sectionsMemo;
    if (sectionsMemo != null &&
        identical(shownState, sectionsMemo.shownState) &&
        identical(grouping, sectionsMemo.grouping)) {
      return sectionsMemo.sections;
    }

    final sections = grouping.sectionsOver(
      // A view, not a copy. Pages never change once built.
      UnmodifiableListView((shownState.pages ?? const []).map((page) => page.items)),
    );
    _sectionsMemo = (shownState: shownState, grouping: grouping, sections: sections);

    return sections;
  }

  /// Whether to page past an empty screen. Emptiness comes off what the user sees, more-available off
  /// the raw pages unless what shows has ended. Gates both the auto-fetch and the loading surface, so
  /// the two can't disagree.
  bool shouldAdvancePastEmpty(PagingState<T> state) {
    final display = _displayFor(state);
    final advancePastEmptyMemo = _advancePastEmptyMemo;
    if (advancePastEmptyMemo != null && identical(display, advancePastEmptyMemo.display)) {
      return advancePastEmptyMemo.shouldAdvance;
    }

    // No page yet isn't an empty list.
    final isEmpty = state.pages != null && display.shownIds.isEmpty;
    final isMoreAvailable =
        display.pagingState.hasNextPage && pager.nextPageIndex(state.pages) != null;
    final shouldAdvance =
        // The user emptied it, not the server, so there's more to show.
        (isEmpty && state.flattenItems().isNotEmpty && isMoreAvailable) ||
        sourceGetter().onEmptyPage.shouldAdvance(
          EmptyPageContext(
            isEmpty: isEmpty,
            isMoreAvailable: isMoreAvailable,
            pagesLoaded: state.pages?.length ?? 0,
          ),
        );
    _advancePastEmptyMemo = (display: display, shouldAdvance: shouldAdvance);

    return shouldAdvance;
  }

  /// What renders and the ids in it: [pagingState] with local edits applied, overlap duplicates
  /// dropped and a local query's filter last. The pages stay raw, why in APPENDIX.md, `overlap-dedup`.
  _Display<T> _displayFor(PagingState<T> pagingState) {
    final pages = pagingState.pages;
    if (pages == null) return (pagingState: pagingState, shownIds: const {});

    // Only edits read it, so an inline grouping keeps de-dup cached.
    final editGrouping = editStoreNotifier.isEmpty ? null : groupingGetter();
    // Not keyed on the filter, so a new one waits for the next commit or data change.
    final committedSearch = committedSearchGetter();
    final displayMemo = _displayMemo;
    if (displayMemo != null &&
        identical(pagingState, displayMemo.raw) &&
        displayMemo.editStamp == editStoreNotifier.value &&
        identical(committedSearch, displayMemo.committedSearch) &&
        identical(editGrouping, displayMemo.editGrouping)) {
      return displayMemo.display;
    }

    final editedDisplay = editStoreNotifier.isEmpty
        ? _dedupedDisplay(pagingState)
        : _editedDisplay(pagingState, pages, isSearchMode: committedSearch.displayKind.isResults);
    final filter = committedSearch.displayKind != .filtered
        ? null
        : sourceGetter().search.filter ?? committedSearch.search.filter;
    final display = filter == null
        ? editedDisplay
        : _filteredDisplay(editedDisplay, filter, committedSearch.query);
    _displayMemo = (
      raw: pagingState,
      editStamp: editStoreNotifier.value,
      committedSearch: committedSearch,
      editGrouping: editGrouping,
      display: display,
    );

    return display;
  }

  /// No edits keeps the plain de-dup pass, the one benchmark/micro/dedup_scaling.dart measures.
  _Display<T> _dedupedDisplay(PagingState<T> pagingState) {
    final itemIdGetter = sourceGetter().itemIdGetter;
    final seenIds = <Object>{};

    return (
      pagingState: pagingState.filterItems((item) => seenIds.add(itemIdGetter(item))),
      shownIds: seenIds,
    );
  }

  _Display<T> _editedDisplay(
    PagingState<T> pagingState,
    List<LoadedPage<T>> pages, {
    required bool isSearchMode,
  }) {
    final source = sourceGetter();
    final comparator = pager.comparatorFor(isSearchMode: isSearchMode);
    final (pages: displayPages, :shownIds) = editStoreNotifier.applyTo(
      pages,
      itemIdGetter: source.itemIdGetter,
      groupOf: groupingGetter().groupOf,
      acceptsNewItems: !isSearchMode, // only the server knows what matches the query
      sortedPlacement: comparator == null
          ? null
          : (
              comparator: comparator,
              mayHaveRowsAfter: pagingState.hasNextPage || !source.endPolicy.stopsAtDataEnd,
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
    final itemIdGetter = sourceGetter().itemIdGetter;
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
}
