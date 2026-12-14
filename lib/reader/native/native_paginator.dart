import 'dart:collection';
import 'package:flutter/material.dart';
import '../../models/reader_settings.dart';
import 'epub_block_parser.dart';
import 'epub_cfi_codec.dart';
import 'epub_css_parser.dart';

/// A renderable slice of an [EpubBlock] placed on a single [NativePage].
sealed class NativePageSlice {
  final EpubBlock block;
  final double estimatedHeight;

  const NativePageSlice({
    required this.block,
    required this.estimatedHeight,
  });
}

class NativeTextSlice extends NativePageSlice {
  EpubTextBlock get textBlock => block as EpubTextBlock;
  final int localStartChar;
  final int localEndChar;
  final bool isFirstFragment;
  final bool isLastFragment;

  const NativeTextSlice({
    required EpubTextBlock block,
    required this.localStartChar,
    required this.localEndChar,
    required this.isFirstFragment,
    required this.isLastFragment,
    required super.estimatedHeight,
  }) : super(block: block);

  String get visibleText {
    final full = textBlock.plainText;
    final s = localStartChar.clamp(0, full.length);
    final e = localEndChar.clamp(s, full.length);
    return full.substring(s, e);
  }
}

class NativeImageSlice extends NativePageSlice {
  EpubImageBlock get imageBlock => block as EpubImageBlock;
  final double displayWidth;
  final double displayHeight;

  const NativeImageSlice({
    required EpubImageBlock block,
    required this.displayWidth,
    required this.displayHeight,
  }) : super(block: block, estimatedHeight: displayHeight);
}

class NativeTableSlice extends NativePageSlice {
  EpubTableBlock get tableBlock => block as EpubTableBlock;
  final int startRow;
  final int endRow;
  final bool repeatHeader;

  const NativeTableSlice({
    required EpubTableBlock block,
    required this.startRow,
    required this.endRow,
    required this.repeatHeader,
    required super.estimatedHeight,
  }) : super(block: block);
}

class NativeListSlice extends NativePageSlice {
  EpubListBlock get listBlock => block as EpubListBlock;
  final int startItem;
  final int endItem;

  const NativeListSlice({
    required EpubListBlock block,
    required this.startItem,
    required this.endItem,
    required super.estimatedHeight,
  }) : super(block: block);
}

class NativeHrSlice extends NativePageSlice {
  const NativeHrSlice({
    required EpubHrBlock block,
    super.estimatedHeight = 20.0,
  }) : super(block: block);
}

/// A single laid-out page inside a chapter.
class NativePage {
  final int spineIndex;
  final int pageIndexInChapter;
  final String chapterTitle;
  final List<NativePageSlice> slices;
  final String cfi;
  final int startCharOffset;
  final int endCharOffset;
  final String excerpt;

  const NativePage({
    required this.spineIndex,
    required this.pageIndexInChapter,
    required this.chapterTitle,
    required this.slices,
    required this.cfi,
    required this.startCharOffset,
    required this.endCharOffset,
    required this.excerpt,
  });
}

/// Complete page layout for one spine chapter.
class ChapterPageLayout {
  final int spineIndex;
  final String chapterTitle;
  final List<NativePage> pages;

  const ChapterPageLayout({
    required this.spineIndex,
    required this.chapterTitle,
    required this.pages,
  });
}

/// Cache key combining book identity, typography settings, and viewport geometry.
@immutable
class PageLayoutKey {
  final String bookHash;
  final int spineIndex;
  final int typographyHash;
  final int widthPx;
  final int heightPx;

  const PageLayoutKey({
    required this.bookHash,
    required this.spineIndex,
    required this.typographyHash,
    required this.widthPx,
    required this.heightPx,
  });

