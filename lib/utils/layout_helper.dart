import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Shared responsive layout helpers separating OS/form-factor desktop chrome
/// from phone landscape orientation.
abstract final class FoliateLayout {
  /// Minimum logical width required before showing wide desktop navigation
  /// rails, side panels, or desktop bottom scrubbers.
  static const double desktopWidthBreakpoint = 850.0;

  /// Material tablet/compact breakpoint based on shortest viewport side.
  static const double tabletShortestSideBreakpoint = 600.0;

  /// Minimum width required to render two-column spread pages comfortably
  /// (e.g. Android tablets or large phones in landscape).
  static const double twoPageMinWidth = 600.0;

  /// Desktop-style sidebars, hover scrubbers, and desktop navigation rails
  /// have been removed in favor of a unified Android mobile-first HUD.
  static bool useDesktopChrome(
    BuildContext context, {
    double? layoutWidth,
  }) =>
      false;

  /// Pure helper retained for compatibility; desktop chrome is always disabled.
  static bool useDesktopChromeForMetrics({
    required Size screenSize,
    double? layoutWidth,
    TargetPlatform? platform,
    bool isWeb = kIsWeb,
  }) =>
      false;

  /// Determines whether two-page landscape spread rendering should be active,
  /// independent of desktop vs mobile HUD chrome.
  static bool useTwoPageSpread({
    required double width,
    required double height,
    required bool twoPagesLandscape,
    required bool isDesktopChrome,
  }) {
    if (width <= height || width < twoPageMinWidth) return false;
    return twoPagesLandscape || isDesktopChrome;
  }
}
