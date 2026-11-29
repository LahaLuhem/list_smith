part of '../group_order_policy.dart';

/// Gathers each group into one section, wherever its items arrive. The default.
@Deprecated('Groups gather on their own now.')
final class const RepairHeadersPolicy() extends GroupOrderPolicy {
  /// Creates it.
  @Deprecated('Groups gather on their own now.')
  this;

  @override
  String toString() => 'RepairHeadersPolicy()';
}
