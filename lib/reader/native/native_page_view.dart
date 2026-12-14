import 'dart:typed_data';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:xml/xml.dart';
import '../../components/reader_hud_controls.dart';
import '../../models/annotation.dart';
import '../../models/reader_settings.dart';
import '../reader_engine.dart';
import 'epub_block_parser.dart';
import 'epub_cfi_codec.dart';
import 'native_paginator.dart';

/// Callback for tapping a hyperlink inside a native EPUB page.
typedef NativeLinkTapCallback = void Function(
  String href,
  EpubLinkKind kind,
  int sourceSpineIndex,
);

/// Renders a single laid-out [NativePage] with selection-to-CFI mapping,
/// annotation tap handling, search/TTS highlights, inline/block images,
/// pure-Dart SVG graphics, and row-split tables.
class NativePageContentView extends StatefulWidget {
  final NativePage page;
  final ReaderSettings settings;
  final Color backgroundColor;
  final Color foregroundColor;
  final Color accentColor;
  final Map<String, Annotation> annotationsByCfi;
  final String? activeSearchQuery;
  final bool searchMatchCase;
  final String? highlightedTtsBlockId;
  final Future<Uint8List?> Function(String archivePath) loadAssetBytes;
  final ValueChanged<ReaderTextSelection?> onSelectionChanged;
  final ValueChanged<String> onAnnotationTap;
  final NativeLinkTapCallback onLinkTap;
  final bool wrapInSelectionArea;

  const NativePageContentView({
    super.key,
    required this.page,
    required this.settings,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.accentColor,
    required this.annotationsByCfi,
    this.activeSearchQuery,
    this.searchMatchCase = false,
    this.highlightedTtsBlockId,
    required this.loadAssetBytes,
    required this.onSelectionChanged,
    required this.onAnnotationTap,
    required this.onLinkTap,
    this.wrapInSelectionArea = true,
  });

  @override
  State<NativePageContentView> createState() => _NativePageContentViewState();
}

