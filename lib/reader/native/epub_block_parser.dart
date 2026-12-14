import 'dart:io';
import 'dart:isolate';
import 'dart:ui';
import 'package:xml/xml.dart';
import 'epub_css_parser.dart';
import 'epub_isolate_loader.dart';

/// Classification of hyperlinks inside EPUB content.
enum EpubLinkKind {
  internal,
  footnote,
  externalUrl,
}

/// Inline run within a text block, list item, or table cell.
class EpubInlineRun {
  final String text;
  final CssStyleRule css;
  final String? linkHref;
  final EpubLinkKind? linkKind;
  final String? inlineImageArchivePath;
  final List<int> domPath;
  final int startCharOffset;
  final int endCharOffset;

  const EpubInlineRun({
    required this.text,
    this.css = CssStyleRule.empty,
    this.linkHref,
    this.linkKind,
    this.inlineImageArchivePath,
    this.domPath = const [],
    this.startCharOffset = 0,
    this.endCharOffset = 0,
  });
}

/// Semantic layout block inside a parsed EPUB chapter.
sealed class EpubBlock {
  final String id;
  final List<int> domPath;
  final int startCharOffset;
  final int endCharOffset;

  const EpubBlock({
    required this.id,
    required this.domPath,
    required this.startCharOffset,
    required this.endCharOffset,
  });
}

class EpubTextBlock extends EpubBlock {
  final String tag;
  final List<EpubInlineRun> runs;
  final CssStyleRule css;
  final int headingLevel; // 0 = non-heading, 1..6 = h1..h6
  final bool isBlockquote;
  final bool isCodeBlock;
  final String plainText;

  const EpubTextBlock({
    required super.id,
    required super.domPath,
    required super.startCharOffset,
    required super.endCharOffset,
    required this.tag,
    required this.runs,
    required this.css,
    this.headingLevel = 0,
    this.isBlockquote = false,
    this.isCodeBlock = false,
    required this.plainText,
  });

  bool get isHeading => headingLevel > 0;
}

class EpubImageBlock extends EpubBlock {
  final String? archivePath;
  final String? svgMarkup;
  final String? altText;
  final String? caption;
  final double? intrinsicWidth;
  final double? intrinsicHeight;

  const EpubImageBlock({
    required super.id,
    required super.domPath,
    required super.startCharOffset,
    required super.endCharOffset,
    this.archivePath,
    this.svgMarkup,
    this.altText,
    this.caption,
    this.intrinsicWidth,
    this.intrinsicHeight,
  });
}

class EpubTableCell {
  final List<EpubInlineRun> runs;
  final String plainText;
  final bool isHeader;
  final int colSpan;

  const EpubTableCell({
    required this.runs,
    required this.plainText,
    this.isHeader = false,
    this.colSpan = 1,
  });
}

class EpubTableRow {
  final List<EpubTableCell> cells;
  final bool isHeaderRow;

  const EpubTableRow({
    required this.cells,
    this.isHeaderRow = false,
  });
}

class EpubTableBlock extends EpubBlock {
  final List<EpubTableRow> rows;
  final int columnCount;

  const EpubTableBlock({
    required super.id,
    required super.domPath,
    required super.startCharOffset,
    required super.endCharOffset,
    required this.rows,
    required this.columnCount,
  });
}

class EpubListItem {
  final String marker;
  final List<EpubInlineRun> runs;
  final int depth;
  final String plainText;

  const EpubListItem({
    required this.marker,
    required this.runs,
    required this.depth,
    required this.plainText,
  });
}

class EpubListBlock extends EpubBlock {
  final bool ordered;
  final List<EpubListItem> items;

  const EpubListBlock({
    required super.id,
    required super.domPath,
    required super.startCharOffset,
    required super.endCharOffset,
    required this.ordered,
    required this.items,
  });
}

class EpubHrBlock extends EpubBlock {
  const EpubHrBlock({
    required super.id,
    required super.domPath,
    required super.startCharOffset,
    required super.endCharOffset,
  });
}

/// Parsed chapter AST preserving DOM CFI paths, character offsets,
/// fragment anchor targets, and footnotes.
class EpubParsedChapter {
  final int spineIndex;
  final String title;
  final String href;
  final String archivePath;
  final List<EpubBlock> blocks;
  final Map<String, int> anchorBlockIndexById;
  final Map<String, String> footnotesById;
  final String plainText;
  final int totalChars;

