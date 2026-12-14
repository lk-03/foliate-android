import '../models/models.dart';
import 'storage_service.dart';

/// Canonical local-first reading progress record with structured anchors
/// (`chapterIndex`, `charOffset`, `percentage`) alongside optional `epubcfi(...)`.
class BookProgressRecord {
  final String bookHash;
  final String? cfi;
  final int? chapterIndex;
  final int? charOffset;
  final double percentage;
  final int updatedAt;

  const BookProgressRecord({
    required this.bookHash,
    this.cfi,
    this.chapterIndex,
    this.charOffset,
    this.percentage = 0.0,
    required this.updatedAt,
  });

  /// Imports a legacy progress row (e.g. synced from Supabase `reading_progress`)
  /// into a local [BookProgressRecord], resolving `epubcfi(...)` into structured
  /// `(chapterIndex, charOffset)` when numeric offsets are missing.
  factory BookProgressRecord.fromSupabaseMap(Map<String, dynamic> map) {
    final bookHash = (map['book_hash'] ?? map['bookHash'] ?? '') as String;
    final rawCfi = (map['cfi'] ?? map['last_cfi'] ?? map['location']) as String?;
    final hint = parseAnchorHint(rawCfi);
    final rawChap = map['chapter_index'] ?? map['chapterIndex'];
    final rawOff = map['char_offset'] ?? map['charOffset'];
    final rawPct = map['percentage'] ?? map['progress'];
    final rawUpdated = map['updated_at'] ?? map['updatedAt'];
    int updatedMs;
    if (rawUpdated is num) {
      updatedMs = rawUpdated.toInt();
    } else if (rawUpdated is String) {
      updatedMs = DateTime.tryParse(rawUpdated)?.millisecondsSinceEpoch ??
          DateTime.now().millisecondsSinceEpoch;
    } else {
      updatedMs = DateTime.now().millisecondsSinceEpoch;
    }

    return BookProgressRecord(
      bookHash: bookHash,
      cfi: rawCfi,
      chapterIndex: (rawChap as num?)?.toInt() ?? hint.chapterIndex,
      charOffset: (rawOff as num?)?.toInt() ?? hint.charOffset,
      percentage: (rawPct as num?)?.toDouble() ?? 0.0,
      updatedAt: updatedMs,
    );
  }

  /// Resolves a legacy or cross-engine anchor into structured coordinates when
  /// [chapterIndex] or [charOffset] are absent.
  static ({int? chapterIndex, int? charOffset, String? spineRef}) parseAnchorHint(
    String? rawCfi,
  ) {
    if (rawCfi == null || rawCfi.trim().isEmpty) {
      return (chapterIndex: null, charOffset: null, spineRef: null);
    }
    final trimmed = rawCfi.trim();
    if (trimmed.startsWith('epubcfi(')) {
      var inner = trimmed.substring(8, trimmed.endsWith(')') ? trimmed.length - 1 : trimmed.length);
      if (inner.contains(',')) {
        final parts = inner.split(',');
        inner = '${parts[0]}${parts.length > 1 ? parts[1] : ''}';
      }
      final bangIdx = inner.indexOf('!');
      final spinePart = bangIdx >= 0 ? inner.substring(0, bangIdx) : inner;
      final localPart = bangIdx >= 0 ? inner.substring(bangIdx + 1) : '';

      int? chapIdx;
      String? spineRef;
      final spineSteps =
          RegExp(r'/(\d+)(?:\[([^\]]+)\])?').allMatches(spinePart).toList();
      if (spineSteps.isNotEmpty) {
        final last = spineSteps.last;
        final step = int.tryParse(last.group(1)!);
        if (step != null && step >= 2) {
          chapIdx = (step ~/ 2) - 1;
        }
        final idAssert = last.group(2);
        if (idAssert != null && idAssert.isNotEmpty && !idAssert.startsWith(';')) {
          spineRef = idAssert.split(';').first;
        }
      }

      final offsetMatch = RegExp(r':(\d+)').firstMatch(localPart);
      final charOff =
          offsetMatch != null ? int.tryParse(offsetMatch.group(1)!) : null;
      return (chapterIndex: chapIdx, charOffset: charOff, spineRef: spineRef);
    }

    // Legacy fallback spine idref or href (e.g., "chapter_01" or "ch1.xhtml#p2")
    return (chapterIndex: null, charOffset: null, spineRef: trimmed);
  }
}

/// Persistence seam for reading progress, highlights, bookmarks, and settings.
///
/// Allows future remote sync adapters (e.g., cloud sync using `updatedAt`)
/// without modifying [ReaderEngine] or [ReaderScreen].
abstract class BookProgressRepository {
  Future<BookProgressRecord?> getProgress(String bookHash);
  Future<void> saveProgress(BookProgressRecord record);

