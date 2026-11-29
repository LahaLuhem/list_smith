import 'dart:async';

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '/src/data/pagination/pagination.dart';
import '/src/data/refresh/refresh.dart';
import '/src/utils/tripwire.dart';
import 'pager.dart';

/// One run's handle onto the pager, the [ReloadContext] a [Reload] runs through.
///
/// One per run rather than the pager itself, so a run knows its own facts: the trigger its pages
/// report, and whether the list moved on since it began.
@internal
final class ReloadRun<T extends Object>(
  final Pager<T> _pager,

  /// What every page fetched through this run reports.
  final FetchTrigger trigger,
) implements ReloadContext<T> {
  final _doneCompleter = Completer<Exception?>();
  final _handOverCompleter = Completer<void>();

  /// The generation this run belongs to. Its own writes move it along, so only another writer can make
  /// it stale.
  int _epoch = _pager.generation;

  final PagingState<T> _startState = _pager.pagingStateNotifier.value;

  /// Booked by callers that met this run live and must not be lost. Runs once this one is done.
  Rerun? rerun;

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

  /// Creates it.
  this;

  /// Completes with the run's failure once the engine has let go of it, null if it landed or the list
  /// moved on.
  Future<Exception?> get doneFuture => _doneCompleter.future;

  /// Completes once the list shows this run's result or its own loader, whichever comes 1st.
  Future<void> get handOverFuture => _handOverCompleter.future;

  /// What a caller asked of this run that cutting it off would lose: a booked rerun, or the run itself
  /// when a caller asked for it. A 1st-page load the engine started is nobody's ask.
  FetchTrigger? get pendingAsk => switch (trigger) {
    .refresh || .invalidated => stronger(rerun?.trigger, trigger),
    .initialLoad || .nextPage || .retry || .queryChanged => rerun?.trigger,
  };

  @override
  bool get isStale => _pager.generation != _epoch;

  @override
  int get depth => _startState.pages?.length ?? 0;

  @override
  bool get isSignalBased => _pager.signalKind.threadsSignal;

  @override
  Future<(List<T>, Object?)> fetch(int index, Object? previousSignal) async {
    _readStamps[index] = _pager.editStoreNotifier.value;
    _previousSignals[index] = previousSignal;

    try {
      return await _pager.fetchPageRaw(index, previousSignal, trigger);
    } on Exception catch (exception) {
      _exception = exception;

      rethrow;
    }
  }

  @override
  Future<void> commit(List<List<T>> pages, {Object? lastSignal}) async {
    if (isStale) return;
    final source = _pager.sourceGetter();
    final rereadIndexes = resolveRereadIndexes(
      oldPages: (_startState.pages ?? const []).map((page) => page.items),
      freshPages: pages,
      readStamps: _readStamps,
      removalStamps: _pager.removalStampsSince(
        _readStamps.values.min,
        () => _pager.firstItemsById(pages.flattened),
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
            (index) => _pager.fetchPageRaw(index, _previousSignals[index], trigger),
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

    _pager.commit(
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
    _epoch = _pager.generation;
  }

  /// The engine's own restart, out of a [Reload]'s reach. Completes once page 1 lands or fails, or
  /// the list moves on.
  Future<void> reset() async {
    final firstPageFuture = _pager.reset(trigger);
    _epoch = _pager.generation;
    _handOver(); // the loader shows from here
    _firstPageException = await firstPageFuture;
  }

  /// Books [trigger] to run once this one is done, completing with how that rerun goes.
  Future<Exception?> book(FetchTrigger trigger) {
    final rerun = this.rerun ??= Rerun(trigger);
    rerun.trigger = stronger(rerun.trigger, trigger);

    return rerun.outcomeCompleter.future;
  }

  /// Marks the run finished, putting a failed reload's error on the pages it kept unless the list moved
  /// on. The engine calls it once it has let go of the run.
  void finish() {
    final exception = _exception;
    if (exception != null && !isStale) {
      final pagingStateNotifier = _pager.pagingStateNotifier;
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
@internal
final class Rerun(
  /// What the rerun reports, the strongest any caller booked.
  var FetchTrigger trigger,
) {
  /// Every booking caller's outcome: how the rerun went, or null if it never ran.
  final outcomeCompleter = Completer<Exception?>();

  /// Creates it.
  this;
}

/// The stronger of a [pending] ask and the [next] one: a refresh outranks a re-read.
@internal
FetchTrigger stronger(FetchTrigger? pending, FetchTrigger next) =>
    pending == .refresh ? .refresh : next;