  const EpubParsedChapter({
    required this.spineIndex,
    required this.title,
    required this.href,
    required this.archivePath,
    required this.blocks,
    required this.anchorBlockIndexById,
    required this.footnotesById,
    required this.plainText,
    required this.totalChars,
  });
}

/// Parses chapter XHTML into semantic [EpubBlock]s with CSS resolution,
/// hyperlink/footnote metadata, and CFI DOM paths.
class EpubBlockParser {
  /// Extracts stylesheet archive paths referenced via `<link rel="stylesheet">`.
  static List<String> extractLinkedStylesheetPaths(
    String rawHtml,
    String chapterArchivePath,
  ) {
    final paths = <String>[];
    final linkRegex = RegExp(
      r'''<link\b[^>]*href\s*=\s*["']([^"']+)["'][^>]*>''',
      caseSensitive: false,
    );
    for (final m in linkRegex.allMatches(rawHtml)) {
      final tag = m.group(0)?.toLowerCase() ?? '';
      if (!tag.contains('stylesheet') && !tag.contains('.css')) continue;
      final href = m.group(1);
      if (href == null || href.trim().isEmpty) continue;
      paths.add(_resolvePath(chapterArchivePath, href));
    }
    return paths;
  }

  /// Parses raw XHTML off the main isolate via [Isolate.run].
  ///
  /// Under Flutter's fake-async `FLUTTER_TEST` harness, runs synchronously
  /// unless [forceIsolate] is set so widget tests complete deterministically.
  static Future<EpubParsedChapter> parseInBackground({
    required int spineIndex,
    required String rawHtml,
    required String href,
    required String archivePath,
    required String defaultTitle,
    List<String> externalStylesheets = const [],
    bool forceIsolate = false,
  }) async {
    final isTestEnv = Platform.environment.containsKey('FLUTTER_TEST');
    if (!forceIsolate && isTestEnv) {
      return parse(
        spineIndex: spineIndex,
        rawHtml: rawHtml,
        href: href,
        archivePath: archivePath,
        defaultTitle: defaultTitle,
        externalStylesheets: externalStylesheets,
      );
    }

    final copiedCss = List<String>.unmodifiable(externalStylesheets);
    return Isolate.run(
      () => EpubBlockParser.parse(
        spineIndex: spineIndex,
        rawHtml: rawHtml,
        href: href,
        archivePath: archivePath,
        defaultTitle: defaultTitle,
        externalStylesheets: copiedCss,
      ),
    );
  }

  /// Parses raw XHTML into an [EpubParsedChapter].
  static EpubParsedChapter parse({
    required int spineIndex,
    required String rawHtml,
    required String href,
    required String archivePath,
    required String defaultTitle,
    List<String> externalStylesheets = const [],
  }) {
    final cssParser = EpubCssParser();
    for (final css in externalStylesheets) {
      cssParser.addStylesheet(css);
    }

    XmlDocument? doc;
    try {
      doc = XmlDocument.parse(rawHtml);
    } catch (_) {
      final sanitized = _sanitizeMalformedXhtml(rawHtml);
      try {
        doc = XmlDocument.parse(sanitized);
      } catch (_) {
        doc = null;
      }
    }

    if (doc == null) {
      return _fallbackRegexParse(
        spineIndex: spineIndex,
        rawHtml: rawHtml,
        href: href,
        archivePath: archivePath,
        defaultTitle: defaultTitle,
      );
    }

    for (final styleEl in doc.findAllElements('style')) {
      cssParser.addStylesheet(styleEl.innerText);
    }

    var title = defaultTitle;
    final titleElem = doc.findAllElements('title').firstOrNull;
    if (titleElem != null && titleElem.innerText.trim().isNotEmpty) {
      title = _normalizeSpace(_decodeEntities(titleElem.innerText));
    } else {
      final heading = doc.findAllElements('h1').firstOrNull ??
          doc.findAllElements('h2').firstOrNull ??
          doc.findAllElements('h3').firstOrNull;
      if (heading != null && heading.innerText.trim().isNotEmpty) {
        title = _normalizeSpace(_decodeEntities(heading.innerText));
      }
    }

    final footnotesById = <String, String>{};
    _collectFootnotes(doc, footnotesById);

    final body = doc.findAllElements('body').firstOrNull ?? doc.rootElement;
    final bodyDomPath = _domPathFromRoot(doc.rootElement, body);

    final builder = _ChapterAstBuilder(
      spineIndex: spineIndex,
      archivePath: archivePath,
      cssParser: cssParser,
      footnotesById: footnotesById,
    );

    builder.visitContainer(
      body,
      domPath: bodyDomPath,
      inheritedCss: CssStyleRule.empty,
    );

    return EpubParsedChapter(
      spineIndex: spineIndex,
      title: title,
      href: href,
      archivePath: archivePath,
      blocks: builder.blocks,
      anchorBlockIndexById: builder.anchorBlockIndexById,
      footnotesById: footnotesById,
      plainText: builder.plainTextBuffer.toString(),
      totalChars: builder.charCursor,
    );
  }