class _NativePageContentViewState extends State<NativePageContentView> {
  final List<TapGestureRecognizer> _recognizers = [];
  double? _lastPointerYFraction;

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant NativePageContentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.page != widget.page ||
        oldWidget.annotationsByCfi != widget.annotationsByCfi ||
        oldWidget.activeSearchQuery != widget.activeSearchQuery ||
        oldWidget.settings != widget.settings) {
      _disposeRecognizers();
    }
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  TapGestureRecognizer _registerTap(VoidCallback onTap) {
    final rec = TapGestureRecognizer()
      ..onTap = () {
        ReaderTapZoneOverlay.markInnerTapHandled(context);
        onTap();
      };
    _recognizers.add(rec);
    return rec;
  }

  void _handleSelectionChanged(SelectedContent? content) {
    final text = content?.plainText.trim() ?? '';
    if (text.isEmpty) {
      widget.onSelectionChanged(null);
      return;
    }

    // Map selected text back to the matching slice on this page for exact
    // chapterIndex + charOffset + quote context + CFI.
    var resolvedCfi = widget.page.cfi;
    int? startCharOffset;
    int? endCharOffset;
    String? quotePrefix;
    String? quoteSuffix;
    int? matchedSliceIndex;

    for (var sliceIdx = 0; sliceIdx < widget.page.slices.length; sliceIdx++) {
      final slice = widget.page.slices[sliceIdx];
      if (slice is NativeTextSlice) {
        final visible = slice.visibleText;
        final localMatch = visible.indexOf(text);
        if (localMatch >= 0) {
          matchedSliceIndex = sliceIdx;
          final sliceBase = slice.textBlock.startCharOffset + slice.localStartChar;
          startCharOffset = sliceBase + localMatch;
          endCharOffset = startCharOffset + text.length;
          final preStart = (localMatch - 24).clamp(0, localMatch);
          final postEnd = (localMatch + text.length + 24)
              .clamp(localMatch + text.length, visible.length);
          if (localMatch > preStart) {
            quotePrefix = visible.substring(preStart, localMatch);
          }
          if (postEnd > localMatch + text.length) {
            quoteSuffix = visible.substring(localMatch + text.length, postEnd);
          }
          resolvedCfi = EpubCfiCodec.encode(
            spineIndex: widget.page.spineIndex,
            domPath: slice.textBlock.domPath,
            charOffset: startCharOffset,
          );
          break;
        }
      }
    }

    // Fallback: match when selection spans across slice boundaries
    if (startCharOffset == null) {
      final buffer = StringBuffer();
      final starts = <({int bufStart, int globalStart, List<int> domPath})>[];
      for (final slice in widget.page.slices) {
        if (slice is NativeTextSlice) {
          if (buffer.isNotEmpty) buffer.write('\n');
          starts.add((
            bufStart: buffer.length,
            globalStart: slice.textBlock.startCharOffset + slice.localStartChar,
            domPath: slice.textBlock.domPath,
          ));
          buffer.write(slice.visibleText);
        }
      }
      final combined = buffer.toString();
      final idx = combined.indexOf(text);
      if (idx >= 0) {
        for (var i = starts.length - 1; i >= 0; i--) {
          if (idx >= starts[i].bufStart) {
            final entry = starts[i];
            startCharOffset = entry.globalStart + (idx - entry.bufStart);
            endCharOffset = startCharOffset + text.length;
            resolvedCfi = EpubCfiCodec.encode(
              spineIndex: widget.page.spineIndex,
              domPath: entry.domPath,
              charOffset: startCharOffset,
            );
            break;
          }
        }
      }
    }

    final sliceCount = widget.page.slices.length;
    final sliceFraction = matchedSliceIndex != null && sliceCount > 0
        ? ((matchedSliceIndex + 0.5) / sliceCount).clamp(0.0, 1.0)
        : 0.5;
    final anchorYFraction = _lastPointerYFraction ?? sliceFraction;

    widget.onSelectionChanged(
      ReaderTextSelection(
        text: text,
        cfi: resolvedCfi,
        chapterIndex: widget.page.spineIndex,
        startCharOffset: startCharOffset ?? widget.page.startCharOffset,
        endCharOffset: endCharOffset ??
            ((startCharOffset ?? widget.page.startCharOffset) + text.length),
        quotePrefix: quotePrefix,
        quoteSuffix: quoteSuffix,
        anchorYFraction: anchorYFraction,
      ),
    );
  }

  void _recordPointerY(PointerEvent event) {
    final screenHeight = MediaQuery.sizeOf(context).height;
    if (screenHeight <= 0) return;
    _lastPointerYFraction = (event.position.dy / screenHeight).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final baseStyle = NativeTypography.buildBaseTextStyle(
      widget.settings,
      widget.foregroundColor,
    );

    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < widget.page.slices.length; i++)
          _buildSlice(context, widget.page.slices[i], baseStyle, isFirstOnPage: i == 0),
      ],
    );

    if (!widget.wrapInSelectionArea) return column;

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _recordPointerY,
      onPointerMove: _recordPointerY,
      child: SelectionArea(
        contextMenuBuilder: (_, _) => const SizedBox.shrink(),
        onSelectionChanged: _handleSelectionChanged,
        child: column,
      ),
    );
  }

  Widget _buildSlice(
    BuildContext context,
    NativePageSlice slice,
    TextStyle baseStyle, {
    required bool isFirstOnPage,
  }) {
    if (slice is NativeHrSlice) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Divider(
          height: 4,
          thickness: 1,
          color: widget.foregroundColor.withValues(alpha: 0.2),
        ),
      );
    }

    if (slice is NativeImageSlice) {
      return _NativeImageWidget(
        slice: slice,
        foregroundColor: widget.foregroundColor,
        loadAssetBytes: widget.loadAssetBytes,
      );
    }

    if (slice is NativeTableSlice) {
      return _NativeTableWidget(
        slice: slice,
        baseStyle: baseStyle,
        foregroundColor: widget.foregroundColor,
        backgroundColor: widget.backgroundColor,
        accentColor: widget.accentColor,
      );
    }

    if (slice is NativeListSlice) {
      return _buildListSlice(slice, baseStyle);
    }

    if (slice is NativeTextSlice) {
      return _buildTextSlice(slice, baseStyle, isFirstOnPage: isFirstOnPage);
    }

    return const SizedBox.shrink();
  }

  Widget _buildListSlice(NativeListSlice slice, TextStyle baseStyle) {
    final items = slice.listBlock.items;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = slice.startItem; i < slice.endItem; i++)
            Padding(
              padding: EdgeInsets.only(
                left: 16.0 + (items[i].depth * 18.0),
                bottom: 6.0,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 24,
                    child: Text(
                      items[i].marker,
                      style: baseStyle.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  Expanded(
                    child: Text(items[i].plainText, style: baseStyle),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTextSlice(
    NativeTextSlice slice,
    TextStyle baseStyle, {
    required bool isFirstOnPage,
  }) {
    final block = slice.textBlock;
    final align =
        NativeTypography.resolveBlockTextAlign(block.css, widget.settings);
    final insets = NativeTypography.resolveBlockInsets(
      block: block,
      isFirstOnPage: isFirstOnPage,
      isFirstFragment: slice.isFirstFragment,
      isLastFragment: slice.isLastFragment,
    );

    final isTtsActive = widget.highlightedTtsBlockId == block.id;
    final span = _buildInteractiveTextSpan(
      slice: slice,
      baseStyle: isTtsActive
          ? baseStyle.copyWith(backgroundColor: const Color(0x59E5A50A))
          : baseStyle,
      textIndent: insets.indent,
    );

    Widget textWidget = Text.rich(span, textAlign: align);

    if (block.isBlockquote) {
      textWidget = Container(
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: widget.accentColor.withValues(alpha: 0.55),
              width: 3,
            ),
          ),
        ),
        padding: const EdgeInsets.only(left: 9),
        child: textWidget,
      );
    }

    if (block.isCodeBlock) {
      textWidget = Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: widget.foregroundColor.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(6),
        ),
        child: textWidget,
      );
    }

    return Padding(
      padding: EdgeInsets.only(
        left: insets.left,
        right: insets.right,
        top: insets.top,
        bottom: insets.bottom,
      ),
      child: textWidget,
    );
  }

  TextSpan _buildInteractiveTextSpan({
    required NativeTextSlice slice,
    required TextStyle baseStyle,
    double textIndent = 0.0,
  }) {
    final block = slice.textBlock;
    final globalStart = block.startCharOffset + slice.localStartChar;
    final globalEnd = block.startCharOffset + slice.localEndChar;

    final sliceAnnotations = _resolveSliceAnnotationIntervals(
      slice: slice,
      globalStart: globalStart,
      globalEnd: globalEnd,
    );

    final children = <InlineSpan>[];
    if (textIndent > 0.0) {
      children.add(WidgetSpan(child: SizedBox(width: textIndent)));
    }

    for (final run in block.runs) {
      if (run.endCharOffset <= globalStart || run.startCharOffset >= globalEnd) {
        continue;
      }

      if (run.inlineImageArchivePath != null) {
        children.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: _InlineArchiveImage(
              archivePath: run.inlineImageArchivePath!,
              height: (baseStyle.fontSize ?? 16.0) * 1.25,
              loadAssetBytes: widget.loadAssetBytes,
            ),
          ),
        );
        continue;
      }

      final s = (globalStart - run.startCharOffset).clamp(0, run.text.length);
      final e = (globalEnd - run.startCharOffset).clamp(s, run.text.length);
      if (e <= s) continue;

      final subText = run.text.substring(s, e);
      final runGlobalStart = run.startCharOffset + s;
      final runGlobalEnd = run.startCharOffset + e;

      final runStyle = NativeTypography.applyRunStyle(
        base: baseStyle,
        css: run.css,
        settings: widget.settings,
        accentColor: widget.accentColor,
        linkHref: run.linkHref,
      );

      final linkRec = run.linkHref != null
          ? _registerTap(
              () => widget.onLinkTap(
                run.linkHref!,
                run.linkKind ?? EpubLinkKind.internal,
                widget.page.spineIndex,
              ),
            )
          : null;

      // Apply search highlights + chapter/charOffset-accurate annotation intervals
      final highlights = _findRunHighlights(
        subText,
        runGlobalStart: runGlobalStart,
        runGlobalEnd: runGlobalEnd,
        sliceAnnotations: sliceAnnotations,
      );

      if (highlights.isEmpty) {
        children.add(
          TextSpan(
            text: subText,
            style: runStyle,
            recognizer: linkRec,
          ),
        );
      } else {
        var cursor = 0;
        for (final h in highlights) {
          final start = h.start.clamp(cursor, subText.length);
          final end = h.end.clamp(start, subText.length);
          if (start > cursor) {
            children.add(
              TextSpan(
                text: subText.substring(cursor, start),
                style: runStyle,
                recognizer: linkRec,
              ),
            );
          }
          if (end > start) {
            children.add(
              TextSpan(
                text: subText.substring(start, end),
                style: runStyle.copyWith(backgroundColor: h.color),
                recognizer: h.annotationCfi != null
                    ? _registerTap(() => widget.onAnnotationTap(h.annotationCfi!))
                    : linkRec,
              ),
            );
          }
          cursor = end;
        }
        if (cursor < subText.length) {
          children.add(
            TextSpan(
              text: subText.substring(cursor),
              style: runStyle,
              recognizer: linkRec,
            ),
          );
        }
      }
    }

    if (children.isEmpty) {
      return TextSpan(text: slice.visibleText, style: baseStyle);
    }
    return TextSpan(children: children, style: baseStyle);
  }

  List<({int start, int end, Color color, String cfi})>
      _resolveSliceAnnotationIntervals({
    required NativeTextSlice slice,
    required int globalStart,
    required int globalEnd,
  }) {
    final out = <({int start, int end, Color color, String cfi})>[];
    final visible = slice.visibleText;

    for (final ann in widget.annotationsByCfi.values) {
      if (ann.text.isEmpty) continue;
      if (ann.chapterIndex != null && ann.chapterIndex != widget.page.spineIndex) {
        continue;
      }

      int? annStart;
      int? annEnd;

      // 1. Exact global chapter charOffset mapping (cross-run & duplicate-word safe)
      final explicitOffset =
          ann.charOffset ?? EpubCfiCodec.decode(ann.cfi)?.charOffset;
      if (explicitOffset != null && explicitOffset >= 0) {
        final candidateEnd = explicitOffset + ann.text.length;
        if (candidateEnd > globalStart && explicitOffset < globalEnd) {
          annStart = explicitOffset;
          annEnd = candidateEnd;
        }
      }

      // 2. Fallback to quote context / text matching when CFI has no chapter offset
      if (annStart == null && ann.chapterIndex == null && explicitOffset == null) {
        final fullNeedle =
            '${ann.quotePrefix ?? ''}${ann.text}${ann.quoteSuffix ?? ''}';
        var localIdx = fullNeedle.length > ann.text.length
            ? visible.indexOf(fullNeedle)
            : -1;
        if (localIdx >= 0) {
          localIdx += (ann.quotePrefix?.length ?? 0);
        } else {
          localIdx = visible.indexOf(ann.text);
        }
        if (localIdx >= 0) {
          annStart = globalStart + localIdx;
          annEnd = annStart + ann.text.length;
        }
      }

      if (annStart != null && annEnd != null) {
        out.add((
          start: annStart,
          end: annEnd,
          color: _parseHexColor(ann.color).withValues(alpha: 0.42),
          cfi: ann.cfi,
        ));
      }
    }

    return out;
  }

  List<({int start, int end, Color color, String? annotationCfi})>
      _findRunHighlights(
    String text, {
    required int runGlobalStart,
    required int runGlobalEnd,
    required List<({int start, int end, Color color, String cfi})>
        sliceAnnotations,
  }) {
    final ranges =
        <({int start, int end, Color color, String? annotationCfi})>[];

    final q = widget.activeSearchQuery;
    if (q != null && q.isNotEmpty) {
      final hay = widget.searchMatchCase ? text : text.toLowerCase();
      final needle = widget.searchMatchCase ? q : q.toLowerCase();
      var idx = 0;
      while (true) {
        final found = hay.indexOf(needle, idx);
        if (found < 0) break;
        ranges.add((
          start: found,
          end: found + q.length,
          color: const Color(0x88E5A50A),
          annotationCfi: null,
        ));
        idx = found + q.length;
      }
    }

    for (final ann in sliceAnnotations) {
      if (ann.end <= runGlobalStart || ann.start >= runGlobalEnd) continue;
      final localStart = (ann.start - runGlobalStart).clamp(0, text.length);
      final localEnd = (ann.end - runGlobalStart).clamp(localStart, text.length);
      if (localEnd > localStart) {
        ranges.add((
          start: localStart,
          end: localEnd,
          color: ann.color,
          annotationCfi: ann.cfi,
        ));
      }
    }

    ranges.sort((a, b) => a.start.compareTo(b.start));
    return ranges;
  }

  static Color _parseHexColor(String hex) {
    final cleaned = hex.replaceFirst('#', '');
    final value = int.tryParse(cleaned, radix: 16);
    if (value == null) return const Color(0xFFFFE066);
    return cleaned.length == 6 ? Color(0xFF000000 | value) : Color(value);
  }
}

