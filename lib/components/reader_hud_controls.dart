import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/models.dart';
import '../theme/theme.dart';

/// Discrete font sizes matching curated reader typographic scale starting at 10pt
const List<double> kReaderFontSizes = [
  10.0,
  12.0,
  14.0,
  16.0,
  18.0,
  21.0,
  25.0,
  30.0,
];

/// Tactile Dotted Font Size Stepper.
///
/// Features a small 'A' on the left, a large 'A' on the right, and a tactile
/// dotted track with discrete snap points. Never displays numeric pt/px labels.
class DottedFontSizeStepper extends StatelessWidget {
  final double currentFontSize;
  final ValueChanged<double> onFontSizeChanged;
  final Color? accentColor;

  const DottedFontSizeStepper({
    super.key,
    required this.currentFontSize,
    required this.onFontSizeChanged,
    this.accentColor,
  });

  int get _currentIndex {
    int closestIdx = 0;
    double minDiff = double.infinity;
    for (int i = 0; i < kReaderFontSizes.length; i++) {
      final diff = (kReaderFontSizes[i] - currentFontSize).abs();
      if (diff < minDiff) {
        minDiff = diff;
        closestIdx = i;
      }
    }
    return closestIdx;
  }

  void _step(int direction) {
    final nextIdx = (_currentIndex + direction).clamp(0, kReaderFontSizes.length - 1);
    if (nextIdx != _currentIndex) {
      HapticFeedback.selectionClick();
      onFontSizeChanged(kReaderFontSizes[nextIdx]);
    }
  }

