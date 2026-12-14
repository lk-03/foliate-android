import 'dart:convert';

/// Represents a character-accurate text highlight or note in an EPUB.
class Annotation {
  final String id;
  final String bookHash;
  final String cfi;
  final int? chapterIndex;
  final int? charOffset;
  final String text;
  final String? quotePrefix;
  final String? quoteSuffix;
  final String? note;
  final String color;
  final int createdAt;
  final int? updatedAt;

  // Predefined Foliate/Adwaita highlight colors
  static const String colorYellow = '#FFE066';
  static const String colorGreen = '#8CE99A';
  static const String colorBlue = '#74C0FC';
  static const String colorPink = '#FF8787';

  static const List<String> defaultColors = [
    colorYellow,
    colorGreen,
    colorBlue,
    colorPink,
  ];

  const Annotation({
    required this.id,
    required this.bookHash,
    required this.cfi,
    this.chapterIndex,
    this.charOffset,
    required this.text,
    this.quotePrefix,
    this.quoteSuffix,
    this.note,
    this.color = colorYellow,
    required this.createdAt,
    this.updatedAt,
  });

  Annotation copyWith({
    String? id,
    String? bookHash,
    String? cfi,
    int? chapterIndex,
    int? charOffset,
    String? text,
    String? quotePrefix,
    String? quoteSuffix,
    String? note,
    String? color,
    int? createdAt,
    int? updatedAt,
  }) {
    return Annotation(
      id: id ?? this.id,
      bookHash: bookHash ?? this.bookHash,
      cfi: cfi ?? this.cfi,
      chapterIndex: chapterIndex ?? this.chapterIndex,
      charOffset: charOffset ?? this.charOffset,
      text: text ?? this.text,
      quotePrefix: quotePrefix ?? this.quotePrefix,
      quoteSuffix: quoteSuffix ?? this.quoteSuffix,
      note: note ?? this.note,
      color: color ?? this.color,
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
      'text': text,
      'quotePrefix': quotePrefix,
      'quoteSuffix': quoteSuffix,
      'note': note,
      'color': color,
      'createdAt': createdAt,
      'updatedAt': updatedAt,
    };
  }

  factory Annotation.fromMap(Map<String, dynamic> map) {
    return Annotation(
      id: map['id'] as String,
      bookHash: map['bookHash'] as String,
      cfi: map['cfi'] as String,
      chapterIndex: (map['chapterIndex'] as num?)?.toInt(),
      charOffset: (map['charOffset'] as num?)?.toInt(),
      text: map['text'] as String,
      quotePrefix: map['quotePrefix'] as String?,
      quoteSuffix: map['quoteSuffix'] as String?,
      note: map['note'] as String?,
      color: map['color'] as String? ?? colorYellow,
      createdAt: (map['createdAt'] as num).toInt(),
      updatedAt: (map['updatedAt'] as num?)?.toInt(),
    );
  }

  String toJson() => json.encode(toMap());

  factory Annotation.fromJson(String source) =>
      Annotation.fromMap(json.decode(source) as Map<String, dynamic>);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Annotation && other.id == id;
  }

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'Annotation(id: $id, bookHash: $bookHash, cfi: $cfi, text: $text)';
}