  static void _collectFootnotes(
    XmlDocument doc,
    Map<String, String> out,
  ) {
    for (final el in doc.descendants.whereType<XmlElement>()) {
      final id = el.getAttribute('id');
      if (id == null || id.isEmpty) continue;
      final tag = el.name.local.toLowerCase();
      final epubType =
          (el.getAttribute('epub:type') ?? el.getAttribute('type') ?? '')
              .toLowerCase();
      final role = (el.getAttribute('role') ?? '').toLowerCase();
      final cls = (el.getAttribute('class') ?? '').toLowerCase();

      final isNoteContainer = tag == 'aside' ||
          epubType.contains('footnote') ||
          epubType.contains('endnote') ||
          epubType.contains('rearnote') ||
          role == 'doc-footnote' ||
          role == 'doc-endnote' ||
          cls.contains('footnote') ||
          cls.contains('endnote') ||
          id.toLowerCase().startsWith('fn') ||
          id.toLowerCase().startsWith('note');

      if (isNoteContainer) {
        final text = _normalizeSpace(_decodeEntities(el.innerText));
        if (text.isNotEmpty) {
          out[id] = text;
        }
      }
    }
  }

  static List<int> _domPathFromRoot(XmlElement root, XmlElement target) {
    if (identical(root, target)) return const [4];
    final path = <int>[];
    XmlNode? curr = target;
    while (curr != null && !identical(curr, root)) {
      final parent = curr.parent;
      if (parent is XmlElement) {
        final elementSiblings =
            parent.children.whereType<XmlElement>().toList();
        final idx = elementSiblings.indexOf(curr as XmlElement);
        path.insert(0, (idx + 1) * 2);
      }
      curr = parent;
    }
    return path.isEmpty ? const [4] : path;
  }

  static EpubParsedChapter _fallbackRegexParse({
    required int spineIndex,
    required String rawHtml,
    required String href,
    required String archivePath,
    required String defaultTitle,
  }) {
    final cleaned = rawHtml
        .replaceAll(
          RegExp(r'<script\b[^<]*(?:(?!<\/script>)<[^<]*)*<\/script>',
              caseSensitive: false),
          '',
        )
        .replaceAll(
          RegExp(r'<style\b[^<]*(?:(?!<\/style>)<[^<]*)*<\/style>',
              caseSensitive: false),
          '',
        );

    final blocks = <EpubBlock>[];
    final buffer = StringBuffer();
    var cursor = 0;
    var blockIdx = 0;

    final matches = RegExp(
      r'<(p|h[1-6]|li|blockquote|pre)[^>]*>(.*?)<\/\1>',
      caseSensitive: false,
      dotAll: true,
    ).allMatches(cleaned);

    for (final m in matches) {
      final tag = (m.group(1) ?? 'p').toLowerCase();
      final rawInner = m.group(2) ?? '';
      final text = _normalizeSpace(
        _decodeEntities(rawInner.replaceAll(RegExp(r'<[^>]*>'), '')),
      );
      if (text.isEmpty) continue;

      final start = cursor;
      final end = start + text.length;
      final headingLevel = tag.startsWith('h') ? (int.tryParse(tag[1]) ?? 0) : 0;

      blocks.add(
        EpubTextBlock(
          id: 'ch${spineIndex}_b${blockIdx++}',
          domPath: [4, (blockIdx) * 2],
          startCharOffset: start,
          endCharOffset: end,
          tag: tag,
          runs: [
            EpubInlineRun(
              text: text,
              startCharOffset: start,
              endCharOffset: end,
            ),
          ],
          css: CssStyleRule.empty,
          headingLevel: headingLevel,
          isBlockquote: tag == 'blockquote',
          isCodeBlock: tag == 'pre',
          plainText: text,
        ),
      );
      if (buffer.isNotEmpty) {
        buffer.write('\n\n');
        cursor += 2;
      }
      buffer.write(text);
      cursor = end;
    }

    return EpubParsedChapter(
      spineIndex: spineIndex,
      title: defaultTitle,
      href: href,
      archivePath: archivePath,
      blocks: blocks,
      anchorBlockIndexById: const {},
      footnotesById: const {},
      plainText: buffer.toString(),
      totalChars: cursor,
    );
  }