class _InlineArchiveImage extends StatefulWidget {
  final String archivePath;
  final double height;
  final Future<Uint8List?> Function(String archivePath) loadAssetBytes;

  const _InlineArchiveImage({
    required this.archivePath,
    required this.height,
    required this.loadAssetBytes,
  });

  @override
  State<_InlineArchiveImage> createState() => _InlineArchiveImageState();
}

class _InlineArchiveImageState extends State<_InlineArchiveImage> {
  late Future<Uint8List?> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.loadAssetBytes(widget.archivePath);
  }

  @override
  void didUpdateWidget(covariant _InlineArchiveImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.archivePath != widget.archivePath) {
      _future = widget.loadAssetBytes(widget.archivePath);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodeHeight = (widget.height * dpr).round().clamp(32, 512);
    return FutureBuilder<Uint8List?>(
      future: _future,
      builder: (context, snap) {
        final bytes = snap.data;
        if (bytes == null || bytes.isEmpty) {
          return SizedBox(width: widget.height, height: widget.height);
        }
        return Image.memory(
          bytes,
          height: widget.height,
          cacheHeight: decodeHeight,
          gaplessPlayback: true,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        );
      },
    );
  }
}

class _NativeImageWidget extends StatefulWidget {
  final NativeImageSlice slice;
  final Color foregroundColor;
  final Future<Uint8List?> Function(String archivePath) loadAssetBytes;

