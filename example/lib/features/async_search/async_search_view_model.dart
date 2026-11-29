import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier, ValueSetter;
import 'package:list_smith/list_smith.dart';
import 'package:listenable_collections/listenable_collections.dart';
import 'package:pmvvm/pmvvm.dart';

import '/features/core/data/models/demo_item.dart';
import '/features/core/mixins/failure_injection_mixin.dart';
import '/features/core/mixins/search_query_mixin.dart';
import '/features/core/repos/demo_repository.dart';

final class AsyncSearchViewModel() extends ViewModel with SearchQueryMixin, FailureInjectionMixin {
  static const _maxLoggedEvents = 50;

  /// Typed, it also matches 113 and 130 to 137, so the lookup's own endpoint shows.
  static const scannedCode = '13';

  final _repository = DemoRepository();
  final _shouldKeepCacheNotifier = ValueNotifier(false);
  final _shouldFilterLoadedNotifier = ValueNotifier(false);
  final _shouldLoadMoreNotifier = ValueNotifier(false);
  final _eventsNotifier = ListNotifier<String>();

  late final observer = _EventLogObserver(_record);

  final controller = ListSmithController<DemoItem>();

  late final _lookUpFetcher = SearchPageFetcher(
    (request) => withInjectedFailures(
      _repository.lookUpFetchPage(request.query, request.pageIndex, request.pageSize),
    ),
  );

  ValueListenable<bool> get shouldKeepCacheListenable => _shouldKeepCacheNotifier;

  ValueListenable<bool> get shouldFilterLoadedListenable => _shouldFilterLoadedNotifier;

  ValueListenable<bool> get shouldLoadMoreListenable => _shouldLoadMoreNotifier;

  ValueListenable<List<String>> get eventsListenable => _eventsNotifier;

  Future<Iterable<DemoItem>> fetchPage(PageRequest request) =>
      withInjectedFailures(_repository.fetchPage(request.pageIndex, request.pageSize));

  Future<Iterable<DemoItem>> searchFetchPage(SearchPageRequest request) => withInjectedFailures(
    _repository.searchFetchPage(request.query, request.pageIndex, request.pageSize),
  );

  // Wiring only.
  // coverage:ignore-start
  // Torn off as an onChanged callback, so it can't be a setter.
  // ignore: use_setters_to_change_properties
  void onKeepCacheToggled({required bool value}) => _shouldKeepCacheNotifier.value = value;
  // coverage:ignore-end

  // Torn off as an onChanged callback, so it can't be a setter.
  // ignore: use_setters_to_change_properties
  void onFilterLoadedToggled({required bool value}) => _shouldFilterLoadedNotifier.value = value;

  // Wiring only.
  // coverage:ignore-start
  // Torn off as an onChanged callback, so it can't be a setter.
  // ignore: use_setters_to_change_properties
  void onLoadMoreToggled({required bool value}) => _shouldLoadMoreNotifier.value = value;
  // coverage:ignore-end

  /// A scan stand-in: no wait, and its own endpoint, unless filtering, which takes none.
  Future<void> onLookUpPressed() => controller.search(
    scannedCode,
    fetchPage: _shouldFilterLoadedNotifier.value ? null : _lookUpFetcher,
    searchDebounce: .zero,
  );

  Future<void> onEndSearchPressed() => controller.endSearch();

  void clearLog() => _eventsNotifier.clear();

  void _record(String event) {
    _eventsNotifier.insert(0, event);
    if (_eventsNotifier.length > _maxLoggedEvents) _eventsNotifier.removeLast();
  }

  @override
  void dispose() {
    _shouldKeepCacheNotifier.dispose();
    _shouldFilterLoadedNotifier.dispose();
    _shouldLoadMoreNotifier.dispose();
    _eventsNotifier.dispose();

    super.dispose();
  }
}

final class _EventLogObserver(final ValueSetter<String> _record) extends ListSmithObserver {
  @override
  void onPageLoaded(int pageIndex, int itemCount, {required bool isSearchMode}) =>
      _record('onPageLoaded  page $pageIndex · $itemCount items${isSearchMode ? ' · search' : ''}');

  @override
  void onError(Exception exception, StackTrace stackTrace) => _record('onError  $exception');

  @override
  void onReload(FetchTrigger trigger) => _record('onReload  ${trigger.name}');

  @override
  void onQueryCommitted(String query) =>
      _record(query.isEmpty ? 'onQueryCommitted  (cleared)' : 'onQueryCommitted  "$query"');

  @override
  void onSearchModeChanged({required bool isSearchMode}) =>
      _record('onSearchModeChanged  ${isSearchMode ? 'entered search' : 'left search'}');
}
