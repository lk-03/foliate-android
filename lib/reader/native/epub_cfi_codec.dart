import 'epub_block_parser.dart';

/// Parsed components of an EPUB Canonical Fragment Identifier (`epubcfi(...)`).
class ParsedEpubCfi {
  final int? spineIndex;
  final String? spineIdAssertion;
  final List<int> domPath;
  final List<String> elementIds;
  final int? charOffset;

  const ParsedEpubCfi({
    this.spineIndex,
    this.spineIdAssertion,
    this.domPath = const [],
    this.elementIds = const [],
    this.charOffset,
  });
}

/// Encodes and decodes standard EPUB CFI anchors (`epubcfi(/6/<spineStep>!/4/...:<offset>)`)
/// with resilient fallback to structured `(chapterIndex, charOffset)` and quote matching.
class EpubCfiCodec {
  /// Encodes a position in [spineIndex] along [domPath] and UTF-16 [charOffset].
  static String encode({
    required int spineIndex,
    List<int> domPath = const [4],
    int? charOffset,
  }) {
    final spineStep = (spineIndex + 1) * 2;
    final pathStr = domPath.isEmpty
        ? '/4'
        : domPath.map((step) => '/$step').join();
    final offsetSuffix = charOffset != null && charOffset >= 0 ? ':$charOffset' : '';
    return 'epubcfi(/6/$spineStep!$pathStr$offsetSuffix)';
  }

  /// Parses an `epubcfi(...)` string into spine index, ID assertions, DOM steps,
  /// and character offset. Supports range CFIs, `[id]` assertions, odd text-node
  /// steps, and `@`/`~` spatial/temporal suffixes from `foliate-js`.
  static ParsedEpubCfi? decode(String? rawCfi) {
    if (rawCfi == null) return null;
    final trimmed = rawCfi.trim();
    final match = RegExp(r'^epubcfi\((.*)\)$').firstMatch(trimmed);
    if (match == null) return null;

    var inner = match.group(1) ?? '';
    // If range CFI (`parent,start,end`), collapse to start anchor
    if (inner.contains(',')) {
      final parts = inner.split(',');
      inner = '${parts[0]}${parts.length > 1 ? parts[1] : ''}';
    }

    final bangIdx = inner.indexOf('!');
    final spinePart = bangIdx >= 0 ? inner.substring(0, bangIdx) : inner;
    final localPart = bangIdx >= 0 ? inner.substring(bangIdx + 1) : '';

    int? spineIndex;
    String? spineIdAssertion;
    final spineStepMatches =
        RegExp(r'/(\d+)(?:\[([^\]]+)\])?').allMatches(spinePart).toList();
    if (spineStepMatches.isNotEmpty) {
      final last = spineStepMatches.last;
      final lastStep = int.tryParse(last.group(1)!);
      if (lastStep != null && lastStep >= 2) {
        spineIndex = (lastStep ~/ 2) - 1;
      }
      final rawAssert = last.group(2);
      if (rawAssert != null && !rawAssert.startsWith(';')) {
        spineIdAssertion = rawAssert.split(';').first;
      }
    }

    int? charOffset;
    final offsetMatch = RegExp(r':(\d+)').firstMatch(localPart);
    if (offsetMatch != null) {
      charOffset = int.tryParse(offsetMatch.group(1)!);
    }

    final pathOnly = localPart.split(':').first.split('@').first;
    final domPath = <int>[];
    final elementIds = <String>[];
    for (final m in RegExp(r'/(\d+)(?:\[([^\]]+)\])?').allMatches(pathOnly)) {
      final step = int.tryParse(m.group(1)!);
      if (step != null) domPath.add(step);
      final idAssert = m.group(2);
      if (idAssert != null && idAssert.isNotEmpty && !idAssert.startsWith(';')) {
        elementIds.add(idAssert.split(';').first);
      }
    }

    return ParsedEpubCfi(
      spineIndex: spineIndex,
      spineIdAssertion: spineIdAssertion,
      domPath: domPath,
      elementIds: elementIds,
      charOffset: charOffset,
    );
  }