  const _NativeImageWidget({
    required this.slice,
    required this.foregroundColor,
    required this.loadAssetBytes,
  });

  @override
  State<_NativeImageWidget> createState() => _NativeImageWidgetState();
}

class _NativeImageWidgetState extends State<_NativeImageWidget> {
  Future<Uint8List?>? _bytesFuture;

  @override
  void initState() {
    super.initState();
    final path = widget.slice.imageBlock.archivePath;
    if (path != null) {
      _bytesFuture = widget.loadAssetBytes(path);
    }
  }

  @override
  void didUpdateWidget(covariant _NativeImageWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextPath = widget.slice.imageBlock.archivePath;
    if (oldWidget.slice.imageBlock.archivePath != nextPath) {
      _bytesFuture = nextPath != null ? widget.loadAssetBytes(nextPath) : null;
    }
  }

  void _openLightbox(BuildContext context, {Uint8List? bytes, String? svg}) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (ctx) => GestureDetector(
        onTap: () => Navigator.of(ctx).pop(),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            iconTheme: const IconThemeData(color: Colors.white),
          ),
          body: Center(
            child: InteractiveViewer(
              minScale: 0.8,
              maxScale: 4.5,
              child: bytes != null
                  ? Image.memory(bytes, fit: BoxFit.contain)
                  : (svg != null
                      ? _EpubSvgCanvas(svgMarkup: svg)
                      : const SizedBox.shrink()),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final block = widget.slice.imageBlock;

    Widget content;
    if (block.svgMarkup != null && block.svgMarkup!.isNotEmpty) {
      content = GestureDetector(
        onTap: () => _openLightbox(context, svg: block.svgMarkup),
        child: SizedBox(
          width: widget.slice.displayWidth,
          height: widget.slice.displayHeight,
          child: _EpubSvgCanvas(svgMarkup: block.svgMarkup!),
        ),
      );
    } else if (_bytesFuture != null) {
      content = FutureBuilder<Uint8List?>(
        future: _bytesFuture,
        builder: (context, snap) {
          final bytes = snap.data;
          if (bytes == null || bytes.isEmpty) {
            return SizedBox(
              width: widget.slice.displayWidth,
              height: widget.slice.displayHeight,
              child: Center(
                child: Icon(
                  Icons.image_outlined,
                  color: widget.foregroundColor.withValues(alpha: 0.35),
                ),
              ),
            );
          }
          final dpr = MediaQuery.devicePixelRatioOf(context);
          final decodeWidth =
              (widget.slice.displayWidth * dpr).round().clamp(64, 2048);
          return GestureDetector(
            onTap: () => _openLightbox(context, bytes: bytes),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: widget.slice.displayWidth,
                maxHeight: widget.slice.displayHeight,
              ),
              child: Image.memory(
                bytes,
                width: widget.slice.displayWidth,
                cacheWidth: decodeWidth,
                gaplessPlayback: true,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => Text(
                  block.altText ?? '[Image]',
                  style: TextStyle(
                    color: widget.foregroundColor.withValues(alpha: 0.6),
                  ),
                ),
              ),
            ),
          );
        },
      );
    } else {
      content = const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          Center(child: content),
          if (block.caption != null && block.caption!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              block.caption!,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontStyle: FontStyle.italic,
                color: widget.foregroundColor.withValues(alpha: 0.7),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Pure-Dart lightweight SVG vector renderer supporting basic shapes and paths.
class _EpubSvgCanvas extends StatelessWidget {
  final String svgMarkup;

  const _EpubSvgCanvas({required this.svgMarkup});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _SvgPainter(svgMarkup),
      child: const SizedBox.expand(),
    );
  }
}

class _SvgPainter extends CustomPainter {
  final String svgMarkup;

