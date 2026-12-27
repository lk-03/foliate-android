import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/models.dart';
import 'epub_service.dart';

/// Manages local book storage, cover image caching, linked folder configuration,
/// and library persistence via SharedPreferences.
class StorageService {
  static const String _booksPrefKey = 'foliate_library_books';
  static const String _linkedFoldersPrefKey = 'foliate_linked_folders';
  static const String _firstLaunchPrefKey = 'foliate_first_launch_done';
  static const String _sampleUnpinnedMigrationKey = 'foliate_sample_unpinned_v1';
  static const String _readingHabitsPrefKey = 'foliate_reading_habits';
  static const String _accountCreationYearPrefKey = 'foliate_account_creation_year';
  static const String _userNamePrefKey = 'foliate_profile_user_name';
  static const String _customDownloadsDirectoryPrefKey = 'foliate_custom_downloads_directory';
  static const String _favoriteNichesPrefKey = 'foliate_favorite_reading_niches';

  static StorageService? _instance;
  static StorageService get instance => _instance ??= StorageService._();

  StorageService._();

  Directory? _appDocDir;
  Directory? _booksDir;
  Directory? _coversDir;
  Future<void> _booksWriteQueue = Future<void>.value();

  Future<T> _serializedBooksWrite<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _booksWriteQueue = _booksWriteQueue.catchError((_) {}).then((_) async {
      try {
        final result = await action();
        if (!completer.isCompleted) completer.complete(result);
      } catch (e, st) {
        if (!completer.isCompleted) completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<void> _saveBooksRaw(List<Book> books) async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = books.map((b) => jsonEncode(b.toMap())).toList();
    await prefs.setStringList(_booksPrefKey, rawList);
  }

  @visibleForTesting
  void setAppDocDirForTesting(Directory? dir) {
    _appDocDir = dir;
    if (dir != null) {
      _booksDir = Directory('${dir.path}/books');
      _coversDir = Directory('${dir.path}/covers');
      if (!_booksDir!.existsSync()) {
        _booksDir!.createSync(recursive: true);
      }
      if (!_coversDir!.existsSync()) {
        _coversDir!.createSync(recursive: true);
      }
    } else {
      _booksDir = null;
      _coversDir = null;
    }
  }

  @visibleForTesting
  void resetForTesting() {
    _booksWriteQueue = Future<void>.value();
    _appDocDir = null;
    _booksDir = null;
    _coversDir = null;
  }

  Future<Directory> get booksDirectory async {
    if (_booksDir != null) return _booksDir!;
    try {
      _appDocDir ??= await getApplicationDocumentsDirectory()
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      _appDocDir = Directory.systemTemp;
    }
    _booksDir = Directory('${_appDocDir!.path}/books');
    if (!_booksDir!.existsSync()) {
      _booksDir!.createSync(recursive: true);
    }
    return _booksDir!;
  }

  Future<Directory> get coversDirectory async {
    if (_coversDir != null) return _coversDir!;
    try {
      _appDocDir ??= await getApplicationDocumentsDirectory()
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      _appDocDir = Directory.systemTemp;
    }
    _coversDir = Directory('${_appDocDir!.path}/covers');
    if (!_coversDir!.existsSync()) {
      _coversDir!.createSync(recursive: true);
    }
    return _coversDir!;
  }

  /// Loads all stored books from SharedPreferences.
  Future<List<Book>> getBooks() async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_booksPrefKey) ?? [];
    return rawList
        .map((str) {
          try {
            return Book.fromMap(jsonDecode(str) as Map<String, dynamic>);
          } catch (_) {
            return null;
          }
        })
        .whereType<Book>()
        .toList();
  }

  /// Persists the complete list of books to SharedPreferences.
  Future<void> saveBooks(List<Book> books) =>
      _serializedBooksWrite(() => _saveBooksRaw(books));

  /// Adds or updates a single book.
  Future<void> saveBook(Book book) {
    return _serializedBooksWrite(() async {
      final current = await getBooks();
      final index = current.indexWhere((b) => b.hash == book.hash);
      if (index >= 0) {
        current[index] = book;
      } else {
        current.add(book);
      }
      await _saveBooksRaw(current);
    });
  }