  static String _sanitizeMalformedXhtml(String raw) {
    var s = raw
        .replaceAll(RegExp(r'<!DOCTYPE[^>]*>', caseSensitive: false), '')
        .replaceAll(RegExp(r'<\?xml[^>]*\?>', caseSensitive: false), '');
    // Close common HTML void tags when unclosed in sloppy EPUB 2 markup
    for (final voidTag in ['br', 'hr', 'img', 'meta', 'link']) {
      s = s.replaceAllMapped(
        RegExp('<($voidTag)(\\b[^>]*)>', caseSensitive: false),
        (m) {
          final body = m.group(2) ?? '';
          if (body.trimRight().endsWith('/')) return m.group(0)!;
          return '<${m.group(1)}$body/>';
        },
      );
    }
    // Replace common named HTML entities not built into strict XML
    s = s
        .replaceAll('&nbsp;', '&#160;')
        .replaceAll('&mdash;', '&#8212;')
        .replaceAll('&ndash;', '&#8211;')
        .replaceAll('&hellip;', '&#8230;')
        .replaceAll('&ldquo;', '&#8220;')
        .replaceAll('&rdquo;', '&#8221;')
        .replaceAll('&lsquo;', '&#8216;')
        .replaceAll('&rsquo;', '&#8217;');
    // Escape bare ampersands that are not valid XML character/entity references
    s = s.replaceAllMapped(
      RegExp(r'&(?!(?:#\d+|#x[0-9a-fA-F]+|[a-zA-Z][\w.-]*);)'),
      (_) => '&amp;',
    );
    return s;
  }

  static String _resolvePath(String baseArchivePath, String relativeHref) {
    final cleanHref = relativeHref.split('#').first.split('?').first.trim();
    if (cleanHref.isEmpty) return baseArchivePath;
    final decoded = Uri.decodeComponent(cleanHref);
    if (decoded.startsWith('/')) {
      return EpubIsolateLoader.normalizeArchivePath(decoded.substring(1));
    }
    final dir = baseArchivePath.contains('/')
        ? baseArchivePath.substring(0, baseArchivePath.lastIndexOf('/') + 1)
        : '';
    return EpubIsolateLoader.normalizeArchivePath('$dir$decoded');
  }

  static String _normalizeSpace(String raw) =>
      raw.replaceAll(RegExp(r'\s+'), ' ').trim();

  static String _decodeEntities(String raw) => raw
      .replaceAll('&mdash;', '—')
      .replaceAll('&ndash;', '–')
      .replaceAll('&ldquo;', '“')
      .replaceAll('&rdquo;', '”')
      .replaceAll('&lsquo;', '‘')
      .replaceAll('&rsquo;', '’')
      .replaceAll('&hellip;', '…')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');
}

class _ChapterAstBuilder {
  final int spineIndex;
  final String archivePath;
  final EpubCssParser cssParser;
  final Map<String, String> footnotesById;

  final List<EpubBlock> blocks = [];
  final Map<String, int> anchorBlockIndexById = {};
  final StringBuffer plainTextBuffer = StringBuffer();
  int charCursor = 0;
  int _blockCounter = 0;

  _ChapterAstBuilder({
    required this.spineIndex,
    required this.archivePath,
    required this.cssParser,
    required this.footnotesById,
  });

  static const Set<String> _blockTags = {
    'p',
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'blockquote',
    'pre',
    'figure',
    'img',
    'svg',
    'table',
    'ul',
    'ol',
    'hr',
  };

  void _registerElementId(XmlElement el) {
    final id = el.getAttribute('id');
    if (id != null && id.isNotEmpty) {
      anchorBlockIndexById.putIfAbsent(id, () => blocks.length);
    }
  }

  void visitContainer(
    XmlElement container, {
    required List<int> domPath,
    required CssStyleRule inheritedCss,
  }) {
    final css = cssParser.resolveElementStyle(container, inherited: inheritedCss);
    if (css.displayNone == true) return;
    _registerElementId(container);

    var elementIdx = 0;
    final looseInlineBuffer = <XmlNode>[];

    void flushLooseInline() {
      if (looseInlineBuffer.isEmpty) return;
      _emitTextBlockFromNodes(
        looseInlineBuffer,
        tag: 'p',
        domPath: domPath,
        css: css,
      );
      looseInlineBuffer.clear();
    }

    for (final child in container.children) {
      if (child is XmlElement) {
        elementIdx++;
        final childPath = [...domPath, elementIdx * 2];
        final tag = child.name.local.toLowerCase();
        final childCss = cssParser.resolveElementStyle(child, inherited: css);
        if (childCss.displayNone == true) continue;

        if (_blockTags.contains(tag) || _containsBlockDescendants(child)) {
          flushLooseInline();
          _visitBlockElement(
            child,
            tag: tag,
            domPath: childPath,
            css: childCss,
          );
        } else {
          looseInlineBuffer.add(child);
        }
      } else if (child is XmlText || child is XmlCDATA) {
        if (child.value != null && child.value!.trim().isNotEmpty) {
          looseInlineBuffer.add(child);
        }
      }
    }
    flushLooseInline();
  }