  _SvgPainter(this.svgMarkup);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    try {
      final doc = XmlDocument.parse(svgMarkup);
      final svg = doc.rootElement;
      final vb = svg.getAttribute('viewBox')?.trim().split(RegExp(r'[\s,]+'));
      var vbW = double.tryParse(svg.getAttribute('width') ?? '') ?? size.width;
      var vbH = double.tryParse(svg.getAttribute('height') ?? '') ?? size.height;
      var vbX = 0.0;
      var vbY = 0.0;
      if (vb != null && vb.length == 4) {
        vbX = double.tryParse(vb[0]) ?? 0.0;
        vbY = double.tryParse(vb[1]) ?? 0.0;
        vbW = double.tryParse(vb[2]) ?? vbW;
        vbH = double.tryParse(vb[3]) ?? vbH;
      }
      if (vbW <= 0 || vbH <= 0) return;

      final scale = (size.width / vbW < size.height / vbH)
          ? size.width / vbW
          : size.height / vbH;
      final dx = (size.width - vbW * scale) / 2.0 - vbX * scale;
      final dy = (size.height - vbH * scale) / 2.0 - vbY * scale;

      canvas.save();
      canvas.translate(dx, dy);
      canvas.scale(scale, scale);

      for (final el in svg.descendants.whereType<XmlElement>()) {
        final tag = el.name.local.toLowerCase();
        final fill = _parseSvgColor(el.getAttribute('fill'), Colors.black);
        final stroke = _parseSvgColor(el.getAttribute('stroke'), Colors.transparent);
        final strokeW =
            double.tryParse(el.getAttribute('stroke-width') ?? '') ?? 1.0;

        void drawShape(void Function(Paint p) fn) {
          if (fill != Colors.transparent) {
            fn(Paint()
              ..color = fill
              ..style = PaintingStyle.fill);
          }
          if (stroke != Colors.transparent) {
            fn(Paint()
              ..color = stroke
              ..strokeWidth = strokeW
              ..style = PaintingStyle.stroke);
          }
        }

        if (tag == 'rect') {
          final x = double.tryParse(el.getAttribute('x') ?? '') ?? 0;
          final y = double.tryParse(el.getAttribute('y') ?? '') ?? 0;
          final w = double.tryParse(el.getAttribute('width') ?? '') ?? 0;
          final h = double.tryParse(el.getAttribute('height') ?? '') ?? 0;
          drawShape((p) => canvas.drawRect(Rect.fromLTWH(x, y, w, h), p));
        } else if (tag == 'circle') {
          final cx = double.tryParse(el.getAttribute('cx') ?? '') ?? 0;
          final cy = double.tryParse(el.getAttribute('cy') ?? '') ?? 0;
          final r = double.tryParse(el.getAttribute('r') ?? '') ?? 0;
          drawShape((p) => canvas.drawCircle(Offset(cx, cy), r, p));
        } else if (tag == 'ellipse') {
          final cx = double.tryParse(el.getAttribute('cx') ?? '') ?? 0;
          final cy = double.tryParse(el.getAttribute('cy') ?? '') ?? 0;
          final rx = double.tryParse(el.getAttribute('rx') ?? '') ?? 0;
          final ry = double.tryParse(el.getAttribute('ry') ?? '') ?? 0;
          drawShape(
            (p) => canvas.drawOval(
              Rect.fromCenter(center: Offset(cx, cy), width: rx * 2, height: ry * 2),
              p,
            ),
          );
        } else if (tag == 'line') {
          final x1 = double.tryParse(el.getAttribute('x1') ?? '') ?? 0;
          final y1 = double.tryParse(el.getAttribute('y1') ?? '') ?? 0;
          final x2 = double.tryParse(el.getAttribute('x2') ?? '') ?? 0;
          final y2 = double.tryParse(el.getAttribute('y2') ?? '') ?? 0;
          final p = Paint()
            ..color = stroke != Colors.transparent ? stroke : Colors.black
            ..strokeWidth = strokeW
            ..style = PaintingStyle.stroke;
          canvas.drawLine(Offset(x1, y1), Offset(x2, y2), p);
        } else if (tag == 'path') {
          final d = el.getAttribute('d');
          if (d != null && d.isNotEmpty) {
            final path = _parseSimpleSvgPath(d);
            drawShape((p) => canvas.drawPath(path, p));
          }
        }
      }

      canvas.restore();
    } catch (_) {}
  }