  Future<ReaderSettings> getBookSettings(String bookHash);
  Future<void> saveBookSettings(String bookHash, ReaderSettings settings);
  Future<ReaderSettings> resetBookSettingsToDefault(String bookHash) async =>
      const ReaderSettings();

  Future<List<Annotation>> getAnnotations(String bookHash);
  Future<void> saveAnnotation(Annotation annotation);
  Future<void> deleteAnnotation(String bookHash, String cfi);

  Future<List<Bookmark>> getBookmarks(String bookHash);
  Future<void> saveBookmark(Bookmark bookmark);
  Future<void> deleteBookmark(String bookHash, String cfi);
  Future<bool> isBookmarked(String bookHash, String cfi);
}

/// Local-first [BookProgressRepository] adapter backed by [StorageService] / SharedPreferences.
class SharedPreferencesBookProgressRepository implements BookProgressRepository {
  final StorageService _storage;

  SharedPreferencesBookProgressRepository({StorageService? storage})
      : _storage = storage ?? StorageService.instance;

  @override
  Future<BookProgressRecord?> getProgress(String bookHash) async {
    final books = await _storage.getBooks();
    final idx = books.indexWhere((b) => b.hash == bookHash);
    if (idx < 0) return null;
    final book = books[idx];

    final parsed = BookProgressRecord.parseAnchorHint(book.cfi);
    return BookProgressRecord(
      bookHash: book.hash,
      cfi: book.cfi,
      chapterIndex: book.chapterIndex ?? parsed.chapterIndex,
      charOffset: book.charOffset ?? parsed.charOffset,
      percentage: book.percentage,
      updatedAt: book.updatedAt ?? book.lastReadAt ?? book.addedAt,
    );
  }

  @override
  Future<void> saveProgress(BookProgressRecord record) async {
    await _storage.updateBookProgress(
      record.bookHash,
      percentage: record.percentage,
      cfi: record.cfi ?? '',
      chapterIndex: record.chapterIndex,
      charOffset: record.charOffset,
      updatedAt: record.updatedAt,
    );
  }

  @override
  Future<ReaderSettings> getBookSettings(String bookHash) =>
      _storage.getBookSettings(bookHash);

  @override
  Future<void> saveBookSettings(String bookHash, ReaderSettings settings) =>
      _storage.saveBookSettings(bookHash, settings);

  @override
  Future<ReaderSettings> resetBookSettingsToDefault(String bookHash) =>
      _storage.resetBookSettingsToDefault(bookHash);

  @override
  Future<List<Annotation>> getAnnotations(String bookHash) async {
    final raw = await _storage.getAnnotations(bookHash);
    return raw.map((a) {
      if (a.chapterIndex != null) return a;
      final hint = BookProgressRecord.parseAnchorHint(a.cfi);
      return a.copyWith(
        chapterIndex: hint.chapterIndex,
        charOffset: a.charOffset ?? hint.charOffset,
        updatedAt: a.updatedAt ?? a.createdAt,
      );
    }).toList();
  }

  @override
  Future<void> saveAnnotation(Annotation annotation) {
    final now = annotation.updatedAt ?? DateTime.now().millisecondsSinceEpoch;
    final hint = BookProgressRecord.parseAnchorHint(annotation.cfi);
    return _storage.saveAnnotation(
      annotation.copyWith(
        chapterIndex: annotation.chapterIndex ?? hint.chapterIndex,
        charOffset: annotation.charOffset ?? hint.charOffset,
        updatedAt: now,
      ),
    );
  }

  @override
  Future<void> deleteAnnotation(String bookHash, String cfi) =>
      _storage.deleteAnnotation(bookHash, cfi);

  @override
  Future<List<Bookmark>> getBookmarks(String bookHash) async {
    final raw = await _storage.getBookmarks(bookHash);
    return raw.map((b) {
      if (b.chapterIndex != null) return b;
      final hint = BookProgressRecord.parseAnchorHint(b.cfi);
      return b.copyWith(
        chapterIndex: hint.chapterIndex,
        charOffset: b.charOffset ?? hint.charOffset,
        updatedAt: b.updatedAt ?? b.createdAt,
      );
    }).toList();
  }

  @override
  Future<void> saveBookmark(Bookmark bookmark) {
    final now = bookmark.updatedAt ?? DateTime.now().millisecondsSinceEpoch;
    final hint = BookProgressRecord.parseAnchorHint(bookmark.cfi);
    return _storage.saveBookmark(
      bookmark.copyWith(
        chapterIndex: bookmark.chapterIndex ?? hint.chapterIndex,
        charOffset: bookmark.charOffset ?? hint.charOffset,
        updatedAt: now,
      ),
    );
  }

  @override
  Future<void> deleteBookmark(String bookHash, String cfi) =>
      _storage.deleteBookmark(bookHash, cfi);

  @override
  Future<bool> isBookmarked(String bookHash, String cfi) =>
      _storage.isBookmarked(bookHash, cfi);
}