  bool _containsBlockDescendants(XmlElement el) {
    for (final child in el.children.whereType<XmlElement>()) {
      final tag = child.name.local.toLowerCase();
      if (_blockTags.contains(tag) || tag == 'div' || tag == 'section' || tag == 'article') {
        return true;
      }
      if (_containsBlockDescendants(child)) return true;
    }
    return false;
  }

  void _emitImgElement(
    XmlElement imgEl, {
    required List<int> domPath,
    String? caption,
  }) {
    final src = imgEl.getAttribute('src');
    if (src == null || src.isEmpty) return;
    blocks.add(
      EpubImageBlock(
        id: 'ch${spineIndex}_b${_blockCounter++}',
        domPath: domPath,
        startCharOffset: charCursor,
        endCharOffset: charCursor,
        archivePath: EpubBlockParser._resolvePath(archivePath, src),
        altText: imgEl.getAttribute('alt'),
        caption: caption != null && caption.isNotEmpty ? caption : null,
        intrinsicWidth: _parseNumericLength(imgEl.getAttribute('width')),
        intrinsicHeight: _parseNumericLength(imgEl.getAttribute('height')),
      ),
    );
  }

  void _visitBlockElement(
    XmlElement el, {
    required String tag,
    required List<int> domPath,
    required CssStyleRule css,
  }) {
    _registerElementId(el);

    if (tag == 'hr') {
      blocks.add(
        EpubHrBlock(
          id: 'ch${spineIndex}_b${_blockCounter++}',
          domPath: domPath,
          startCharOffset: charCursor,
          endCharOffset: charCursor,
        ),
      );
      return;
    }

    if (tag == 'img') {
      _emitImgElement(el, domPath: domPath);
      return;
    }

    if (tag == 'svg') {
      _emitSvgBlock(el, domPath: domPath);
      return;
    }

    if (tag == 'figure') {
      final imgEl = el.findAllElements('img').firstOrNull;
      final svgEl = el.findAllElements('svg').firstOrNull;
      final caption = el.findAllElements('figcaption').firstOrNull?.innerText.trim();
      if (imgEl != null) {
        _emitImgElement(imgEl, domPath: domPath, caption: caption);
        return;
      } else if (svgEl != null) {
        _emitSvgBlock(svgEl, domPath: domPath, caption: caption);
        return;
      }
    }

    if (tag == 'table') {
      _emitTableBlock(el, domPath: domPath, css: css);
      return;
    }

    if (tag == 'ul' || tag == 'ol') {
      _emitListBlock(el, ordered: tag == 'ol', domPath: domPath, css: css);
      return;
    }

    if (tag == 'blockquote' || tag == 'div' || tag == 'section' || tag == 'article' || tag == 'aside') {
      if (_containsBlockDescendants(el)) {
        visitContainer(el, domPath: domPath, inheritedCss: css);
        return;
      }
    }

    _emitTextBlockFromNodes(
      el.children,
      tag: tag,
      domPath: domPath,
      css: css,
    );
  }

  static double? _parseNumericLength(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim().toLowerCase();
    if (trimmed.isEmpty || trimmed.endsWith('%')) return null;
    final numMatch = RegExp(r'^(\d+(?:\.\d+)?)(?:px)?$').firstMatch(trimmed);
    if (numMatch == null) return null;
    return double.tryParse(numMatch.group(1)!);
  }

  static ({double? width, double? height}) _extractSvgDimensions(XmlElement el) {
    var w = _parseNumericLength(el.getAttribute('width'));
    var h = _parseNumericLength(el.getAttribute('height'));
    if (w == null || h == null) {
      final viewBox = el.getAttribute('viewBox');
      if (viewBox != null && viewBox.trim().isNotEmpty) {
        final parts = viewBox
            .trim()
            .split(RegExp(r'[\s,]+'))
            .map(double.tryParse)
            .toList();
        if (parts.length == 4 &&
            parts[2] != null &&
            parts[3] != null &&
            parts[2]! > 0 &&
            parts[3]! > 0) {
          w ??= parts[2];
          h ??= parts[3];
        }
      }
    }
    return (width: w, height: h);
  }