  Color _parseSvgColor(String? raw, Color fallback) {
    if (raw == null || raw.isEmpty) return fallback;
    final lower = raw.trim().toLowerCase();
    if (lower == 'none' || lower == 'transparent') return Colors.transparent;
    if (lower.startsWith('#')) {
      final hex = lower.substring(1);
      if (hex.length == 3) {
        final expanded =
            '${hex[0]}${hex[0]}${hex[1]}${hex[1]}${hex[2]}${hex[2]}';
        final val = int.tryParse(expanded, radix: 16);
        if (val != null) return Color(0xFF000000 | val);
      } else if (hex.length == 6) {
        final val = int.tryParse(hex, radix: 16);
        if (val != null) return Color(0xFF000000 | val);
      }
    }
    return fallback;
  }

  Path _parseSimpleSvgPath(String d) {
    final path = Path();
    final tokens = RegExp(r'[MLHVZmlhvz]|[-+]?\d*\.?\d+(?:[eE][-+]?\d+)?')
        .allMatches(d)
        .map((m) => m.group(0)!)
        .toList();
    var idx = 0;
    var cmd = '';
    var curX = 0.0;
    var curY = 0.0;

    double nextNum() =>
        idx < tokens.length ? (double.tryParse(tokens[idx++]) ?? 0.0) : 0.0;

    while (idx < tokens.length) {
      final tok = tokens[idx];
      if (RegExp(r'^[MLHVZmlhvz]$').hasMatch(tok)) {
        cmd = tok;
        idx++;
        if (cmd == 'Z' || cmd == 'z') {
          path.close();
        }
        continue;
      }
      switch (cmd) {
        case 'M':
          curX = nextNum();
          curY = nextNum();
          path.moveTo(curX, curY);
          cmd = 'L';
          break;
        case 'm':
          curX += nextNum();
          curY += nextNum();
          path.moveTo(curX, curY);
          cmd = 'l';
          break;
        case 'L':
          curX = nextNum();
          curY = nextNum();
          path.lineTo(curX, curY);
          break;
        case 'l':
          curX += nextNum();
          curY += nextNum();
          path.lineTo(curX, curY);
          break;
        case 'H':
          curX = nextNum();
          path.lineTo(curX, curY);
          break;
        case 'h':
          curX += nextNum();
          path.lineTo(curX, curY);
          break;
        case 'V':
          curY = nextNum();
          path.lineTo(curX, curY);
          break;
        case 'v':
          curY += nextNum();
          path.lineTo(curX, curY);
          break;
        default:
          idx++;
      }
    }
    return path;
  }

