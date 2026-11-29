part of '../group_order_policy.dart';

/// Throws a [StateError] when a group key comes back after its section ended, in release too.
@Deprecated(
  "Out-of-order pages gather into their sections now, so there's nothing left to fail on.",
)
final class const FailOnUnorderedPolicy() extends GroupOrderPolicy {
  /// Creates it.
  @Deprecated(
    "Out-of-order pages gather into their sections now, so there's nothing left to fail on.",
  )
  this;

  @override
  String toString() => 'FailOnUnorderedPolicy()';
}