  /// Removes a book from the library and cleans up cached storage.
  Future<void> removeBook(String hash) {
    return _serializedBooksWrite(() async {
      final current = await getBooks();
      final index = current.indexWhere((b) => b.hash == hash);
      if (index >= 0) {
        final book = current[index];
        current.removeAt(index);
        await _saveBooksRaw(current);

        // Clean up internal files if in internal books dir
        if (book.filePath != null) {
          final f = File(book.filePath!);
          if (f.existsSync() && f.path.contains('/books/')) {
            try {
              f.deleteSync();
            } catch (_) {}
          }
        }
        if (book.coverUri != null) {
          final c = File(book.coverUri!);
          if (c.existsSync()) {
            try {
              c.deleteSync();
            } catch (_) {}
          }
        }
      }
    });
  }

  /// Updates reading progress for a book by its SHA-256 hash.
  Future<Book?> updateBookProgress(
    String hash, {
    required double percentage,
    required String cfi,
    int? chapterIndex,
    int? charOffset,
    int? updatedAt,
  }) {
    return _serializedBooksWrite(() async {
      final current = await getBooks();
      final index = current.indexWhere((b) => b.hash == hash);
      if (index >= 0) {
        final now = updatedAt ?? DateTime.now().millisecondsSinceEpoch;
        final updated = current[index].copyWith(
          percentage: percentage,
          cfi: cfi,
          chapterIndex: chapterIndex,
          charOffset: charOffset,
          lastReadAt: now,
          updatedAt: now,
        );
        current[index] = updated;
        await _saveBooksRaw(current);
        return updated;
      }
      return null;
    });
  }

  /// Toggles favorite status for a book.
  Future<Book?> toggleFavorite(String hash) {
    return _serializedBooksWrite(() async {
      final current = await getBooks();
      final index = current.indexWhere((b) => b.hash == hash);
      if (index >= 0) {
        final updated = current[index].copyWith(
          isFavorite: !current[index].isFavorite,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        );
        current[index] = updated;
        await _saveBooksRaw(current);
        return updated;
      }
      return null;
    });
  }

  /// Toggles pinned status for a book.
  Future<Book?> togglePinned(String hash) {
    return _serializedBooksWrite(() async {
      final current = await getBooks();
      final index = current.indexWhere((b) => b.hash == hash);
      if (index >= 0) {
        final updated = current[index].copyWith(
          isPinned: !current[index].isPinned,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        );
        current[index] = updated;
        await _saveBooksRaw(current);
        return updated;
      }
      return null;
    });
  }