  @override
  bool shouldRepaint(covariant _SvgPainter oldDelegate) =>
      oldDelegate.svgMarkup != svgMarkup;
}

class _NativeTableWidget extends StatelessWidget {
  final NativeTableSlice slice;
  final TextStyle baseStyle;
  final Color foregroundColor;
  final Color backgroundColor;
  final Color accentColor;

  const _NativeTableWidget({
    required this.slice,
    required this.baseStyle,
    required this.foregroundColor,
    required this.backgroundColor,
    required this.accentColor,
  });

  void _openWideTableModal(BuildContext context) {
    ReaderTapZoneOverlay.markInnerTapHandled(context);
    final table = slice.tableBlock;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: backgroundColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Table (${table.columnCount} columns)',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      color: foregroundColor,
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close, color: foregroundColor),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Flexible(
                child: SingleChildScrollView(
                  scrollDirection: Axis.vertical,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: _buildTableGrid(table.rows, table.columnCount, wide: true),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTableGrid(
    List<EpubTableRow> rows,
    int colCount, {
    bool wide = false,
  }) {
    final borderColor = foregroundColor.withValues(alpha: 0.22);
    final cellStyle = baseStyle.copyWith(
      fontSize: ((baseStyle.fontSize ?? 16.0) * 0.86).clamp(11.0, 20.0),
      height: 1.35,
    );

    return Table(
      defaultColumnWidth: wide
          ? const IntrinsicColumnWidth()
          : const FlexColumnWidth(),
      border: TableBorder.all(color: borderColor, width: 0.8),
      children: [
        for (final row in rows)
          TableRow(
            decoration: row.isHeaderRow
                ? BoxDecoration(
                    color: foregroundColor.withValues(alpha: 0.08),
                  )
                : null,
            children: [
              for (var c = 0; c < colCount; c++)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: c < row.cells.length
                      ? Text(
                          row.cells[c].plainText,
                          style: row.cells[c].isHeader
                              ? cellStyle.copyWith(fontWeight: FontWeight.bold)
                              : cellStyle,
                        )
                      : const SizedBox.shrink(),
                ),
            ],
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final table = slice.tableBlock;
    final visibleRows = <EpubTableRow>[
      if (slice.repeatHeader && table.rows.isNotEmpty) table.rows.first,
      ...table.rows.sublist(slice.startRow, slice.endRow),
    ];

    final isWideTable = table.columnCount > 3;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            onTap: isWideTable ? () => _openWideTableModal(context) : null,
            child: _buildTableGrid(visibleRows, table.columnCount),
          ),
          if (isWideTable)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => _openWideTableModal(context),
                icon: Icon(Icons.open_in_full_rounded, size: 15, color: accentColor),
                label: Text(
                  'Inspect full table (${table.columnCount} cols)',
                  style: TextStyle(fontSize: 12, color: accentColor),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Shows an in-place footnote popover with an option to jump to the note target.
Future<void> showNativeFootnoteDialog({
  required BuildContext context,
  required String noteText,
  required Color backgroundColor,
  required Color foregroundColor,
  required Color accentColor,
  VoidCallback? onGoToNote,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: backgroundColor,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Footnote',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: foregroundColor,
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.close, color: foregroundColor),
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: SingleChildScrollView(
                child: Text(
                  noteText,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.5,
                    color: foregroundColor,
                  ),
                ),
              ),
            ),
            if (onGoToNote != null) ...[
              const SizedBox(height: 14),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonal(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    onGoToNote();
                  },
                  style: FilledButton.styleFrom(
                    foregroundColor: accentColor,
                  ),
                  child: const Text('Go to note'),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// Confirms before opening an external hyperlink outside the reader.
Future<void> confirmAndLaunchExternalUrl({
  required BuildContext context,
  required String url,
}) async {
  final uri = Uri.tryParse(url);
  if (uri == null) return;

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Open external link?'),
      content: Text(url),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Open'),
        ),
      ],
    ),
  );

  if (confirmed == true) {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
