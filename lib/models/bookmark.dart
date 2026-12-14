import 'dart:convert';

/// Represents a saved user bookmark in an EPUB.
class Bookmark {
  final String id;
  final String bookHash;
  final String cfi;
  final int? chapterIndex;
  final int? charOffset;
  final String? chapterTitle;
  final double percentage;
  final int? pageNumber;
  final int createdAt;
  final int? updatedAt;

  const Bookmark({
    required this.id,
    required this.bookHash,
    required this.cfi,
    this.chapterIndex,
    this.charOffset,
    this.chapterTitle,
    this.percentage = 0.0,
    this.pageNumber,
    required this.createdAt,
    this.updatedAt,
  });

  Bookmark copyWith({
    String? id,
    String? bookHash,
    String? cfi,
    int? chapterIndex,
    int? charOffset,
    String? chapterTitle,
    double? percentage,
    int? pageNumber,
    int? createdAt,
    int? updatedAt,
  }) {
    return Bookmark(
      id: id ?? this.id,
      bookHash: bookHash ?? this.bookHash,
      cfi: cfi ?? this.cfi,
      chapterIndex: chapterIndex ?? this.chapterIndex,
      charOffset: charOffset ?? this.charOffset,
      chapterTitle: chapterTitle ?? this.chapterTitle,
      percentage: percentage ?? this.percentage,
      pageNumber: pageNumber ?? this.pageNumber,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'bookHash': bookHash,
      'cfi': cfi,
      'chapterIndex': chapterIndex,
      'charOffset': charOffset,
      'chapterTitle': chapterTitle,
      'percentage': percentage,
      'pageNumber': pageNumber,
      'createdAt': createdAt,
      'updatedAt': updatedAt,
    };
  }

  factory Bookmark.fromMap(Map<String, dynamic> map) {
    return Bookmark(
      id: map['id'] as String,
      bookHash: map['bookHash'] as String,
      cfi: map['cfi'] as String,
      chapterIndex: (map['chapterIndex'] as num?)?.toInt(),
      charOffset: (map['charOffset'] as num?)?.toInt(),
      chapterTitle: map['chapterTitle'] as String?,
      percentage: (map['percentage'] as num?)?.toDouble() ?? 0.0,
      pageNumber: (map['pageNumber'] as num?)?.toInt(),
      createdAt: (map['createdAt'] as num).toInt(),
      updatedAt: (map['updatedAt'] as num?)?.toInt(),
    );
  }

  String toJson() => json.encode(toMap());

  factory Bookmark.fromJson(String source) =>
      Bookmark.fromMap(json.decode(source) as Map<String, dynamic>);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Bookmark && other.id == id;
  }

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() =>
      'Bookmark(id: $id, bookHash: $bookHash, cfi: $cfi, chapter: $chapterTitle, pct: $percentage%)';
}
