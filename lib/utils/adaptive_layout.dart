import 'package:flutter/material.dart';

/// Helper class to provide optimized padding for landscape mode
/// Use this throughout the app to make better use of horizontal space
class AdaptiveLayout {
  /// Returns horizontal padding based on orientation
  /// Landscape: minimal padding (4px) to use full width
  /// Portrait: normal padding (16px) for better readability
  static EdgeInsets getHorizontalPadding(
    BuildContext context, {
    double? portrait,
    double? landscape,
  }) {
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final defaultPortrait = portrait ?? 16.0;
    final defaultLandscape = landscape ?? 4.0;

    return EdgeInsets.symmetric(
      horizontal: isLandscape ? defaultLandscape : defaultPortrait,
    );
  }

  /// Standard bottom padding to avoid navigation bar overlap
  static const double kBottomPadding = 120.0;

  /// Returns full EdgeInsets based on orientation
  static EdgeInsets getAdaptivePadding(
    BuildContext context, {
    double? portraitH,
    double? portraitV,
    double? landscapeH,
    double? landscapeV,
    double? bottomBreath, // Extra padding at bottom
  }) {
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    final h = isLandscape ? (landscapeH ?? 4.0) : (portraitH ?? 16.0);
    final v = isLandscape ? (landscapeV ?? 8.0) : (portraitV ?? 16.0);

    final bottomPadding = MediaQuery.of(context).viewPadding.bottom;
    final b = bottomBreath ?? v;

    return EdgeInsets.only(
      left: h,
      right: h,
      top: v,
      bottom: b + bottomPadding,
    );
  }

  /// Returns margin based on orientation
  static EdgeInsets getAdaptiveMargin(
    BuildContext context, {
    double? portraitH,
    double? portraitV,
    double? landscapeH,
    double? landscapeV,
  }) {
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    return EdgeInsets.symmetric(
      horizontal: isLandscape ? (landscapeH ?? 0.0) : (portraitH ?? 16.0),
      vertical: isLandscape ? (landscapeV ?? 4.0) : (portraitV ?? 8.0),
    );
  }

  /// Check if current device is in landscape mode
  static bool isLandscape(BuildContext context) {
    return MediaQuery.of(context).orientation == Orientation.landscape;
  }

  /// Get adaptive font size based on orientation
  static double adaptiveFontSize(
    BuildContext context, {
    required double portrait,
    double? landscape,
  }) {
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    return isLandscape ? (landscape ?? portrait * 0.9) : portrait;
  }
}