  factory PageLayoutKey.from({
    required String bookHash,
    required int spineIndex,
    required ReaderSettings settings,
    required Size contentSize,
  }) {
    final typoHash = Object.hash(
      settings.fontSize,
      settings.fontFamily,
      settings.overridePublisherFont,
      settings.lineHeight,
      settings.fontWeight,
      settings.fullJustification,
      settings.textAlign,
      settings.margin,
    );
    return PageLayoutKey(
      bookHash: bookHash,
      spineIndex: spineIndex,
      typographyHash: typoHash,
      widthPx: contentSize.width.round(),
      heightPx: contentSize.height.round(),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PageLayoutKey &&
          bookHash == other.bookHash &&
          spineIndex == other.spineIndex &&
          typographyHash == other.typographyHash &&
          widthPx == other.widthPx &&
          heightPx == other.heightPx;

  @override
  int get hashCode =>
      Object.hash(bookHash, spineIndex, typographyHash, widthPx, heightPx);
}

/// Bounded LRU cache of paginated [ChapterPageLayout]s.
class NativePageMapCache {
  final int maxEntries;
  final LinkedHashMap<PageLayoutKey, ChapterPageLayout> _entries =
      LinkedHashMap();

  NativePageMapCache({this.maxEntries = 48});

  ChapterPageLayout? get(PageLayoutKey key) {
    final val = _entries.remove(key);
    if (val != null) {
      _entries[key] = val;
    }
    return val;
  }

  void put(PageLayoutKey key, ChapterPageLayout layout) {
    _entries.remove(key);
    _entries[key] = layout;
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  void clear() => _entries.clear();
}

/// Resolves Flutter [TextStyle]s consistently for both `TextPainter` measurement
/// and on-screen `Text.rich` rendering.
class NativeTypography {
  static String resolveFontFamily(String settingFamily) {
    switch (settingFamily.toLowerCase()) {
      case 'literata':
        return 'Literata';
      case 'ebgaramond':
        return 'EB Garamond';
      case 'newsreader':
        return 'Newsreader';
      case 'lora':
        return 'Lora';
      case 'sourceserif4':
        return 'Source Serif 4';
      case 'bitter':
        return 'Bitter';
      case 'inter':
      case 'sans':
        return 'Inter';
      case 'monospace':
        return 'monospace';
      case 'serif':
      case 'publisher':
      default:
        return 'Noto Serif';
    }
  }

  static FontWeight resolveBaseFontWeight(int weightValue) {
    if (weightValue >= 700) return FontWeight.w700;
    if (weightValue >= 600) return FontWeight.w600;
    if (weightValue >= 500) return FontWeight.w500;
    if (weightValue <= 300) return FontWeight.w300;
    return FontWeight.w400;
  }

  static TextStyle buildBaseTextStyle(
    ReaderSettings settings,
    Color foreground,
  ) {
    final isDarkSurface = foreground.computeLuminance() > 0.45;
    final adjustedHeight = isDarkSurface
        ? (settings.lineHeight + 0.04).clamp(1.15, 2.4)
        : settings.lineHeight;
    return TextStyle(
      fontFamily: resolveFontFamily(settings.fontFamily),
      fontFamilyFallback: const ['Noto Serif', 'Georgia', 'serif'],
      fontSize: settings.fontSize,
      height: adjustedHeight,
      letterSpacing: isDarkSurface ? 0.15 : null,
      fontWeight: resolveBaseFontWeight(settings.fontWeight),
      color: foreground,
    );
  }

  static TextStyle applyRunStyle({
    required TextStyle base,
    required CssStyleRule css,
    required ReaderSettings settings,
    required Color accentColor,
    String? linkHref,
  }) {
    final scale = css.fontSizeScale ?? 1.0;
    final family = (css.isMonospace == true)
        ? 'monospace'
        : (!settings.overridePublisherFont && css.fontFamily != null
            ? css.fontFamily
            : base.fontFamily);
    final baseHeight = base.height ?? settings.lineHeight;
    final scaledHeight = css.lineHeightScale != null
        ? (baseHeight * css.lineHeightScale!).clamp(1.12, 2.4)
        : baseHeight;

    return base.copyWith(
      fontFamily: family,
      fontSize: (base.fontSize ?? 16.0) * scale,
      height: scaledHeight,
      letterSpacing: css.letterSpacing ?? base.letterSpacing,
      fontWeight: css.fontWeight ?? base.fontWeight,
      fontStyle: css.fontStyle ?? base.fontStyle,
      color: linkHref != null ? accentColor : base.color,
      decoration: linkHref != null
          ? TextDecoration.underline
          : (css.textDecoration ?? base.decoration),
      fontFeatures: css.isSmallCaps == true
          ? const [FontFeature.enable('smcp')]
          : base.fontFeatures,
    );
  }

  static TextAlign resolveBlockTextAlign(
    CssStyleRule css,
    ReaderSettings settings,
  ) {
    if (css.textAlign != null) return css.textAlign!;
    if (!settings.fullJustification) return TextAlign.left;
    switch (settings.textAlign.toLowerCase()) {
      case 'left':
        return TextAlign.left;
      case 'center':
        return TextAlign.center;
      case 'right':
        return TextAlign.right;
      case 'justify':
      default:
        return TextAlign.justify;
    }
  }

  /// Shared spacing calculation used by both [NativePaginator] and
  /// [NativePageContentView] so measured height matches rendered widgets 1:1.
  static ({double left, double right, double top, double bottom, double indent})
      resolveBlockInsets({
    required EpubTextBlock block,
    required bool isFirstOnPage,
    required bool isFirstFragment,
    required bool isLastFragment,
  }) {
    final left = (block.css.marginLeft ?? 0.0) + (block.isBlockquote ? 14.0 : 0.0);
    final right = block.css.marginRight ?? 0.0;
    final topGap = block.css.marginTop ?? (block.isHeading ? 12.0 : 0.0);
    final top = (!isFirstOnPage && isFirstFragment) ? topGap : 0.0;
    final bottom = isLastFragment
        ? (block.css.marginBottom ?? (block.isHeading ? 10.0 : 12.0))
        : 4.0;
    final indent = isFirstFragment
        ? (block.css.textIndent ?? 0.0).clamp(0.0, 48.0)
        : 0.0;
    return (
      left: left,
      right: right,
      top: top,
      bottom: bottom,
      indent: indent,
    );
  }
}

/// Block-level `TextPainter` paginator splitting mixed text, image, list,
/// and table blocks accurately across fixed-height viewport pages.
class NativePaginator {
  static ChapterPageLayout paginateChapter({
    required EpubParsedChapter chapter,
    required ReaderSettings settings,
    required Size contentSize,
    Color textColor = const Color(0xFF1A1A1A),
    Color accentColor = const Color(0xFF3DB88F),
  }) {
    final maxWidth = contentSize.width.clamp(120.0, 2000.0);
    final maxHeight = (contentSize.height - 12.0).clamp(140.0, 3000.0);
    final baseStyle = NativeTypography.buildBaseTextStyle(settings, textColor);

    final pages = <NativePage>[];
    var currentSlices = <NativePageSlice>[];
    var usedHeight = 0.0;

    void flushPage() {
      if (currentSlices.isEmpty) return;
      final firstBlock = currentSlices.first.block;
      final lastBlock = currentSlices.last.block;
      var startChar = firstBlock.startCharOffset;
      final firstSlice = currentSlices.first;
      if (firstSlice is NativeTextSlice) {
        startChar = firstBlock.startCharOffset + firstSlice.localStartChar;
      }
      var endChar = lastBlock.endCharOffset;
      final lastSlice = currentSlices.last;
      if (lastSlice is NativeTextSlice) {
        endChar = lastBlock.startCharOffset + lastSlice.localEndChar;
      }

      final excerptBuf = StringBuffer();
      for (final s in currentSlices) {
        if (s is NativeTextSlice) {
          if (excerptBuf.isNotEmpty) excerptBuf.write(' ');
          excerptBuf.write(s.visibleText);
          if (excerptBuf.length >= 220) break;
        }
      }
      final rawExcerpt = excerptBuf.toString().trim();
      final excerpt = rawExcerpt.length > 240
          ? '${rawExcerpt.substring(0, 240)}...'
          : rawExcerpt;

      final cfi = EpubCfiCodec.encode(
        spineIndex: chapter.spineIndex,
        domPath: firstBlock.domPath,
        charOffset: startChar,
      );

      pages.add(
        NativePage(
          spineIndex: chapter.spineIndex,
          pageIndexInChapter: pages.length,
          chapterTitle: chapter.title,
          slices: List.unmodifiable(currentSlices),
          cfi: cfi,
          startCharOffset: startChar,
          endCharOffset: endChar,
          excerpt: excerpt,
        ),
      );
      currentSlices = <NativePageSlice>[];
      usedHeight = 0.0;
    }

    for (final block in chapter.blocks) {
      if (block is EpubHrBlock) {
        const hrHeight = 20.0;
        if (usedHeight + hrHeight > maxHeight && currentSlices.isNotEmpty) {
          flushPage();
        }
        currentSlices.add(NativeHrSlice(block: block, estimatedHeight: hrHeight));
        usedHeight += hrHeight;
        continue;
      }

      if (block is EpubImageBlock) {
        final dims = _measureImageBlock(block, maxWidth, maxHeight);
        if (usedHeight + dims.totalHeight > maxHeight &&
            currentSlices.isNotEmpty) {
          flushPage();
        }
        currentSlices.add(
          NativeImageSlice(
            block: block,
            displayWidth: dims.width,
            displayHeight: dims.height,
          ),
        );
        usedHeight += dims.totalHeight;
        continue;
      }

      if (block is EpubTableBlock) {
        var rowStart = 0;
        while (rowStart < block.rows.length) {
          final remaining = maxHeight - usedHeight;
          final rowsThatFit = _countRowsFitting(
            block,
            startRow: rowStart,
            maxWidth: maxWidth,
            availableHeight: remaining,
            baseStyle: baseStyle,
          );
          if (rowsThatFit == 0) {
            if (currentSlices.isNotEmpty) {
              flushPage();
              continue;
            }
          }
          final takeCount = rowsThatFit > 0 ? rowsThatFit : 1;
          final endRow = (rowStart + takeCount).clamp(0, block.rows.length);
          final sliceHeight = _measureTableSliceHeight(
            block,
            startRow: rowStart,
            endRow: endRow,
            maxWidth: maxWidth,
            baseStyle: baseStyle,
          );
          currentSlices.add(
            NativeTableSlice(
              block: block,
              startRow: rowStart,
              endRow: endRow,
              repeatHeader: rowStart > 0 && block.rows.first.isHeaderRow,
              estimatedHeight: sliceHeight,
            ),
          );
          usedHeight += sliceHeight;
          rowStart = endRow;
          if (rowStart < block.rows.length) {
            flushPage();
          }
        }
        continue;
      }

      if (block is EpubListBlock) {
        var itemStart = 0;
        while (itemStart < block.items.length) {
          final remaining = maxHeight - usedHeight;
          final itemsThatFit = _countListItemsFitting(
            block,
            startItem: itemStart,
            maxWidth: maxWidth,
            availableHeight: remaining,
            baseStyle: baseStyle,
          );
          if (itemsThatFit == 0 && currentSlices.isNotEmpty) {
            flushPage();
            continue;
          }
          final takeCount = itemsThatFit > 0 ? itemsThatFit : 1;
          final endItem = (itemStart + takeCount).clamp(0, block.items.length);
          final sliceHeight = _measureListSliceHeight(
            block,
            startItem: itemStart,
            endItem: endItem,
            maxWidth: maxWidth,
            baseStyle: baseStyle,
          );
          currentSlices.add(
            NativeListSlice(
              block: block,
              startItem: itemStart,
              endItem: endItem,
              estimatedHeight: sliceHeight,
            ),
          );
          usedHeight += sliceHeight;
          itemStart = endItem;
          if (itemStart < block.items.length) {
            flushPage();
          }
        }
        continue;
      }

      if (block is EpubTextBlock) {
        final baseInsets = NativeTypography.resolveBlockInsets(
          block: block,
          isFirstOnPage: currentSlices.isEmpty,
          isFirstFragment: true,
          isLastFragment: true,
        );
        final extraChromeW = block.isBlockquote
            ? 12.0
            : (block.isCodeBlock ? 20.0 : 0.0);
        final blockWidth =
            (maxWidth - baseInsets.left - baseInsets.right - extraChromeW)
                .clamp(80.0, maxWidth);
        final align = NativeTypography.resolveBlockTextAlign(block.css, settings);

        // Keep headings attached to at least two lines of following body text
        if (block.isHeading &&
            maxHeight - usedHeight < (settings.fontSize * settings.lineHeight * 3.2) &&
            currentSlices.isNotEmpty) {
          flushPage();
        }

        final text = block.plainText;
        if (text.isEmpty) continue;

        var cursor = 0;
        var isFirstFrag = true;
        while (cursor < text.length) {
          final isFirstOnPage = currentSlices.isEmpty;
          final fragInsets = NativeTypography.resolveBlockInsets(
            block: block,
            isFirstOnPage: isFirstOnPage,
            isFirstFragment: isFirstFrag,
            isLastFragment: true,
          );
          final topSpacing = fragInsets.top;
          final bottomGap = fragInsets.bottom;
          final codePadV = block.isCodeBlock ? 20.0 : 0.0;
          final available = maxHeight - usedHeight - topSpacing - codePadV;

          final fragmentText = text.substring(cursor);
          final span = _buildMeasurementSpan(
            block: block,
            localStart: cursor,
            localEnd: text.length,
            baseStyle: baseStyle,
            settings: settings,
            accentColor: accentColor,
            textIndent: fragInsets.indent,
          );

          final painter = TextPainter(
            text: span,
            textAlign: align,
            textDirection: TextDirection.ltr,
          )..layout(maxWidth: blockWidth);

          final lines = painter.computeLineMetrics();
          if (lines.isEmpty) break;

          if (painter.height + bottomGap + codePadV <= available) {
            currentSlices.add(
              NativeTextSlice(
                block: block,
                localStartChar: cursor,
                localEndChar: text.length,
                isFirstFragment: isFirstFrag,
                isLastFragment: true,
                estimatedHeight: topSpacing + painter.height + bottomGap + codePadV,
              ),
            );
            usedHeight += topSpacing + painter.height + bottomGap + codePadV;
            cursor = text.length;
            break;
          }

          // Determine how many complete lines fit in `available`
          var accLineHeight = 0.0;
          var fittingLines = 0;
          for (final line in lines) {
            if (accLineHeight + line.height <= available) {
              accLineHeight += line.height;
              fittingLines++;
            } else {
              break;
            }
          }

          if (fittingLines == 0) {
            if (currentSlices.isNotEmpty) {
              flushPage();
              continue;
            }
            // Page is too short even for 1 line: force at least 1 line so we always make progress
            fittingLines = 1;
            accLineHeight = lines.first.height;
          }

          final rawSplitOffset = painter.getPositionForOffset(
            Offset(blockWidth, (accLineHeight - 1.0).clamp(0.0, painter.height)),
          ).offset;
          final indentShift = fragInsets.indent > 0.0 ? 1 : 0;
          final splitOffset = (rawSplitOffset - indentShift).clamp(0, fragmentText.length);

          var splitChar = cursor + splitOffset;
          if (splitChar <= cursor) {
            splitChar = (cursor + fragmentText.length).clamp(cursor + 1, text.length);
          } else if (splitChar < text.length) {
            // Avoid splitting mid-word when a space is close by on the split boundary
            while (splitChar > cursor &&
                text[splitChar - 1] != ' ' &&
                text[splitChar] != ' ' &&
                splitChar - cursor > 1) {
              splitChar--;
              if (splitChar == cursor) {
                splitChar = cursor + splitOffset;
                break;
              }
            }
          }

          final isLastFrag = splitChar >= text.length;
          currentSlices.add(
            NativeTextSlice(
              block: block,
              localStartChar: cursor,
              localEndChar: splitChar,
              isFirstFragment: isFirstFrag,
              isLastFragment: isLastFrag,
              estimatedHeight: topSpacing + accLineHeight + (isLastFrag ? bottomGap : 4.0),
            ),
          );
          usedHeight += topSpacing + accLineHeight;
          cursor = splitChar;
          while (cursor < text.length && text[cursor] == ' ') {
            cursor++;
          }
          isFirstFrag = false;

          if (cursor < text.length) {
            flushPage();
          }
        }
      }
    }

    flushPage();

    if (pages.isEmpty) {
      pages.add(
        NativePage(
          spineIndex: chapter.spineIndex,
          pageIndexInChapter: 0,
          chapterTitle: chapter.title,
          slices: const [],
          cfi: EpubCfiCodec.encode(spineIndex: chapter.spineIndex),
          startCharOffset: 0,
          endCharOffset: 0,
          excerpt: '',
        ),
      );
    }

    return ChapterPageLayout(
      spineIndex: chapter.spineIndex,
      chapterTitle: chapter.title,
      pages: List.unmodifiable(pages),
    );
  }

  static TextSpan _buildMeasurementSpan({
    required EpubTextBlock block,
    required int localStart,
    required int localEnd,
    required TextStyle baseStyle,
    required ReaderSettings settings,
    required Color accentColor,
    double textIndent = 0.0,
  }) {
    final children = <InlineSpan>[];
    if (textIndent > 0.0) {
      // Zero-width space with letterSpacing measures exact horizontal indent
      // without WidgetSpan, avoiding null PlaceholderDimensions in TextPainter.
      children.add(
        TextSpan(
          text: '\u200B',
          style: baseStyle.copyWith(letterSpacing: textIndent),
        ),
      );
    }
    final blockStart = block.startCharOffset;
    final globalStart = blockStart + localStart;
    final globalEnd = blockStart + localEnd;

    for (final run in block.runs) {
      if (run.endCharOffset <= globalStart || run.startCharOffset >= globalEnd) {
        continue;
      }
      final s = (globalStart - run.startCharOffset).clamp(0, run.text.length);
      final e = (globalEnd - run.startCharOffset).clamp(s, run.text.length);
      if (e <= s) continue;
      final subText = run.text.substring(s, e);
      children.add(
        TextSpan(
          text: subText,
          style: NativeTypography.applyRunStyle(
            base: baseStyle,
            css: run.css,
            settings: settings,
            accentColor: accentColor,
            linkHref: run.linkHref,
          ),
        ),
      );
    }

    if (children.isEmpty) {
      final text = block.plainText.substring(
        localStart.clamp(0, block.plainText.length),
        localEnd.clamp(localStart, block.plainText.length),
      );
      return TextSpan(text: text, style: baseStyle);
    }

    return TextSpan(children: children, style: baseStyle);
  }

  static ({double width, double height, double totalHeight}) _measureImageBlock(
    EpubImageBlock block,
    double maxWidth,
    double maxHeight,
  ) {
    final captionExtra = block.caption != null ? 28.0 : 0.0;
    final availH = (maxHeight - captionExtra - 16.0).clamp(80.0, maxHeight);
    final iw = block.intrinsicWidth;
    final ih = block.intrinsicHeight;
    if (iw != null && ih != null && iw > 0 && ih > 0) {
      final scaleW = maxWidth / iw;
      final scaleH = availH / ih;
      final scale = (scaleW < scaleH ? scaleW : scaleH).clamp(0.1, 4.0);
      final w = (iw * scale).clamp(40.0, maxWidth);
      final h = (ih * scale).clamp(40.0, availH);
      return (width: w, height: h, totalHeight: h + captionExtra + 16.0);
    }
    final defaultH = (availH * 0.72).clamp(160.0, availH);
    return (
      width: maxWidth,
      height: defaultH,
      totalHeight: defaultH + captionExtra + 16.0,
    );
  }

  static int _countRowsFitting(
    EpubTableBlock table, {
    required int startRow,
    required double maxWidth,
    required double availableHeight,
    required TextStyle baseStyle,
  }) {
    var used = 16.0;
    var count = 0;
    for (var i = startRow; i < table.rows.length; i++) {
      final rowH = _measureTableRowHeight(table.rows[i], maxWidth, baseStyle);
      if (used + rowH <= availableHeight) {
        used += rowH;
        count++;
      } else {
        break;
      }
    }
    return count;
  }

  static double _measureTableSliceHeight(
    EpubTableBlock table, {
    required int startRow,
    required int endRow,
    required double maxWidth,
    required TextStyle baseStyle,
  }) {
    var total = 16.0;
    for (var i = startRow; i < endRow; i++) {
      total += _measureTableRowHeight(table.rows[i], maxWidth, baseStyle);
    }
    return total;
  }

  static double _measureTableRowHeight(
    EpubTableRow row,
    double maxWidth,
    TextStyle baseStyle,
  ) {
    final cellWidth = (maxWidth / row.cells.length.clamp(1, 6)) - 12.0;
    var maxCellH = 28.0;
    for (final cell in row.cells) {
      final painter = TextPainter(
        text: TextSpan(
          text: cell.plainText,
          style: baseStyle.copyWith(
            fontSize: (baseStyle.fontSize ?? 16.0) * 0.88,
            fontWeight: cell.isHeader ? FontWeight.bold : baseStyle.fontWeight,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: cellWidth.clamp(40.0, maxWidth));
      if (painter.height + 12.0 > maxCellH) {
        maxCellH = painter.height + 12.0;
      }
    }
    return maxCellH;
  }

  static int _countListItemsFitting(
    EpubListBlock list, {
    required int startItem,
    required double maxWidth,
    required double availableHeight,
    required TextStyle baseStyle,
  }) {
    var used = 8.0;
    var count = 0;
    for (var i = startItem; i < list.items.length; i++) {
      final h = _measureListItemHeight(list.items[i], maxWidth, baseStyle);
      if (used + h <= availableHeight) {
        used += h;
        count++;
      } else {
        break;
      }
    }
    return count;
  }

  static double _measureListSliceHeight(
    EpubListBlock list, {
    required int startItem,
    required int endItem,
    required double maxWidth,
    required TextStyle baseStyle,
  }) {
    var total = 12.0;
    for (var i = startItem; i < endItem; i++) {
      total += _measureListItemHeight(list.items[i], maxWidth, baseStyle);
    }
    return total;
  }

  static double _measureListItemHeight(
    EpubListItem item,
    double maxWidth,
    TextStyle baseStyle,
  ) {
    final indent = 24.0 + (item.depth * 18.0);
    final painter = TextPainter(
      text: TextSpan(text: item.plainText, style: baseStyle),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: (maxWidth - indent).clamp(80.0, maxWidth));
    return painter.height + 8.0;
  }
}