  /// Gets all registered linked/watched folder paths.
  Future<List<String>> getLinkedFolders() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_linkedFoldersPrefKey) ?? [];
  }

  /// Adds a new linked/watched folder path.
  Future<void> addLinkedFolder(String folderPath) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_linkedFoldersPrefKey) ?? [];
    if (!list.contains(folderPath)) {
      list.add(folderPath);
      await prefs.setStringList(_linkedFoldersPrefKey, list);
    }
  }

  /// Removes a linked folder from the watched list.
  Future<void> removeLinkedFolder(String folderPath) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_linkedFoldersPrefKey) ?? [];
    list.remove(folderPath);
    await prefs.setStringList(_linkedFoldersPrefKey, list);
  }

  /// Loads the raw bytes of an EPUB to pass to the WebView reader engine.
  Future<Uint8List?> getBookBytes(Book book) async {
    // 1. Try existing file path
    if (book.filePath != null) {
      final file = File(book.filePath!);
      if (file.existsSync()) {
        return file.readAsBytesSync();
      }
    }

    // 2. Try internal books directory
    try {
      final bDir = await booksDirectory;
      final fallbackFile = File('${bDir.path}/${book.hash}.epub');
      if (fallbackFile.existsSync()) {
        return fallbackFile.readAsBytesSync();
      }
    } catch (_) {}

    return null;
  }

  /// Pre-seeds assets/dummy.epub on initial launch so the user has an immediate book.
  Future<Book?> preseedSampleBookIfNeeded() async {
    final prefs = await SharedPreferences.getInstance();
    final books = await getBooks();

    // Check if sample book is already seeded
    final existingSample = books.firstOrNull;
    if (existingSample != null) {
      if (!(prefs.getBool(_sampleUnpinnedMigrationKey) ?? false)) {
        bool changed = false;
        final migrated = books.map((b) {
          if (b.isPinned && b.title == 'Moby Dick') {
            changed = true;
            return b.copyWith(isPinned: false);
          }
          return b;
        }).toList();
        if (changed) {
          await saveBooks(migrated);
        }
        await prefs.setBool(_sampleUnpinnedMigrationKey, true);
      }
      return existingSample;
    }

    try {
      final byteData = await rootBundle.load('assets/dummy.epub');
      final bytes = byteData.buffer.asUint8List();

      final bDir = await booksDirectory;
      final cDir = await coversDirectory;

      final book = await EpubService.parseEpubBytes(
        bytes: bytes,
        sourceFilePath: 'assets/dummy.epub',
        coversDir: cDir,
      );

      final targetFile = File('${bDir.path}/${book.hash}.epub');
      await targetFile.writeAsBytes(bytes);

      final persistedBook = book.copyWith(
        filePath: targetFile.path,
        isPinned: false,
      );

      await saveBook(persistedBook);
      await prefs.setBool(_firstLaunchPrefKey, true);
      await prefs.setBool(_sampleUnpinnedMigrationKey, true);
      return persistedBook;
    } catch (e) {
      return null;
    }
  }

  static const String _bookSettingsPrefKeyPrefix = 'foliate_book_settings_';
  static const String _globalReaderSettingsPrefKey = 'foliate_global_reader_settings';

  /// Loads global default reading settings applied to books without custom
  /// per-book overrides.
  Future<ReaderSettings> getDefaultReaderSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final globalRaw = prefs.getString(_globalReaderSettingsPrefKey);
    if (globalRaw != null) {
      try {
        return ReaderSettings.fromJson(globalRaw);
      } catch (_) {}
    }
    return const ReaderSettings();
  }

  /// Persists global default reading settings without overwriting existing
  /// book-specific settings.
  Future<void> saveDefaultReaderSettings(ReaderSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_globalReaderSettingsPrefKey, settings.toJson());
  }

  /// Loads appearance and typography settings for a specific book by hash.
  /// Falls back to global default settings if no per-book override exists.
  Future<ReaderSettings> getBookSettings(String bookHash) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('$_bookSettingsPrefKeyPrefix$bookHash');
    if (raw != null) {
      try {
        return ReaderSettings.fromJson(raw);
      } catch (_) {}
    }
    return getDefaultReaderSettings();
  }

  /// Persists appearance and typography settings specifically for [bookHash]
  /// without mutating the user's global defaults.
  Future<void> saveBookSettings(String bookHash, ReaderSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      '$_bookSettingsPrefKeyPrefix$bookHash',
      settings.toJson(),
    );
  }

  /// Clears per-book overrides for [bookHash] and returns the active defaults.
  Future<ReaderSettings> resetBookSettingsToDefault(String bookHash) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_bookSettingsPrefKeyPrefix$bookHash');
    return getDefaultReaderSettings();
  }

  static const String _annotationsPrefKeyPrefix = 'foliate_annotations_';

  /// Retrieves all annotations for a specific book by hash.
  Future<List<Annotation>> getAnnotations(String bookHash) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList('$_annotationsPrefKeyPrefix$bookHash') ?? [];
    return list
        .map((s) {
          try {
            return Annotation.fromJson(s);
          } catch (_) {
            return null;
          }
        })
        .whereType<Annotation>()
        .toList();
  }

  /// Saves or updates an annotation for a book.
  Future<void> saveAnnotation(Annotation annotation) async {
    final prefs = await SharedPreferences.getInstance();
    final key = '$_annotationsPrefKeyPrefix${annotation.bookHash}';
    final list = prefs.getStringList(key) ?? [];
    final current = list
        .map((s) {
          try {
            return Annotation.fromJson(s);
          } catch (_) {
            return null;
          }
        })
        .whereType<Annotation>()
        .toList();

    final idx = current.indexWhere((a) => a.id == annotation.id || a.cfi == annotation.cfi);
    if (idx >= 0) {
      current[idx] = annotation;
    } else {
      current.add(annotation);
    }

    await prefs.setStringList(key, current.map((a) => a.toJson()).toList());
  }

  /// Deletes an annotation by CFI for a given book hash.
  Future<void> deleteAnnotation(String bookHash, String cfi) async {
    final prefs = await SharedPreferences.getInstance();
    final key = '$_annotationsPrefKeyPrefix$bookHash';
    final list = prefs.getStringList(key) ?? [];
    final current = list
        .map((s) {
          try {
            return Annotation.fromJson(s);
          } catch (_) {
            return null;
          }
        })
        .whereType<Annotation>()
        .toList();

    current.removeWhere((a) => a.cfi == cfi);
    await prefs.setStringList(key, current.map((a) => a.toJson()).toList());
  }

  /// Retrieves all annotations across all books sorted by creation timestamp.
  Future<List<Annotation>> getAllAnnotations() async {
    final prefs = await SharedPreferences.getInstance();
    final allKeys = prefs.getKeys();
    final annotationKeys = allKeys.where((k) => k.startsWith(_annotationsPrefKeyPrefix));
    final result = <Annotation>[];

    for (final k in annotationKeys) {
      final list = prefs.getStringList(k) ?? [];
      for (final s in list) {
        try {
          result.add(Annotation.fromJson(s));
        } catch (_) {}
      }
    }

    result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return result;
  }

  static const String _bookmarksPrefKeyPrefix = 'foliate_bookmarks_';

  /// Retrieves all bookmarks for a specific book by hash.
  Future<List<Bookmark>> getBookmarks(String bookHash) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList('$_bookmarksPrefKeyPrefix$bookHash') ?? [];
    return list
        .map((s) {
          try {
            return Bookmark.fromJson(s);
          } catch (_) {
            return null;
          }
        })
        .whereType<Bookmark>()
        .toList();
  }

  /// Saves or updates a bookmark for a book.
  Future<void> saveBookmark(Bookmark bookmark) async {
    final prefs = await SharedPreferences.getInstance();
    final key = '$_bookmarksPrefKeyPrefix${bookmark.bookHash}';
    final list = prefs.getStringList(key) ?? [];
    final current = list
        .map((s) {
          try {
            return Bookmark.fromJson(s);
          } catch (_) {
            return null;
          }
        })
        .whereType<Bookmark>()
        .toList();

    final idx = current.indexWhere((b) => b.id == bookmark.id || b.cfi == bookmark.cfi);
    if (idx >= 0) {
      current[idx] = bookmark;
    } else {
      current.add(bookmark);
    }

    await prefs.setStringList(key, current.map((b) => b.toJson()).toList());
  }

  /// Deletes a bookmark by CFI for a given book hash.
  Future<void> deleteBookmark(String bookHash, String cfi) async {
    final prefs = await SharedPreferences.getInstance();
    final key = '$_bookmarksPrefKeyPrefix$bookHash';
    final list = prefs.getStringList(key) ?? [];
    final current = list
        .map((s) {
          try {
            return Bookmark.fromJson(s);
          } catch (_) {
            return null;
          }
        })
        .whereType<Bookmark>()
        .toList();

    current.removeWhere((b) => b.cfi == cfi);
    await prefs.setStringList(key, current.map((b) => b.toJson()).toList());
  }

  /// Checks if a CFI is bookmarked in a book.
  Future<bool> isBookmarked(String bookHash, String cfi) async {
    final bookmarks = await getBookmarks(bookHash);
    return bookmarks.any((b) => b.cfi == cfi);
  }

  /// Retrieves user reading habits, streaks, and challenge progress.
  Future<ReadingHabits> getReadingHabits() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_readingHabitsPrefKey);
    if (raw == null || raw.isEmpty) {
      // Return fresh default habits
      return const ReadingHabits();
    }
    try {
      return ReadingHabits.fromJson(raw);
    } catch (_) {
      return const ReadingHabits();
    }
  }

  /// Saves updated reading habits.
  Future<void> saveReadingHabits(ReadingHabits habits) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_readingHabitsPrefKey, habits.toJson());
  }

  /// Records an active reading session in seconds, updating daily history, streaks, and total time.
  Future<ReadingHabits> recordReadingTime(int durationSeconds, {String? bookHash}) async {
    if (durationSeconds <= 0) return await getReadingHabits();
    final current = await getReadingHabits();
    final updated = current.recordSession(durationSeconds);
    await saveReadingHabits(updated);

    // If bookHash is provided, update book's totalReadingTimeMs and lastReadAt
    if (bookHash != null) {
      await _serializedBooksWrite(() async {
        final books = await getBooks();
        final idx = books.indexWhere((b) => b.hash == bookHash);
        if (idx >= 0) {
          final b = books[idx];
          final newBook = b.copyWith(
            lastReadAt: DateTime.now().millisecondsSinceEpoch,
            totalReadingTimeMs: b.totalReadingTimeMs + (durationSeconds * 1000),
          );
          books[idx] = newBook;
          await _saveBooksRaw(books);
        }
      });
    }

    return updated;
  }

  /// Retrieves user account creation year, defaulting to earliest book year or 2024.
  Future<int> getAccountCreationYear() async {
    final prefs = await SharedPreferences.getInstance();
    final year = prefs.getInt(_accountCreationYearPrefKey);
    if (year != null) return year;

    // Detect earliest book addedAt year or default to 2024
    int earliestYear = 2024;
    final books = await getBooks();
    for (final b in books) {
      if (b.addedAt > 0) {
        final bYear = DateTime.fromMillisecondsSinceEpoch(b.addedAt).year;
        if (bYear < earliestYear && bYear >= 2000) {
          earliestYear = bYear;
        }
      }
    }
    await prefs.setInt(_accountCreationYearPrefKey, earliestYear);
    return earliestYear;
  }

  /// Sets user account creation year.
  Future<void> saveAccountCreationYear(int year) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_accountCreationYearPrefKey, year);
  }

  /// Marks a book as finished in the annual challenge.
  Future<ReadingHabits> markBookFinished(String bookHash, {int? year}) async {
    final current = await getReadingHabits();
    final updated = current.markBookFinished(bookHash, year: year);
    await saveReadingHabits(updated);
    return updated;
  }

  /// Updates daily reading goal target in minutes.
  Future<ReadingHabits> updateDailyReadingGoal(int minutes) async {
    final current = await getReadingHabits();
    final updated = current.copyWith(dailyGoalMinutes: minutes);
    await saveReadingHabits(updated);
    return updated;
  }

  /// Updates annual reading challenge goal in target books count.
  Future<ReadingHabits> updateYearlyReadingGoal(int targetBooks) async {
    final current = await getReadingHabits();
    final updated = current.copyWith(yearlyGoalBooks: targetBooks);
    await saveReadingHabits(updated);
    return updated;
  }

  /// Returns true if first launch onboarding has not yet been completed.
  Future<bool> isFirstLaunch() async {
    final prefs = await SharedPreferences.getInstance();
    return !(prefs.getBool(_firstLaunchPrefKey) ?? false);
  }

  /// Sets the first launch completion status.
  Future<void> setFirstLaunchDone(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_firstLaunchPrefKey, value);
  }

  /// Gets the reader's user name. Defaults to 'Reader'.
  Future<String> getUserName() async {
    final prefs = await SharedPreferences.getInstance();
    final name = prefs.getString(_userNamePrefKey);
    if (name != null && name.trim().isNotEmpty) {
      return name.trim();
    }
    return 'Reader';
  }

  /// Updates the reader's user name.
  Future<void> setUserName(String name) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_userNamePrefKey, name.trim());
  }

  /// Gets user-configured custom download folder path, or null if using default.
  Future<String?> getDownloadsDirectoryPath() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_customDownloadsDirectoryPrefKey);
  }

  /// Sets user-configured custom download folder path.
  Future<void> setDownloadsDirectoryPath(String? path) async {
    final prefs = await SharedPreferences.getInstance();
    if (path == null || path.trim().isEmpty) {
      await prefs.remove(_customDownloadsDirectoryPrefKey);
    } else {
      await prefs.setString(_customDownloadsDirectoryPrefKey, path.trim());
    }
  }

  /// Returns effective directory for saved books (custom folder if valid, else booksDirectory).
  Future<Directory> getEffectiveBooksDirectory() async {
    final customPath = await getDownloadsDirectoryPath();
    if (customPath != null && customPath.isNotEmpty) {
      final customDir = Directory(customPath);
      if (customDir.existsSync()) {
        return customDir;
      }
    }
    return booksDirectory;
  }

  /// Retrieves user's favorite reading niches (IDs). Defaults to default starting niches if empty.
  Future<List<String>> getFavoriteNiches() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_favoriteNichesPrefKey);
    if (list != null && list.isNotEmpty) {
      return list;
    }
    return ReadingNiche.defaultNicheIds;
  }

  /// Sets user's favorite reading niches (IDs).
  Future<void> setFavoriteNiches(List<String> niches) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_favoriteNichesPrefKey, niches);
  }
}

