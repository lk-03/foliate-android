import 'dart:convert';

/// Encapsulates reading location, progress coordinates, and time estimates
/// corresponding to Foliate's reading location popover.
class ReadingLocation {
  final String cfi;
  final int? chapterIndex;
  final int? charOffset;
  final int? updatedAt;
  final double fraction; // 0.0 to 1.0
  final double percentage; // 0.0 to 100.0
  final int? currentLocation;
  final int? totalLocations;
  final int? currentSection;
  final int? totalSections;
  final String? sectionTitle;
  final String? excerpt;
  final int? timeLeftSectionSeconds;
  final int? timeLeftBookSeconds;
  final int? chapterCurrentPage;
  final int? chapterTotalPages;
  final int? pagesLeftInChapter;

  const ReadingLocation({
    required this.cfi,
    this.chapterIndex,
    this.charOffset,
    this.updatedAt,
    this.fraction = 0.0,
    this.percentage = 0.0,
    this.currentLocation,
    this.totalLocations,
    this.currentSection,
    this.totalSections,
    this.sectionTitle,
    this.excerpt,
    this.timeLeftSectionSeconds,
    this.timeLeftBookSeconds,
    this.chapterCurrentPage,
    this.chapterTotalPages,
    this.pagesLeftInChapter,
  });

  /// Formatted string for "Time Left in Section" (e.g., "21 mins")
  String get formattedTimeLeftSection {
    if (timeLeftSectionSeconds == null || timeLeftSectionSeconds! <= 0) {
      return '--';
    }
    final mins = (timeLeftSectionSeconds! / 60).round();
    if (mins < 60) return '$mins mins';
    final hrs = (mins / 60).toStringAsFixed(1);
    return '$hrs hrs';
  }

  /// Formatted string for "Time Left in Book" (e.g., "18.7 hrs")
  String get formattedTimeLeftBook {
    if (timeLeftBookSeconds == null || timeLeftBookSeconds! <= 0) {
      return '--';
    }
    final mins = (timeLeftBookSeconds! / 60).round();
    if (mins < 60) return '$mins mins';
    final hrs = (mins / 60).toStringAsFixed(1);
    return '$hrs hrs';
  }

  ReadingLocation copyWith({
    String? cfi,
    int? chapterIndex,
    int? charOffset,
    int? updatedAt,
    double? fraction,
    double? percentage,
    int? currentLocation,
    int? totalLocations,
    int? currentSection,
    int? totalSections,
    String? sectionTitle,
    String? excerpt,
    int? timeLeftSectionSeconds,
    int? timeLeftBookSeconds,
    int? chapterCurrentPage,
    int? chapterTotalPages,
    int? pagesLeftInChapter,
  }) {
    return ReadingLocation(
      cfi: cfi ?? this.cfi,
      chapterIndex: chapterIndex ?? this.chapterIndex,
      charOffset: charOffset ?? this.charOffset,
      updatedAt: updatedAt ?? this.updatedAt,
      fraction: fraction ?? this.fraction,
      percentage: percentage ?? this.percentage,
      currentLocation: currentLocation ?? this.currentLocation,
      totalLocations: totalLocations ?? this.totalLocations,
      currentSection: currentSection ?? this.currentSection,
      totalSections: totalSections ?? this.totalSections,
      sectionTitle: sectionTitle ?? this.sectionTitle,
      excerpt: excerpt ?? this.excerpt,
      timeLeftSectionSeconds: timeLeftSectionSeconds ?? this.timeLeftSectionSeconds,
      timeLeftBookSeconds: timeLeftBookSeconds ?? this.timeLeftBookSeconds,
      chapterCurrentPage: chapterCurrentPage ?? this.chapterCurrentPage,
      chapterTotalPages: chapterTotalPages ?? this.chapterTotalPages,
      pagesLeftInChapter: pagesLeftInChapter ?? this.pagesLeftInChapter,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'cfi': cfi,
      'chapterIndex': chapterIndex,
      'charOffset': charOffset,
      'updatedAt': updatedAt,
      'fraction': fraction,
      'percentage': percentage,
      'currentLocation': currentLocation,
      'totalLocations': totalLocations,
      'currentSection': currentSection,
      'totalSections': totalSections,
      'sectionTitle': sectionTitle,
      'excerpt': excerpt,
      'timeLeftSectionSeconds': timeLeftSectionSeconds,
      'timeLeftBookSeconds': timeLeftBookSeconds,
      'chapterCurrentPage': chapterCurrentPage,
      'chapterTotalPages': chapterTotalPages,
      'pagesLeftInChapter': pagesLeftInChapter,
    };
  }

  factory ReadingLocation.fromMap(Map<String, dynamic> map) {
    return ReadingLocation(
      cfi: map['cfi'] as String? ?? '',
      chapterIndex: (map['chapterIndex'] as num?)?.toInt(),
      charOffset: (map['charOffset'] as num?)?.toInt(),
      updatedAt: (map['updatedAt'] as num?)?.toInt(),
      fraction: (map['fraction'] as num?)?.toDouble() ?? 0.0,
      percentage: (map['percentage'] as num?)?.toDouble() ?? 0.0,
      currentLocation: (map['currentLocation'] as num?)?.toInt(),
      totalLocations: (map['totalLocations'] as num?)?.toInt(),
      currentSection: (map['currentSection'] as num?)?.toInt(),
      totalSections: (map['totalSections'] as num?)?.toInt(),
      sectionTitle: map['sectionTitle'] as String?,
      excerpt: map['excerpt'] as String?,
      timeLeftSectionSeconds: (map['timeLeftSectionSeconds'] as num?)?.toInt(),
      timeLeftBookSeconds: (map['timeLeftBookSeconds'] as num?)?.toInt(),
      chapterCurrentPage: (map['chapterCurrentPage'] as num?)?.toInt(),
      chapterTotalPages: (map['chapterTotalPages'] as num?)?.toInt(),
      pagesLeftInChapter: (map['pagesLeftInChapter'] as num?)?.toInt(),
    );
  }

  String toJson() => json.encode(toMap());

  factory ReadingLocation.fromJson(String source) =>
      ReadingLocation.fromMap(json.decode(source) as Map<String, dynamic>);

  @override
  String toString() =>
      'ReadingLocation(cfi: $cfi, percentage: $percentage%, loc: $currentLocation/$totalLocations)';
}
