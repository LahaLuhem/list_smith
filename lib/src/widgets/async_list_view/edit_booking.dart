import 'package:flutter/widgets.dart';
import 'package:meta/meta.dart';

import '/src/data/edits/edits.dart';
import '/src/data/source/source.dart';
import '../row_transitions_notifier.dart';
import 'display_pass.dart';

/// The async engine's edits: books each one in the edit store, animating the row it adds or takes
/// when the source has an [EditTransition] and motion is allowed.
@internal
final class EditBooking<T extends Object>({
  /// Where each edit is booked.
  required final EditStoreNotifier<T> editStoreNotifier,

  /// The rows an edit animates in and out.
  required final RowTransitionsNotifier<T> rowTransitionsNotifier,

  /// Whether a row shows, which decides if an edit animates.
  required final DisplayPass<T> displayPass,

  /// The id getter and the edit transition, as the list holds them now.
  required final ValueGetter<AsyncSource<T>> sourceGetter,

  /// The axis a leaving row shrinks along.
  required final ValueGetter<Axis> scrollDirectionGetter,

  /// False when the platform asks for less motion, or once the list is gone.
  required final ValueGetter<bool> isMotionAllowedGetter,
}) {
  /// Creates it.
  this;

  /// Shows [item] at once, over its loaded copy or as a new row.
  void upsert(T item) => _bookGrowingIn(item, () => _edit(item, item));

  /// Shows [draft] until [commit] answers, then the item it saved, or rolls the draft back.
  Future<void> upsertAsync(
    T draft, {
    required Future<T> commit,
    ValueSetter<Exception>? onFailure,
  }) async {
    final itemIdGetter = sourceGetter().itemIdGetter;
    final draftId = itemIdGetter(draft);
    final pendingEdit = editStoreNotifier.pendingEdit(draftId, draft);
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

  /// Hides every loaded copy of [item] at once.
  void remove(T item) => _bookShrinkingOut(item, () => _edit(item, null));

  /// Hides [item] until [commit] answers, or brings it back.
  Future<void> removeAsync(
    T item, {
    required Future<void> commit,
    ValueSetter<Exception>? onFailure,
  }) async {
    final pendingEdit = editStoreNotifier.pendingEdit(sourceGetter().itemIdGetter(item), null);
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

    final id = sourceGetter().itemIdGetter(item);
    final wasShown = displayPass.isShown(id);
    book();
    final isNewRow = !wasShown && displayPass.isShown(id);
    rowTransitionsNotifier.upsert(id, isNewRow: isNewRow, duration: animation.duration);

    return isNewRow;
  }

  void _bookShrinkingOut(T item, VoidCallback book) {
    final animation = _resolveEditAnimation();
    final id = sourceGetter().itemIdGetter(item);
    if (animation == null || !displayPass.isShown(id)) {
      book();

      return;
    }

    rowTransitionsNotifier.remove(
      id,
      bookRemoval: book,
      duration: animation.duration,
      axis: scrollDirectionGetter(),
    );
  }

  /// The edit transition, unless there is none or no motion is allowed.
  AnimatedEditTransition? _resolveEditAnimation() => switch (sourceGetter().editTransition) {
    final AnimatedEditTransition transition when isMotionAllowedGetter() => transition,
    AnimatedEditTransition() || NoEditTransition() => null,
  };

  void _edit(T item, T? editedItem) =>
      editStoreNotifier.book(sourceGetter().itemIdGetter(item), editedItem);
}