  void _snapToPosition(double relativeFraction) {
    final targetIdx = (relativeFraction * (kReaderFontSizes.length - 1))
        .round()
        .clamp(0, kReaderFontSizes.length - 1);
    if (targetIdx != _currentIndex) {
      HapticFeedback.selectionClick();
      onFontSizeChanged(kReaderFontSizes[targetIdx]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<FoliateThemeColors>() ??
        FoliateThemeColors.dark;
    final totalSteps = kReaderFontSizes.length;
    final activeIdx = _currentIndex;
    final activeColor = accentColor ?? AdwaitaColors.terracottaDark;

    return RepaintBoundary(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: colors.inputBackground,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.border),
        ),
        child: Row(
          children: [
            // Smaller 'A' button (>= 48dp touch target)
            IconButton(
              icon: const Text(
                'A',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                ),
              ),
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              tooltip: 'Smaller Text',
              onPressed: activeIdx > 0 ? () => _step(-1) : null,
            ),
            const SizedBox(width: 4),

            // Dotted Track with Interactive Gestures
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final trackWidth = constraints.maxWidth;

                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (details) {
                      final fraction = (details.localPosition.dx / trackWidth).clamp(0.0, 1.0);
                      _snapToPosition(fraction);
                    },
                    onHorizontalDragUpdate: (details) {
                      final fraction = (details.localPosition.dx / trackWidth).clamp(0.0, 1.0);
                      _snapToPosition(fraction);
                    },
                    child: SizedBox(
                      height: 36,
                      child: Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          // Base horizontal guide line
                          Center(
                            child: Container(
                              height: 2,
                              margin: const EdgeInsets.symmetric(horizontal: 6),
                              decoration: BoxDecoration(
                                color: colors.border.withValues(alpha: 0.6),
                                borderRadius: BorderRadius.circular(1),
                              ),
                            ),
                          ),

                          // Discrete Snap Dots
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: List.generate(totalSteps, (index) {
                              final isPassed = index <= activeIdx;
                              return Container(
                                width: index == 0 || index == totalSteps - 1 ? 5 : 4,
                                height: index == 0 || index == totalSteps - 1 ? 5 : 4,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: isPassed
                                      ? activeColor
                                      : colors.textMuted.withValues(alpha: 0.4),
                                ),
                              );
                            }),
                          ),

                          // Active Thumb Indicator
                          AnimatedPositioned(
                            duration: const Duration(milliseconds: 140),
                            curve: Curves.easeOutCubic,
                            left: (trackWidth - 16) * (activeIdx / (totalSteps - 1)),
                            child: Container(
                              width: 16,
                              height: 16,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: activeColor,
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.9),
                                  width: 2,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.35),
                                    blurRadius: 4,
                                    offset: const Offset(0, 1.5),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(width: 4),

            // Larger 'A' button (>= 48dp touch target)
            IconButton(
              icon: const Text(
                'A',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                ),
              ),
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              tooltip: 'Larger Text',
              onPressed: activeIdx < totalSteps - 1 ? () => _step(1) : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// Clean 3-zone tap & optional horizontal-swipe overlay for immersive reading.
/// Uses a translucent [Listener] with microtask-deferred inner-tap checks so
/// `SelectionArea` long-press text selection works cleanly, inner links,
/// footnotes, annotations, and table buttons win first, and prose/margin taps
/// reliably trigger left 25% Prev, center 50% HUD toggle, right 25% Next.
class ReaderTapZoneOverlay extends StatefulWidget {
  final Widget child;
  final VoidCallback onPreviousPage;
  final VoidCallback onNextPage;
  final VoidCallback onToggleHud;
  final bool enableSwipe;
  final bool suppressTap;

  const ReaderTapZoneOverlay({
    super.key,
    required this.child,
    required this.onPreviousPage,
    required this.onNextPage,
    required this.onToggleHud,
    this.enableSwipe = false,
    this.suppressTap = false,
  });

  static void markInnerTapHandled(BuildContext context) {
    context.findAncestorStateOfType<_ReaderTapZoneOverlayState>()?._markInnerTap();
  }

  @override
  State<ReaderTapZoneOverlay> createState() => _ReaderTapZoneOverlayState();
}

class _ReaderTapZoneOverlayState extends State<ReaderTapZoneOverlay> {
  int? _activePointerId;
  Offset? _downPos;
  DateTime? _downTime;
  bool _innerTapHandled = false;
  bool _downStartedWithSuppression = false;

  void _markInnerTap() {
    _innerTapHandled = true;
  }

  void _resetPointer() {
    _activePointerId = null;
    _downPos = null;
    _downTime = null;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : MediaQuery.of(context).size.width;
        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) {
            if (_activePointerId != null) {
              _resetPointer();
              return;
            }
            _activePointerId = event.pointer;
            _downPos = event.localPosition;
            _downTime = DateTime.now();
            _innerTapHandled = false;
            _downStartedWithSuppression = widget.suppressTap;
          },
          onPointerCancel: (event) {
            if (event.pointer == _activePointerId) {
              _resetPointer();
            }
          },
          onPointerUp: (event) {
            if (event.pointer != _activePointerId ||
                _downPos == null ||
                _downTime == null) {
              _resetPointer();
              return;
            }
            final downPos = _downPos!;
            final downTime = _downTime!;
            final startedSuppressed = _downStartedWithSuppression;
            _resetPointer();

            final delta = event.localPosition - downPos;
            final distance = delta.distance;
            final elapsedMs = DateTime.now().difference(downTime).inMilliseconds;

            if (distance < 14.0 && elapsedMs < 350) {
              if (startedSuppressed) return;
              final frac = (event.localPosition.dx / width).clamp(0.0, 1.0);
              Future.microtask(() {
                if (!mounted || _innerTapHandled) return;
                if (frac < 0.25) {
                  widget.onPreviousPage();
                } else if (frac > 0.75) {
                  widget.onNextPage();
                } else {
                  widget.onToggleHud();
                }
              });
            } else if (widget.enableSwipe &&
                !startedSuppressed &&
                elapsedMs < 500 &&
                delta.dx.abs() > 48.0 &&
                delta.dx.abs() > delta.dy.abs() * 1.4) {
              Future.microtask(() {
                if (!mounted || _innerTapHandled) return;
                if (delta.dx < 0) {
                  widget.onNextPage();
                } else {
                  widget.onPreviousPage();
                }
              });
            }
          },
          child: widget.child,
        );
      },
    );
  }
}

/// Unified slim mobile reader top bar with >= 48dp touch targets.
class ReaderTopBar extends StatelessWidget {
  final String title;
  final bool isBookmarked;
  final VoidCallback onBack;
  final VoidCallback onSearch;
  final VoidCallback onToggleBookmark;
  final VoidCallback onOpenToc;
  final VoidCallback onOpenAppearance;
  final Color? accentColor;

