part of '../empty_page_behaviour.dart';

/// Shows the empty surface as soon as a page comes back with no items, fetching no further. The default.
///
/// With a query showing, that's the no-results builder instead. Under an end policy that continues past
/// empty pages this parks the list on the 1st empty one, so pass [AdvanceToFirstNonEmpty] to page through.
final class const ShowEmptySurface() extends EmptyPageBehaviour {
  /// Creates it.
  this;

  @override
  @internal
  bool shouldAdvance(EmptyPageContext context) => false;

  @override
  String toString() => 'ShowEmptySurface()';
}
