import 'dart:async';

import 'package:flutter/foundation.dart' show AsyncValueSetter, ValueGetter, ValueSetter;
import 'package:meta/meta.dart';

import '/src/data/observer/observer.dart';
import '/src/data/pagination/pagination.dart';
import '/src/data/refresh/refresh.dart';
import 'pager.dart';
import 'reload_run.dart';

/// The run slot: the one reload or 1st-page load in flight, which every reload asks through.
@internal
final class RunSlot<T extends Object>({
  /// The pages each run reads and commits.
  required final Pager<T> pager,

  /// Hears each reload a caller started. Null is silent.
  required final ValueGetter<ListSmithObserver?> observerGetter,

  /// Books an ask against a feed parked while searching, which no run reaches.
  required final ValueSetter<FetchTrigger> onAsked,
}) {
  /// The run in flight, a reload or a 1st-page load, null when there is none.
  ReloadRun<T>? _runningReload;

  /// Creates it.
  this;

  /// The run in flight, null when there is none.
  ReloadRun<T>? get runningReload => _runningReload;

  /// The one reload entry point, gesture or code. Join and book rules: APPENDIX reload-run. [reload]
  /// overrides what [_reloadFor] would pick, for a restore paying its debt to depth. The outcome comes
  /// from the run doing the ask: the one started or joined, or the rerun booked.
  ({ReloadRun<T> reloadRun, Future<Exception?> outcomeFuture}) runReload(
    FetchTrigger trigger, {
    Reload? reload,
  }) {
    onAsked(trigger); // asked while searching, so the parked feed owes it too
    final runningReload = _runningReload;
    if (runningReload != null && !runningReload.isStale) {
      return (
        reloadRun: runningReload,
        outcomeFuture: runningReload.trigger == .refresh && trigger == .refresh
            ? runningReload.doneFuture
            : runningReload.book(trigger),
      );
    }

    final startedReloadRun = startRun(
      trigger,
      // Nothing loaded is nothing to keep, whatever the reload.
      (reloadRun) =>
          reloadRun.depth == 0 ? reloadRun.reset() : (reload ?? _reloadFor(trigger)).run(reloadRun),
      announces: true,
    );

    return (reloadRun: startedReloadRun, outcomeFuture: startedReloadRun.doneFuture);
  }

  /// Called directly it cuts in, since [runReload] is where a caller meets the live run.
  ReloadRun<T> startRun(
    FetchTrigger trigger,
    AsyncValueSetter<ReloadRun<T>> work, {
    bool announces = false,
  }) {
    final reloadRun = ReloadRun(pager, trigger);
    _runningReload = reloadRun;
    if (announces) observerGetter()?.onReload(trigger);
    unawaited(
      work(reloadRun).whenComplete(() {
        if (identical(_runningReload, reloadRun)) _runningReload = null;
        reloadRun.finish();
        final rerun = reloadRun.rerun;
        if (rerun == null) return;

        rerun.outcomeCompleter.complete(
          reloadRun.isStale ? null : runReload(rerun.trigger).outcomeFuture,
        );
      }),
    );

    return reloadRun;
  }

  /// A re-read keeps every loaded page, and so does any reload under a filter, whose rows come from all
  /// of them. Otherwise a refresh does what the pull is configured to do, the pager's reset with no pull.
  Reload _reloadFor(FetchTrigger trigger) {
    if (trigger == .invalidated || pager.committedSearchGetter().displayKind == .filtered) {
      return const ReloadToCurrentDepth();
    }

    return switch (pager.sourceGetter().refresh) {
      PullToRefresh(:final reload) => reload,
      NoRefresh() => const ResetToFirstPage(),
    };
  }
}
