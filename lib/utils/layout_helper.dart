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

  /// Minimum width required to render two-column spread pages comfortably.
  static const double twoPageMinWidth = 600.0;

  /// Returns whether desktop-style chrome (navigation rail, docked side panel,
  /// hover scrubber) should be active.
  ///
  /// Phones rotated into landscape (e.g., 900x400 logical dp on Android/iOS)
  /// remain in the mobile UI, while desktop OSes (`Linux`, `macOS`, `Windows`,
  /// `Web`) and tablets (`shortestSide >= 600`) adopt wide desktop chrome when
  /// [layoutWidth] (or screen width) reaches [desktopWidthBreakpoint].
  static bool useDesktopChrome(
    BuildContext context, {
    double? layoutWidth,
  }) {
    final media = MediaQuery.maybeOf(context);
    final size = media?.size ?? Size.zero;
    return useDesktopChromeForMetrics(
      screenSize: size,
      layoutWidth: layoutWidth,
      platform: Theme.of(context).platform,
      isWeb: kIsWeb,
    );
  }

  /// Pure computation helper for desktop-chrome detection, testable without a
  /// live widget tree.
  static bool useDesktopChromeForMetrics({
    required Size screenSize,
    double? layoutWidth,
    TargetPlatform? platform,
    bool isWeb = kIsWeb,
  }) {
    final effectiveWidth = layoutWidth ?? screenSize.width;
    if (effectiveWidth < desktopWidthBreakpoint) return false;

    final resolvedPlatform = platform ?? defaultTargetPlatform;
    final isDesktopOs = isWeb ||
        resolvedPlatform == TargetPlatform.linux ||
        resolvedPlatform == TargetPlatform.macOS ||
        resolvedPlatform == TargetPlatform.windows;

    return isDesktopOs ||
        screenSize.shortestSide >= tabletShortestSideBreakpoint;
  }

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