  static String? _extractSvgImageHref(XmlElement svgEl) {
    final imageEl = svgEl.descendants
        .whereType<XmlElement>()
        .where((e) => e.name.local.toLowerCase() == 'image')
        .firstOrNull;
    if (imageEl == null) return null;
    for (final attr in imageEl.attributes) {
      if (attr.name.local.toLowerCase() == 'href' &&
          attr.value.trim().isNotEmpty) {
        return attr.value.trim();
      }
    }
    return null;
  }

  void _emitSvgBlock(
    XmlElement svgEl, {
    required List<int> domPath,
    String? caption,
  }) {
    final dims = _extractSvgDimensions(svgEl);
    // Check for embedded raster <image xlink:href="..."> first (common EPUB cover pattern)
    final href = _extractSvgImageHref(svgEl);
    if (href != null && href.isNotEmpty) {
      blocks.add(
        EpubImageBlock(
          id: 'ch${spineIndex}_b${_blockCounter++}',
          domPath: domPath,
          startCharOffset: charCursor,
          endCharOffset: charCursor,
          archivePath: EpubBlockParser._resolvePath(archivePath, href),
          caption: caption,
          intrinsicWidth: dims.width,
          intrinsicHeight: dims.height,
        ),
      );
      return;
    }

    blocks.add(
      EpubImageBlock(
        id: 'ch${spineIndex}_b${_blockCounter++}',
        domPath: domPath,
        startCharOffset: charCursor,
        endCharOffset: charCursor,
        svgMarkup: svgEl.toXmlString(),
        caption: caption,
        intrinsicWidth: dims.width,
        intrinsicHeight: dims.height,
      ),
    );
  }

