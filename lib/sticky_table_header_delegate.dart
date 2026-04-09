import 'package:flutter/material.dart';

class StickyTableHeaderDelegate extends SliverPersistentHeaderDelegate {
  final Widget child;
  final double minHeaderHeight;
  final double maxHeaderHeight;

  StickyTableHeaderDelegate({
    required this.child,
    this.minHeaderHeight = 40.0,
    this.maxHeaderHeight = 40.0,
  });

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return child;
  }

  @override
  double get maxExtent => maxHeaderHeight;

  @override
  double get minExtent => minHeaderHeight;

  @override
  bool shouldRebuild(covariant StickyTableHeaderDelegate oldDelegate) {
    return oldDelegate.child != child ||
        oldDelegate.minHeaderHeight != minHeaderHeight ||
        oldDelegate.maxHeaderHeight != maxHeaderHeight;
  }
}