  /// Resolves a block index and global chapter character offset inside [chapter]:
  /// 1) ID assertions from CFI (`/4/2[id]`) against `anchorBlockIndexById`,
  /// 2) Exact or prefix DOM element path match (converting local DOM `:offset`
  ///    into chapter-global `block.startCharOffset + localOffset` when needed),
  /// 3) Explicit `charOffset` when inside chapter bounds,
  /// 4) Quote-text context matching (`quotePrefix + quoteText + quoteSuffix`).
  static ({int blockIndex, int charOffset}) resolveInChapter({
    required EpubParsedChapter chapter,
    String? cfi,
    int? charOffset,
    String? quoteText,
    String? quotePrefix,
    String? quoteSuffix,
  }) {
    if (chapter.blocks.isEmpty) return (blockIndex: 0, charOffset: 0);

    final parsed = decode(cfi);
    final rawCfiOffset = parsed?.charOffset;

    // 1. Direct ID assertion match (common in foliate-js & Supabase CFIs)
    if (parsed != null && parsed.elementIds.isNotEmpty) {
      for (final id in parsed.elementIds.reversed) {
        final mappedIdx = chapter.anchorBlockIndexById[id];
        if (mappedIdx != null && mappedIdx < chapter.blocks.length) {
          final blk = chapter.blocks[mappedIdx];
          final resolved = _mapCfiOffsetToBlock(blk, rawCfiOffset, charOffset);
          return (blockIndex: mappedIdx, charOffset: resolved);
        }
      }
    }

    // 2. Explicit structured global charOffset if already stored cleanly
    if (charOffset != null && charOffset >= 0) {
      for (var i = 0; i < chapter.blocks.length; i++) {
        final b = chapter.blocks[i];
        if (charOffset >= b.startCharOffset && charOffset <= b.endCharOffset) {
          return (blockIndex: i, charOffset: charOffset);
        }
      }
    }

    // 3. Exact or prefix DOM element path match (ignoring odd text-node terminal steps)
    if (parsed != null && parsed.domPath.isNotEmpty) {
      final elementSteps = parsed.domPath.where((s) => s.isEven).toList();
      final querySteps = elementSteps.isNotEmpty ? elementSteps : parsed.domPath;
      var bestIdx = -1;
      var bestOverlap = 0;
      for (var i = 0; i < chapter.blocks.length; i++) {
        final bPath = chapter.blocks[i].domPath;
        final overlap = _sharedPrefixLength(bPath, querySteps);
        if (overlap > bestOverlap) {
          bestOverlap = overlap;
          bestIdx = i;
        }
      }
      if (bestIdx >= 0 && bestOverlap >= 2) {
        final blk = chapter.blocks[bestIdx];
        final resolved = _mapCfiOffsetToBlock(blk, rawCfiOffset, charOffset);
        return (blockIndex: bestIdx, charOffset: resolved);
      }
    }

    // 4. Raw CFI offset inside chapter bounds when DOM paths diverge
    if (rawCfiOffset != null && rawCfiOffset >= 0) {
      for (var i = 0; i < chapter.blocks.length; i++) {
        final b = chapter.blocks[i];
        if (rawCfiOffset >= b.startCharOffset && rawCfiOffset <= b.endCharOffset) {
          return (blockIndex: i, charOffset: rawCfiOffset);
        }
      }
    }

    // 5. Fallback quote matching
    if (quoteText != null && quoteText.trim().isNotEmpty) {
      final needle = quoteText.trim();
      final candidate = '${quotePrefix ?? ''}$needle${quoteSuffix ?? ''}'.trim();
      for (var i = 0; i < chapter.blocks.length; i++) {
        final block = chapter.blocks[i];
        if (block is EpubTextBlock) {
          var matchIdx = block.plainText.indexOf(candidate);
          if (matchIdx >= 0) {
            matchIdx += (quotePrefix?.length ?? 0);
          } else {
            matchIdx = block.plainText.indexOf(needle);
          }
          if (matchIdx >= 0) {
            return (
              blockIndex: i,
              charOffset: block.startCharOffset + matchIdx,
            );
          }
        }
      }
    }

    return (blockIndex: 0, charOffset: 0);
  }

  static int _mapCfiOffsetToBlock(
    EpubBlock blk,
    int? cfiOffset,
    int? explicitOffset,
  ) {
    if (explicitOffset != null &&
        explicitOffset >= blk.startCharOffset &&
        explicitOffset <= blk.endCharOffset) {
      return explicitOffset;
    }
    if (cfiOffset == null || cfiOffset < 0) {
      return blk.startCharOffset;
    }
    // Native CFIs store chapter-global offsets inside [blk.start, blk.end];
    // foliate-js / standard WebView CFIs store DOM-node-local offsets (e.g. :42).
    if (cfiOffset >= blk.startCharOffset && cfiOffset <= blk.endCharOffset) {
      return cfiOffset;
    }
    final blkLen = (blk.endCharOffset - blk.startCharOffset).clamp(0, 1 << 20);
    return blk.startCharOffset + cfiOffset.clamp(0, blkLen);
  }

  static int _sharedPrefixLength(List<int> a, List<int> b) {
    final len = a.length < b.length ? a.length : b.length;
    var count = 0;
    for (var i = 0; i < len; i++) {
      if (a[i] != b[i]) break;
      count++;
    }
    return count;
  }
}