  void _emitTextBlockFromNodes(
    Iterable<XmlNode> nodes, {
    required String tag,
    required List<int> domPath,
    required CssStyleRule css,
  }) {
    final runs = <EpubInlineRun>[];
    final imageMeta = <({
      String? archivePath,
      String? svgMarkup,
      String? altText,
      double? width,
      double? height,
      List<int> domPath,
    })>[];
    final blockStart = charCursor;
    final blockText = StringBuffer();

    void collect(
      XmlNode node, {
      required CssStyleRule currentCss,
      required List<int> currentPath,
      String? linkHref,
      EpubLinkKind? linkKind,
    }) {
      if (node is XmlText || node is XmlCDATA) {
        final raw = node.value ?? '';
        final text = tag == 'pre'
            ? EpubBlockParser._decodeEntities(raw)
            : EpubBlockParser._decodeEntities(raw.replaceAll(RegExp(r'\s+'), ' '));
        if (text.isEmpty) return;

        // Avoid leading whitespace at block start
        final effective = (blockText.isEmpty && tag != 'pre') ? text.trimLeft() : text;
        if (effective.isEmpty) return;

        final start = charCursor;
        final end = start + effective.length;
        charCursor = end;
        blockText.write(effective);
        runs.add(
          EpubInlineRun(
            text: effective,
            css: currentCss,
            linkHref: linkHref,
            linkKind: linkKind,
            domPath: currentPath,
            startCharOffset: start,
            endCharOffset: end,
          ),
        );
      } else if (node is XmlElement) {
        final elTag = node.name.local.toLowerCase();
        final elCss = cssParser.resolveElementStyle(node, inherited: currentCss);
        if (elCss.displayNone == true) return;

        final id = node.getAttribute('id');
        if (id != null && id.isNotEmpty) {
          anchorBlockIndexById.putIfAbsent(id, () => blocks.length);
        }

        if (elTag == 'br') {
          final start = charCursor;
          charCursor += 1;
          blockText.write('\n');
          runs.add(
            EpubInlineRun(
              text: '\n',
              css: elCss,
              domPath: currentPath,
              startCharOffset: start,
              endCharOffset: start + 1,
            ),
          );
          return;
        }

        if (elTag == 'img') {
          final src = node.getAttribute('src');
          if (src != null && src.isNotEmpty) {
            final resolved = EpubBlockParser._resolvePath(archivePath, src);
            // Placeholder char U+FFFC keeps character offsets aligned
            final start = charCursor;
            charCursor += 1;
            blockText.write('\uFFFC');
            imageMeta.add((
              archivePath: resolved,
              svgMarkup: null,
              altText: node.getAttribute('alt'),
              width: _parseNumericLength(node.getAttribute('width')),
              height: _parseNumericLength(node.getAttribute('height')),
              domPath: currentPath,
            ));
            runs.add(
              EpubInlineRun(
                text: '\uFFFC',
                css: elCss,
                inlineImageArchivePath: resolved,
                domPath: currentPath,
                startCharOffset: start,
                endCharOffset: start + 1,
              ),
            );
          }
          return;
        }

        if (elTag == 'svg') {
          final dims = _extractSvgDimensions(node);
          final href = _extractSvgImageHref(node);
          final resolved =
              href != null ? EpubBlockParser._resolvePath(archivePath, href) : null;
          final start = charCursor;
          charCursor += 1;
          blockText.write('\uFFFC');
          imageMeta.add((
            archivePath: resolved,
            svgMarkup: resolved == null ? node.toXmlString() : null,
            altText: null,
            width: dims.width,
            height: dims.height,
            domPath: currentPath,
          ));
          if (resolved != null) {
            runs.add(
              EpubInlineRun(
                text: '\uFFFC',
                css: elCss,
                inlineImageArchivePath: resolved,
                domPath: currentPath,
                startCharOffset: start,
                endCharOffset: start + 1,
              ),
            );
          }
          return;
        }

        var nextHref = linkHref;
        var nextKind = linkKind;
        if (elTag == 'a') {
          final rawHref = node.getAttribute('href');
          if (rawHref != null && rawHref.isNotEmpty) {
            nextHref = rawHref;
            nextKind = _classifyLink(node, rawHref, elCss);
          }
        }

        var elemIdx = 0;
        for (final child in node.children) {
          if (child is XmlElement) {
            elemIdx++;
            collect(
              child,
              currentCss: elCss,
              currentPath: [...currentPath, elemIdx * 2],
              linkHref: nextHref,
              linkKind: nextKind,
            );
          } else {
            collect(
              child,
              currentCss: elCss,
              currentPath: currentPath,
              linkHref: nextHref,
              linkKind: nextKind,
            );
          }
        }
      }
    }

    var childElemIdx = 0;
    for (final n in nodes) {
      if (n is XmlElement) {
        childElemIdx++;
        collect(
          n,
          currentCss: css,
          currentPath: [...domPath, childElemIdx * 2],
        );
      } else {
        collect(n, currentCss: css, currentPath: domPath);
      }
    }

    final hasProseText = runs.any(
      (r) => r.inlineImageArchivePath == null && r.text.trim().isNotEmpty,
    );

    if (!hasProseText && imageMeta.isNotEmpty) {
      charCursor = blockStart;
      for (final img in imageMeta) {
        blocks.add(
          EpubImageBlock(
            id: 'ch${spineIndex}_b${_blockCounter++}',
            domPath: img.domPath,
            startCharOffset: charCursor,
            endCharOffset: charCursor,
            archivePath: img.archivePath,
            svgMarkup: img.svgMarkup,
            altText: img.altText,
            intrinsicWidth: img.width,
            intrinsicHeight: img.height,
          ),
        );
      }
      return;
    }

    final plain = blockText.toString().trimRight();
    if (plain.isEmpty && runs.every((r) => r.inlineImageArchivePath == null)) {
      charCursor = blockStart;
      return;
    }

    final headingLevel =
        tag.length == 2 && tag.startsWith('h') ? (int.tryParse(tag[1]) ?? 0) : 0;

    blocks.add(
      EpubTextBlock(
        id: 'ch${spineIndex}_b${_blockCounter++}',
        domPath: domPath,
        startCharOffset: blockStart,
        endCharOffset: charCursor,
        tag: tag,
        runs: runs,
        css: css,
        headingLevel: headingLevel,
        isBlockquote: tag == 'blockquote',
        isCodeBlock: tag == 'pre',
        plainText: plain,
      ),
    );

    if (plainTextBuffer.isNotEmpty) {
      plainTextBuffer.write('\n\n');
    }
    plainTextBuffer.write(plain);
  }

