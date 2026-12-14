import 'dart:convert';

/// Represents a content-addressed book in the Foliate library.
/// The canonical identifier is the SHA-256 hash of the EPUB file's bytes.
class Book {
  final String hash;
  final String title;
  final String author;
  final String? coverUri;
  final String? filePath;
  final String? cfi;
  final int? chapterIndex;
  final int? charOffset;
  final double percentage;
  final int addedAt;
  final int? lastReadAt;
  final int? updatedAt;
  final int totalReadingTimeMs;
  final bool isFavorite;
  final bool isPinned;
  final int? fileSize;
  final String? description;
  final String? publisher;
  final String? language;
  final String? publishedDate;
  final List<String> subjects;

  const Book({
    required this.hash,
    required this.title,
    this.author = 'Unknown Author',
    this.coverUri,
    this.filePath,
    this.cfi,
    this.chapterIndex,
    this.charOffset,
    this.percentage = 0.0,
    required this.addedAt,
    this.lastReadAt,
    this.updatedAt,
    this.totalReadingTimeMs = 0,
    this.isFavorite = false,
    this.isPinned = false,
    this.fileSize,
    this.description,
    this.publisher,
    this.language,
    this.publishedDate,
    this.subjects = const [],
  });

  /// Formatted integer percentage between 0 and 100
  int get displayPercentage {
    if (percentage <= 1.0 && percentage > 0.0) {
      return (percentage * 100).round().clamp(0, 100);
    }
    return percentage.round().clamp(0, 100);
  }

  /// Progress fraction strictly between 0.0 and 1.0 (for progress bars and indicators)
  double get progressFraction {
    if (percentage > 1.0) {
      return (percentage / 100.0).clamp(0.0, 1.0);
    }
    return percentage.clamp(0.0, 1.0);
  }

  Book copyWith({
    String? hash,
    String? title,
    String? author,
    String? coverUri,
    String? filePath,
    String? cfi,
    int? chapterIndex,
    int? charOffset,
    double? percentage,
    int? addedAt,
    int? lastReadAt,
    int? updatedAt,
    int? totalReadingTimeMs,
    bool? isFavorite,
    bool? isPinned,
    int? fileSize,
    String? description,
    String? publisher,
    String? language,
    String? publishedDate,
    List<String>? subjects,
  }) {
    return Book(
      hash: hash ?? this.hash,
      title: title ?? this.title,
      author: author ?? this.author,
      coverUri: coverUri ?? this.coverUri,
      filePath: filePath ?? this.filePath,
      cfi: cfi ?? this.cfi,
      chapterIndex: chapterIndex ?? this.chapterIndex,
      charOffset: charOffset ?? this.charOffset,
      percentage: percentage ?? this.percentage,
      addedAt: addedAt ?? this.addedAt,
      lastReadAt: lastReadAt ?? this.lastReadAt,
      updatedAt: updatedAt ?? this.updatedAt,
      totalReadingTimeMs: totalReadingTimeMs ?? this.totalReadingTimeMs,
      isFavorite: isFavorite ?? this.isFavorite,
      isPinned: isPinned ?? this.isPinned,
      fileSize: fileSize ?? this.fileSize,
      description: description ?? this.description,
      publisher: publisher ?? this.publisher,
      language: language ?? this.language,
      publishedDate: publishedDate ?? this.publishedDate,
      subjects: subjects ?? this.subjects,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'hash': hash,
      'title': title,
      'author': author,
      'coverUri': coverUri,
      'filePath': filePath,
      'cfi': cfi,
      'chapterIndex': chapterIndex,
      'charOffset': charOffset,
      'percentage': percentage,
      'addedAt': addedAt,
      'lastReadAt': lastReadAt,
      'updatedAt': updatedAt,
      'totalReadingTimeMs': totalReadingTimeMs,
      'isFavorite': isFavorite,
      'isPinned': isPinned,
      'fileSize': fileSize,
      if (description != null) 'description': description,
      if (publisher != null) 'publisher': publisher,
      if (language != null) 'language': language,
      if (publishedDate != null) 'publishedDate': publishedDate,
      if (subjects.isNotEmpty) 'subjects': subjects,
    };
  }

  factory Book.fromMap(Map<String, dynamic> map) {
    return Book(
      hash: map['hash'] as String? ?? '',
      title: map['title'] as String? ?? 'Untitled',
      author: map['author'] as String? ?? 'Unknown Author',
      coverUri: map['coverUri'] as String?,
      filePath: map['filePath'] as String?,
      cfi: map['cfi'] as String?,
      chapterIndex: (map['chapterIndex'] as num?)?.toInt(),
      charOffset: (map['charOffset'] as num?)?.toInt(),
      percentage: (map['percentage'] as num?)?.toDouble() ?? 0.0,
      addedAt: (map['addedAt'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
      lastReadAt: (map['lastReadAt'] as num?)?.toInt(),
      updatedAt: (map['updatedAt'] as num?)?.toInt(),
      totalReadingTimeMs: (map['totalReadingTimeMs'] as num?)?.toInt() ?? 0,
      isFavorite: map['isFavorite'] as bool? ?? false,
      isPinned: map['isPinned'] as bool? ?? false,
      fileSize: (map['fileSize'] as num?)?.toInt(),
      description: map['description'] as String?,
      publisher: map['publisher'] as String?,
      language: map['language'] as String?,
      publishedDate: map['publishedDate'] as String?,
      subjects: (map['subjects'] as List?)
              ?.whereType<String>()
              .where((s) => s.trim().isNotEmpty)
              .toList() ??
          const [],
    );
  }

  String toJson() => json.encode(toMap());

  factory Book.fromJson(String source) => Book.fromMap(json.decode(source) as Map<String, dynamic>);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Book && other.hash == hash;
  }

  @override
  int get hashCode => hash.hashCode;

  @override
  String toString() => 'Book(hash: $hash, title: $title, author: $author, percentage: $percentage%)';
}