  const ReaderTopBar({
    super.key,
    required this.title,
    required this.isBookmarked,
    required this.onBack,
    required this.onSearch,
    required this.onToggleBookmark,
    required this.onOpenToc,
    required this.onOpenAppearance,
    this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<FoliateThemeColors>() ??
        FoliateThemeColors.dark;
    final typo = FoliateTypography.of(context);
    final activeColor = accentColor ?? AdwaitaColors.terracottaDark;

    return Container(
      decoration: BoxDecoration(
        color: colors.headerBar.withValues(alpha: 0.96),
        border: Border(
          bottom: BorderSide(color: colors.border.withValues(alpha: 0.8)),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 56,
          child: Row(
            children: [
              IconButton(
                icon: Icon(
                  Icons.arrow_back_rounded,
                  size: 22,
                  color: colors.textPrimary,
                ),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                tooltip: 'Back to library',
                onPressed: () {
                  HapticFeedback.lightImpact();
                  onBack();
                },
              ),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typo.body.copyWith(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                icon: Icon(
                  Icons.search_rounded,
                  size: 22,
                  color: colors.textPrimary,
                ),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                tooltip: 'Search in book',
                onPressed: () {
                  HapticFeedback.selectionClick();
                  onSearch();
                },
              ),
              IconButton(
                icon: Icon(
                  isBookmarked
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_border_rounded,
                  size: 22,
                  color: isBookmarked ? activeColor : colors.textPrimary,
                ),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                tooltip: isBookmarked ? 'Remove bookmark' : 'Add bookmark',
                onPressed: () {
                  HapticFeedback.mediumImpact();
                  onToggleBookmark();
                },
              ),
              IconButton(
                icon: Icon(
                  Icons.format_list_bulleted_rounded,
                  size: 22,
                  color: colors.textPrimary,
                ),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                tooltip: 'Contents',
                onPressed: () {
                  HapticFeedback.selectionClick();
                  onOpenToc();
                },
              ),
              IconButton(
                icon: Icon(
                  Icons.tune_rounded,
                  size: 22,
                  color: activeColor,
                ),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                tooltip: 'Reader & Appearance Settings',
                onPressed: () {
                  HapticFeedback.selectionClick();
                  onOpenAppearance();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Customizable reading progress indicator supporting 1-tap cycling
class ReaderProgressIndicator extends StatelessWidget {
  final ReadingLocation? location;
  final double percentage;
  final ProgressDisplayType displayType;
  final ProgressDisplayLocation displayLocation;
  final VoidCallback onCycleDisplayType;
  final Color? accentColor;

  const ReaderProgressIndicator({
    super.key,
    required this.location,
    required this.percentage,
    required this.displayType,
    required this.displayLocation,
    required this.onCycleDisplayType,
    this.accentColor,
  });

  /// Shared formatter so paged marginalia and scroll-mode footers display
  /// identical reading progress strings.
  static String formatProgressText({
    required ReadingLocation? location,
    required double percentage,
    required ProgressDisplayType displayType,
  }) {
    final loc = location;
    final pct = percentage.clamp(0.0, 100.0);

    switch (displayType) {
      case ProgressDisplayType.pageNumber:
        if (loc?.currentLocation != null &&
            loc?.totalLocations != null &&
            loc!.totalLocations! > 0) {
          return 'Page ${loc.currentLocation} of ${loc.totalLocations}';
        }
        final estimatedPage = (pct * 2.0).clamp(1.0, 200.0).round();
        return 'Page $estimatedPage of 200';

      case ProgressDisplayType.pagesLeftInChapter:
        if (loc != null && loc.pagesLeftInChapter != null) {
          final left = loc.pagesLeftInChapter!;
          return left == 1
              ? '1 page left in chapter'
              : '$left pages left in chapter';
        }
        if (loc != null &&
            loc.chapterTotalPages != null &&
            loc.chapterCurrentPage != null) {
          final left =
              (loc.chapterTotalPages! - loc.chapterCurrentPage!).clamp(0, 9999);
          return left == 1
              ? '1 page left in chapter'
              : '$left pages left in chapter';
        }
        final leftPct = (100 - pct).clamp(0.0, 100.0).round();
        return '$leftPct% left in chapter';

      case ProgressDisplayType.timeLeftInChapter:
        if (loc != null &&
            loc.timeLeftSectionSeconds != null &&
            loc.timeLeftSectionSeconds! > 0) {
          final mins = (loc.timeLeftSectionSeconds! / 60).round().clamp(1, 9999);
          return mins < 60
              ? '$mins min left in chapter'
              : '${mins ~/ 60}h ${mins % 60}m left in chapter';
        }
        final pagesRemaining = (loc != null && loc.pagesLeftInChapter != null)
            ? loc.pagesLeftInChapter!.clamp(1, 9999)
            : ((loc != null &&
                    loc.chapterTotalPages != null &&
                    loc.chapterCurrentPage != null)
                ? (loc.chapterTotalPages! - loc.chapterCurrentPage!)
                    .clamp(1, 9999)
                : ((100 - pct) / 2).clamp(1.0, 100.0).round());
        final mins = (pagesRemaining * 1.2).round().clamp(1, 9999);
        return mins < 60
            ? '$mins min left in chapter'
            : '${mins ~/ 60}h ${mins % 60}m left in chapter';

      case ProgressDisplayType.timeLeftInBook:
        final totalPages =
            (loc?.totalLocations != null && loc!.totalLocations! > 0)
                ? loc.totalLocations! * 8
                : 240;
        final remainingPages =
            ((100 - pct) / 100 * totalPages).round().clamp(1, 99999);
        final mins = (remainingPages * 1.2).round().clamp(1, 99999);
        return mins < 60 ? '$mins min left' : '${mins ~/ 60}h ${mins % 60}m left';

      case ProgressDisplayType.percentage:
        return '${pct.round()}%';
    }
  }

  @override
  Widget build(BuildContext context) {
    if (displayLocation == ProgressDisplayLocation.hidden) {
      return const SizedBox.shrink();
    }

    final colors = Theme.of(context).extension<FoliateThemeColors>() ??
        FoliateThemeColors.dark;
    final text = formatProgressText(
      location: location,
      percentage: percentage,
      displayType: displayType,
    );
    final topPadding = MediaQuery.of(context).padding.top;
    final bottomPadding = MediaQuery.of(context).padding.bottom;

    final pillWidget = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onCycleDisplayType();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(
          text,
          style: FoliateTypography.of(context).meta.copyWith(
            fontWeight: FontWeight.w500,
            color: colors.textSecondary,
          ),
        ),
      ),
    );

    switch (displayLocation) {
      case ProgressDisplayLocation.bottomCenter:
        return Positioned(
          bottom: 16 + bottomPadding,
          left: 24,
          right: 24,
          child: Center(child: pillWidget),
        );
      case ProgressDisplayLocation.topCenter:
        return Positioned(
          top: 12 + topPadding,
          left: 24,
          right: 24,
          child: Center(child: pillWidget),
        );
      case ProgressDisplayLocation.bottomLeft:
        return Positioned(
          bottom: 16 + bottomPadding,
          left: 20,
          child: pillWidget,
        );
      case ProgressDisplayLocation.bottomRight:
        return Positioned(
          bottom: 16 + bottomPadding,
          right: 20,
          child: pillWidget,
        );
      case ProgressDisplayLocation.topLeft:
        return Positioned(
          top: 12 + topPadding,
          left: 20,
          child: pillWidget,
        );
      case ProgressDisplayLocation.topRight:
        return Positioned(
          top: 12 + topPadding,
          right: 20,
          child: pillWidget,
        );
      case ProgressDisplayLocation.hidden:
        return const SizedBox.shrink();
    }
  }
}

/// Docked non-overlapping bottom footer for continuous vertical scroll mode,
/// displaying the chapter title on the left and progress readout on the right.
class ScrollModeMarginaliaFooter extends StatelessWidget {
  /// Reserved content height above the system bottom safe-area inset.
  static const double barHeight = 40.0;

  final String chapterTitle;
  final ReadingLocation? location;
  final double percentage;
  final ProgressDisplayType displayType;
  final ProgressDisplayLocation displayLocation;
  final Color backgroundColor;
  final Color foregroundColor;
  final VoidCallback onCycleDisplayType;

  const ScrollModeMarginaliaFooter({
    super.key,
    required this.chapterTitle,
    required this.location,
    required this.percentage,
    required this.displayType,
    required this.displayLocation,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.onCycleDisplayType,
  });

  @override
  Widget build(BuildContext context) {
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final metaStyle = FoliateTypography.of(context).meta.copyWith(
          color: foregroundColor.withValues(alpha: 0.68),
        );
    final progressText = displayLocation == ProgressDisplayLocation.hidden
        ? null
        : ReaderProgressIndicator.formatProgressText(
            location: location,
            percentage: percentage,
            displayType: displayType,
          );

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: Container(
        height: barHeight + bottomPadding,
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          bottom: bottomPadding,
        ),
        decoration: BoxDecoration(
          color: backgroundColor,
          border: Border(
            top: BorderSide(
              color: foregroundColor.withValues(alpha: 0.1),
              width: 0.5,
            ),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                chapterTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: metaStyle,
              ),
            ),
            if (progressText != null) ...[
              const SizedBox(width: 16),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  onCycleDisplayType();
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    progressText,
                    maxLines: 1,
                    style: metaStyle.copyWith(fontWeight: FontWeight.w500),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Custom slider track shape that renders vertical chapter tick marks along the line.
/// Matches the Apple Books slider scrub interaction (grows when held, shows chapter tick marks).
class ChapterSliderTrackShape extends RoundedRectSliderTrackShape {
  final List<double> chapterPercentages;
  final bool isDragging;
  final Color activeColor;
  final Color inactiveColor;
  final FoliateThemeColors colors;

  const ChapterSliderTrackShape({
    required this.chapterPercentages,
    required this.isDragging,
    required this.activeColor,
    required this.inactiveColor,
    required this.colors,
  });

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 0,
  }) {
    super.paint(
      context,
      offset,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      enableAnimation: enableAnimation,
      textDirection: textDirection,
      thumbCenter: thumbCenter,
      secondaryOffset: secondaryOffset,
      isDiscrete: isDiscrete,
      isEnabled: isEnabled,
      additionalActiveTrackHeight: additionalActiveTrackHeight,
    );

    if (chapterPercentages.isEmpty) return;

    final trackRect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isDiscrete: isDiscrete,
      isEnabled: isEnabled,
    );

    final trackWidth = trackRect.width;
    final trackLeft = trackRect.left;
    final centerY = trackRect.center.dy;

    // Tick height and width grow when held/dragged, matching reference screenshot
    final tickHalfHeight = isDragging ? 5.5 : 3.5;
    final tickWidth = isDragging ? 1.8 : 1.2;

    final inactiveTickPaint = Paint()
      ..color = colors.textMuted.withValues(alpha: isDragging ? 0.70 : 0.40)
      ..strokeWidth = tickWidth
      ..strokeCap = StrokeCap.round;

    final activeTickPaint = Paint()
      ..color = colors.windowBackground.withValues(alpha: isDragging ? 0.90 : 0.65)
      ..strokeWidth = tickWidth
      ..strokeCap = StrokeCap.round;

    for (final pct in chapterPercentages) {
      if (pct <= 0.0 || pct >= 100.0) continue;
      final x = trackLeft + (pct / 100.0) * trackWidth;

      // Do not draw tick under the thumb
      if ((x - thumbCenter.dx).abs() < (isDragging ? 8.0 : 5.0)) continue;

      final isPast = x < thumbCenter.dx;
      context.canvas.drawLine(
        Offset(x, centerY - tickHalfHeight),
        Offset(x, centerY + tickHalfHeight),
        isPast ? activeTickPaint : inactiveTickPaint,
      );
    }
  }
}

/// Floating bottom page scrubber slider bar that appears when tapping the reader screen.
/// Features tactile sticky magnetic snapping to chapter marks, holding size expansion,
/// and vertical chapter ticks along the track line.
class ReaderPageSliderBar extends StatefulWidget {
  final double progressPercentage;
  final ValueChanged<double> onScrubPercentage;
  final VoidCallback onPrevPage;
  final VoidCallback onNextPage;
  final ValueChanged<bool>? onScrubbingChanged;
  final ReadingLocation? location;
  final String? pageLabel;
  final Color? accentColor;
  final List<TOCItem> toc;

  const ReaderPageSliderBar({
    super.key,
    required this.progressPercentage,
    required this.onScrubPercentage,
    required this.onPrevPage,
    required this.onNextPage,
    this.onScrubbingChanged,
    this.location,
    this.pageLabel,
    this.accentColor,
    this.toc = const [],
  });

  @override
  State<ReaderPageSliderBar> createState() => _ReaderPageSliderBarState();
}

class _ReaderPageSliderBarState extends State<ReaderPageSliderBar> {
  bool _isDragging = false;
  double? _currentScrubPct;
  int? _lastStuckMarkerIndex;
  Timer? _throttleTimer;
  double? _pendingScrubValue;

  @override
  void dispose() {
    _throttleTimer?.cancel();
    super.dispose();
  }

  List<({double percentage, String title, int? pageNumber})> _getChapterMarkers() {
    final totalLocations = widget.location?.totalLocations ?? 0;
    final markers = <({double percentage, String title, int? pageNumber})>[];

    void recurse(List<TOCItem> list) {
      for (final item in list) {
        final page = item.digitalPageNumber ?? item.pageNumber;
        if (page != null && totalLocations > 0) {
          final pct = ((page - 1) / (totalLocations > 1 ? totalLocations - 1 : 1) * 100.0)
              .clamp(0.0, 100.0);
          markers.add((percentage: pct, title: item.label, pageNumber: page));
        }
        if (item.subitems.isNotEmpty) {
          recurse(item.subitems);
        }
      }
    }

    recurse(widget.toc);
    markers.sort((a, b) => a.percentage.compareTo(b.percentage));

    final unique = <({double percentage, String title, int? pageNumber})>[];
    for (final m in markers) {
      if (unique.isEmpty || (m.percentage - unique.last.percentage).abs() > 0.4) {
        unique.add(m);
      }
    }
    return unique;
  }

  double _applyStickySnap(double rawVal, List<({double percentage, String title, int? pageNumber})> markers) {
    if (markers.isEmpty) {
      _lastStuckMarkerIndex = null;
      return rawVal;
    }

    // Gentle magnetic snapping zone of ~1.2%
    const double snapWindow = 1.2;
    const double deadZone = 0.5;

    for (int i = 0; i < markers.length; i++) {
      final m = markers[i];
      final dist = (rawVal - m.percentage).abs();
      if (dist <= snapWindow) {
        if (dist <= deadZone) {
          if (_lastStuckMarkerIndex != i) {
            _lastStuckMarkerIndex = i;
            HapticFeedback.selectionClick();
          }
          return m.percentage;
        } else {
          final factor = (dist - deadZone) / (snapWindow - deadZone);
          final pulled = m.percentage +
              (rawVal - m.percentage).sign *
                  (deadZone + (snapWindow - deadZone) * (factor * factor));
          return pulled.clamp(0.0, 100.0);
        }
      }
    }
    _lastStuckMarkerIndex = null;
    return rawVal;
  }

  void _handleThrottledScrub(double val) {
    _pendingScrubValue = val;
    if (_throttleTimer?.isActive ?? false) return;
    _throttleTimer = Timer(const Duration(milliseconds: 60), () {
      if (_pendingScrubValue != null && mounted) {
        widget.onScrubPercentage(_pendingScrubValue!);
      }
    });
  }

  String _formatPageLabel(List<({double percentage, String title, int? pageNumber})> markers) {
    if (_isDragging && _lastStuckMarkerIndex != null && _lastStuckMarkerIndex! < markers.length) {
      final m = markers[_lastStuckMarkerIndex!];
      if (m.pageNumber != null) {
        return '${m.title}  •  Page ${m.pageNumber}';
      }
      return '${m.title}  •  ${m.percentage.round()}%';
    }

    if (_isDragging && _currentScrubPct != null) {
      final totalLocations = widget.location?.totalLocations ?? 0;
      if (totalLocations > 0) {
        final scrubPage = ((_currentScrubPct! / 100.0) * (totalLocations - 1) + 1).round().clamp(1, totalLocations);
        return 'Page $scrubPage of $totalLocations  •  ${_currentScrubPct!.round()}%';
      }
      return '${_currentScrubPct!.round()}%';
    }

    if (widget.pageLabel != null && widget.pageLabel!.isNotEmpty) return widget.pageLabel!;
    if (widget.location?.currentLocation != null &&
        widget.location!.totalLocations != null &&
        widget.location!.totalLocations! > 0) {
      return 'Page ${widget.location!.currentLocation} of ${widget.location!.totalLocations}  •  ${widget.progressPercentage.round()}%';
    }
    return '${widget.progressPercentage.round()}%';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<FoliateThemeColors>() ??
        FoliateThemeColors.dark;
    final typo = FoliateTypography.of(context);
    final activeColor = widget.accentColor ?? AdwaitaColors.terracottaDark;
    final chapterMarkers = _getChapterMarkers();
    final pageText = _formatPageLabel(chapterMarkers);
    final rawVal = _currentScrubPct ?? widget.progressPercentage;
    final displayValue =
        (rawVal.isNaN || rawVal.isInfinite) ? 0.0 : rawVal.clamp(0.0, 100.0);

    return Positioned(
      bottom: 16 + MediaQuery.of(context).padding.bottom,
      left: 16,
      right: 16,
      child: RepaintBoundary(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Single concise Page X of Y • Z% badge centered above slider bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(
                color: colors.headerBar.withValues(alpha: 0.94),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _isDragging
                      ? activeColor.withValues(alpha: 0.6)
                      : colors.border,
                ),
              ),
              child: Text(
                pageText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: typo.meta.copyWith(
                  fontWeight: FontWeight.w600,
                  color: _isDragging ? colors.textPrimary : colors.textSecondary,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Container(
              height: _isDragging ? 52 : 48,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                color: colors.headerBar.withValues(alpha: 0.96),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: _isDragging
                      ? activeColor.withValues(alpha: 0.65)
                      : colors.border,
                ),
              ),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left_rounded, size: 24),
                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                    tooltip: 'Previous page',
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      widget.onPrevPage();
                    },
                  ),
                  Expanded(
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: _isDragging ? 6.0 : 3.5,
                        trackShape: ChapterSliderTrackShape(
                          chapterPercentages: chapterMarkers.map((m) => m.percentage).toList(),
                          isDragging: _isDragging,
                          activeColor: activeColor,
                          inactiveColor: colors.border,
                          colors: colors,
                        ),
                        thumbShape: RoundSliderThumbShape(
                          enabledThumbRadius: _isDragging ? 9.0 : 6.0,
                          elevation: 0,
                        ),
                        overlayShape: RoundSliderOverlayShape(
                          overlayRadius: _isDragging ? 18.0 : 14.0,
                        ),
                        activeTrackColor: activeColor,
                        inactiveTrackColor: colors.border,
                        thumbColor: activeColor,
                      ),
                      child: Slider(
                        value: displayValue,
                        min: 0.0,
                        max: 100.0,
                        onChangeStart: (val) {
                          setState(() {
                            _isDragging = true;
                            _currentScrubPct = val;
                          });
                          widget.onScrubbingChanged?.call(true);
                          HapticFeedback.selectionClick();
                        },
                        onChanged: (rawVal) {
                          final snapped = _applyStickySnap(rawVal, chapterMarkers);
                          setState(() => _currentScrubPct = snapped);
                          _handleThrottledScrub(snapped);
                        },
                        onChangeEnd: (finalVal) {
                          final snapped = _applyStickySnap(finalVal, chapterMarkers);
                          _throttleTimer?.cancel();
                          setState(() {
                            _isDragging = false;
                            _currentScrubPct = null;
                            _lastStuckMarkerIndex = null;
                          });
                          widget.onScrubPercentage(snapped);
                          widget.onScrubbingChanged?.call(false);
                        },
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right_rounded, size: 24),
                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                    tooltip: 'Next page',
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      widget.onNextPage();
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ReaderThemeOption {
  final String label;
  final ReaderThemeMode mode;
  final bool isDark;
  final Color bg;
  final Color text;

  const ReaderThemeOption({
    required this.label,
    required this.mode,
    required this.isDark,
    required this.bg,
    required this.text,
  });
}

const List<ReaderThemeOption> kReaderThemeOptions = [
  ReaderThemeOption(
    label: 'Paper Light',
    mode: ReaderThemeMode.day,
    isDark: false,
    bg: Color(0xFFFFFFFF),
    text: Color(0xFF1A1A1A),
  ),
  ReaderThemeOption(
    label: 'Warm Sepia',
    mode: ReaderThemeMode.sepia,
    isDark: false,
    bg: Color(0xFFF8F1E5),
    text: Color(0xFF4D3826),
  ),
  ReaderThemeOption(
    label: 'Slate Dark',
    mode: ReaderThemeMode.night,
    isDark: true,
    bg: Color(0xFF1E1D1B),
    text: Color(0xFFEDEDED),
  ),
  ReaderThemeOption(
    label: 'True AMOLED',
    mode: ReaderThemeMode.black,
    isDark: true,
    bg: Color(0xFF000000),
    text: Color(0xFFD1D1D6),
  ),
];