  EpubLinkKind _classifyLink(
    XmlElement aElement,
    String href,
    CssStyleRule css,
  ) {
    final lower = href.toLowerCase();
    if (lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('mailto:')) {
      return EpubLinkKind.externalUrl;
    }

    final epubType =
        (aElement.getAttribute('epub:type') ?? aElement.getAttribute('type') ?? '')
            .toLowerCase();
    final role = (aElement.getAttribute('role') ?? '').toLowerCase();
    final cls = (aElement.getAttribute('class') ?? '').toLowerCase();
    final fragment = href.contains('#') ? href.split('#').last : '';

    if (epubType.contains('noteref') ||
        role == 'doc-noteref' ||
        cls.contains('noteref') ||
        cls.contains('footnote') ||
        css.isSuperscript == true ||
        (fragment.isNotEmpty && footnotesById.containsKey(fragment))) {
      return EpubLinkKind.footnote;
    }

    return EpubLinkKind.internal;
  }

  void _emitTableBlock(
    XmlElement tableEl, {
    required List<int> domPath,
    required CssStyleRule css,
  }) {
    final rows = <EpubTableRow>[];
    var maxCols = 1;
    final start = charCursor;

    for (final tr in tableEl.findAllElements('tr')) {
      final cells = <EpubTableCell>[];
      var isHeaderRow = false;
      for (final cellEl in tr.children.whereType<XmlElement>()) {
        final cellTag = cellEl.name.local.toLowerCase();
        if (cellTag != 'td' && cellTag != 'th') continue;
        final isHeader = cellTag == 'th';
        if (isHeader) isHeaderRow = true;
        final colSpan = int.tryParse(cellEl.getAttribute('colspan') ?? '') ?? 1;
        final text = EpubBlockParser._normalizeSpace(
          EpubBlockParser._decodeEntities(cellEl.innerText),
        );
        final cStart = charCursor;
        charCursor += text.length;
        cells.add(
          EpubTableCell(
            runs: [
              EpubInlineRun(
                text: text,
                css: isHeader
                    ? css.merge(const CssStyleRule(fontWeight: FontWeight.bold))
                    : css,
                startCharOffset: cStart,
                endCharOffset: charCursor,
              ),
            ],
            plainText: text,
            isHeader: isHeader,
            colSpan: colSpan,
          ),
        );
      }
      if (cells.isNotEmpty) {
        final totalRowCols = cells.fold<int>(0, (s, c) => s + c.colSpan);
        if (totalRowCols > maxCols) maxCols = totalRowCols;
        rows.add(EpubTableRow(cells: cells, isHeaderRow: isHeaderRow));
      }
    }

    if (rows.isEmpty) return;

    blocks.add(
      EpubTableBlock(
        id: 'ch${spineIndex}_b${_blockCounter++}',
        domPath: domPath,
        startCharOffset: start,
        endCharOffset: charCursor,
        rows: rows,
        columnCount: maxCols,
      ),
    );
  }

  void _emitListBlock(
    XmlElement listEl, {
    required bool ordered,
    required List<int> domPath,
    required CssStyleRule css,
  }) {
    final items = <EpubListItem>[];
    final start = charCursor;

    void walkList(XmlElement el, bool isOrdered, int depth) {
      var counter = 1;
      for (final li in el.findElements('li')) {
        final marker = isOrdered ? '${counter++}.' : '•';
        final textParts = <String>[];
        for (final child in li.children) {
          if (child is XmlElement) {
            final t = child.name.local.toLowerCase();
            if (t == 'ul' || t == 'ol') continue;
            textParts.add(child.innerText);
          } else if (child is XmlText || child is XmlCDATA) {
            textParts.add(child.value ?? '');
          }
        }
        final text = EpubBlockParser._normalizeSpace(
          EpubBlockParser._decodeEntities(textParts.join(' ')),
        );
        if (text.isNotEmpty) {
          final cStart = charCursor;
          charCursor += text.length;
          items.add(
            EpubListItem(
              marker: marker,
              runs: [
                EpubInlineRun(
                  text: text,
                  css: css,
                  startCharOffset: cStart,
                  endCharOffset: charCursor,
                ),
              ],
              depth: depth,
              plainText: text,
            ),
          );
          if (plainTextBuffer.isNotEmpty) plainTextBuffer.write('\n');
          plainTextBuffer.write('$marker $text');
        }
        for (final nested in li.children.whereType<XmlElement>()) {
          final t = nested.name.local.toLowerCase();
          if (t == 'ul' || t == 'ol') {
            walkList(nested, t == 'ol', depth + 1);
          }
        }
      }
    }

    walkList(listEl, ordered, 0);
    if (items.isEmpty) return;

    blocks.add(
      EpubListBlock(
        id: 'ch${spineIndex}_b${_blockCounter++}',
        domPath: domPath,
        startCharOffset: start,
        endCharOffset: charCursor,
        ordered: ordered,
        items: items,
      ),
    );
  }
}
