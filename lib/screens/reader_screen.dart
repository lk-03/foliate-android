import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';
import '../components/components.dart';
import '../models/models.dart';
import '../reader/reader.dart';
import '../services/services.dart';
import '../theme/theme.dart';

/// Full-screen immersive reader interface decoupled from rendering internals via [ReaderEngine].
class ReaderScreen extends StatefulWidget {
  final Book book;
  final String? initialCfi;

  /// Optional custom [ReaderEngine] adapter (e.g., [FoliateWebViewReaderEngine]
  /// or a test fake). Defaults to [NativeFlutterReaderEngine] for reflowable
  /// EPUBs, with automatic hand-off to [FoliateWebViewReaderEngine] for
  /// fixed-layout EPUBs or fallback use.
  final ReaderEngine? engine;

  /// Optional persistence repository for progress, highlights, bookmarks, and settings.
  final BookProgressRepository? progressRepository;

  const ReaderScreen({
    super.key,
    required this.book,
    this.initialCfi,
    this.engine,
    this.progressRepository,
  });

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  late ReaderEngine _engine;
  late final BookProgressRepository _progressRepo;
  int _engineGeneration = 0;
  final List<StreamSubscription<dynamic>> _engineSubscriptions = [];

  bool _isReady = false;
  ReadingLocation? _currentLocation;
  List<TOCItem> _tableOfContents = const [];
  ReaderSettings _settings = const ReaderSettings();

  // Controls Visibility & Inactivity Timer
  bool _showControls = true;
  Timer? _hideControlsTimer;

  // Selected Text Annotation State
  ReaderTextSelection? _activeSelection;
  String? _selectedText;
  String? _selectedCfi;

  // In-Book Search State
  final ValueNotifier<List<SearchSection>> _searchSectionsNotifier =
      ValueNotifier([]);
  final ValueNotifier<bool> _isSearchingNotifier = ValueNotifier(false);
  final ValueNotifier<int> _totalMatchesNotifier = ValueNotifier(0);
  final List<SearchResultItem> _allSearchMatches = [];
  StreamSubscription<SearchSection>? _searchSubscription;
  int _currentSearchMatchIndex = -1;
  String _currentSearchQuery = '';
  bool _matchCase = false;
  bool _isSearchActive = false;

  // Bookmark, Brightness & Progress Tracking State
  bool _isBookmarked = false;
  bool _isOrientationLocked = false;
  double _brightness = 1.0;
  String? _currentPageExcerpt;
  DateTime? _lastReadingFlushTime;
  Timer? _readingHeartbeatTimer;
  bool _hasShownCompletionCeremony = false;

  // TTS State
  final TtsService _ttsService = TtsService();
  bool _isTtsActive = false;

  // Desktop Side Panel State
  ReaderSidePanelType _activeSidePanel = ReaderSidePanelType.none;
  List<Bookmark> _bookmarks = const [];
  List<Annotation> _annotations = const [];
  bool _isHoveringBottom = false;
  bool _isScrubberPopoverOpen = false;

  // Engine Watchdog & Error State
  Timer? _watchdogTimer;
  String? _engineError;
  bool _isSwitchingToFallback = false;

  @override
  void initState() {
    super.initState();
    if (kIsWeb || Platform.isLinux || Platform.isMacOS || Platform.isWindows) {
      _activeSidePanel = ReaderSidePanelType.toc;
    }
    _progressRepo =
        widget.progressRepository ?? SharedPreferencesBookProgressRepository();
    _engine = widget.engine ?? NativeFlutterReaderEngine();
    _bindEngine(_engine);
    _startWatchdogTimer();
    _setupTtsListeners();
    _resetInactivityTimer();
    _startReadingTrackerTimer();
    _openBookWithCurrentEngine();
  }

  void _startReadingTrackerTimer() {
    _lastReadingFlushTime = DateTime.now();
    _readingHeartbeatTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      _flushReadingTime();
    });
  }

  void _flushReadingTime() {
    if (_lastReadingFlushTime == null) return;
    final now = DateTime.now();
    final elapsedSeconds = now.difference(_lastReadingFlushTime!).inSeconds;
    _lastReadingFlushTime = now;
    if (elapsedSeconds > 2) {
      StorageService.instance.recordReadingTime(
        elapsedSeconds,
        bookHash: widget.book.hash,
      );
    }
  }

  void _checkAndShowCompletionCeremony(double percentage) {
    if (percentage >= 99.5 && !_hasShownCompletionCeremony) {
      _hasShownCompletionCeremony = true;
      showModalBottomSheet(
        context: context,
        backgroundColor: Theme.of(context).colorScheme.surface,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (ctx) => BookCompletionSheet(
          book: widget.book,
          onMarkFinished: () {
            StorageService.instance.markBookFinished(widget.book.hash);
          },
          onClose: () {},
        ),
      );
    }
  }

  void _toggleStayAwake() {
    final nextState = !_settings.stayAwake;
    _applySettings(_settings.copyWith(stayAwake: nextState));
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          nextState ? 'Stay Awake enabled' : 'Stay Awake disabled',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _disposeEngineSubscriptions() async {
    for (final sub in _engineSubscriptions) {
      await sub.cancel();
    }
    _engineSubscriptions.clear();
  }

  @override
  void dispose() {
    _watchdogTimer?.cancel();
    _searchSubscription?.cancel();
    _ttsService.dispose();
    _engine.clearTtsHighlight();
    for (final sub in _engineSubscriptions) {
      sub.cancel();
    }
    _engineSubscriptions.clear();
    if (widget.engine == null) {
      _engine.dispose();
    }
    _readingHeartbeatTimer?.cancel();
    _flushReadingTime();
    _hideControlsTimer?.cancel();
    _searchSectionsNotifier.dispose();
    _isSearchingNotifier.dispose();
    _totalMatchesNotifier.dispose();
    SystemChrome.setPreferredOrientations([]);
    ScreenAwakeService.instance.setKeepScreenOn(false);
    super.dispose();
  }

  void _setupTtsListeners() {
    _ttsService.onParagraphChanged = (index, text) {
      if (mounted) {
        setState(() {});
        _engine.highlightTtsParagraph(index);
      }
    };

    _ttsService.onStateChanged = (state) {
      if (mounted) setState(() {});
    };

    _ttsService.onChapterFinished = () async {
      if (!mounted || !_isTtsActive) return;
      await _engine.nextPage();
      await Future.delayed(const Duration(milliseconds: 600));
      if (!mounted || !_isTtsActive) return;
      final paragraphs = await _engine.getChapterParagraphs();
      if (mounted && _isTtsActive && paragraphs.isNotEmpty) {
        _ttsService.startNarration(paragraphs: paragraphs);
      }
    };
  }

  Future<void> _startTts() async {
    setState(() {
      _isTtsActive = true;
      _showControls = false;
    });
    final paragraphs = await _engine.getChapterParagraphs();
    if (mounted && _isTtsActive && paragraphs.isNotEmpty) {
      _ttsService.startNarration(paragraphs: paragraphs);
    }
  }

  void _stopTts() {
    _ttsService.stop();
    _engine.clearTtsHighlight();
    if (mounted) {
      setState(() {
        _isTtsActive = false;
      });
    }
  }

  void _resetInactivityTimer() {
    _hideControlsTimer?.cancel();
    if (_showControls) {
      _hideControlsTimer = Timer(const Duration(milliseconds: 4500), () {
        if (mounted && _showControls && _selectedText == null) {
          setState(() => _showControls = false);
        }
      });
    }
  }

  void _toggleControls() {
    setState(() {
      _showControls = !_showControls;
    });
    if (_showControls) {
      _resetInactivityTimer();
    }
  }

  void _startWatchdogTimer() {
    _watchdogTimer?.cancel();
    _watchdogTimer = Timer(const Duration(seconds: 7), () {
      if (mounted && !_isReady && _engineError == null) {
        _handleEngineFailure(
          'Reader initialization timed out. The system WebView did not respond.',
        );
      }
    });
  }

  void _bindEngine(ReaderEngine engine) {
    _engineSubscriptions.addAll([
      engine.stateStream.listen((engineState) {
        if (!mounted || !identical(engine, _engine)) return;
        if (engineState == ReaderEngineState.ready) {
          _watchdogTimer?.cancel();
          setState(() {
            _isReady = true;
            _engineError = null;
          });
        } else if (engineState == ReaderEngineState.error) {
          _isSearchingNotifier.value = false;
          _handleEngineFailure(
            engine.errorMessage ?? 'Reader engine failed to initialize.',
          );
        }
      }),
      engine.locationStream.listen((location) {
        if (!mounted || !identical(engine, _engine)) return;
        setState(() {
          _currentLocation = location;
          if (location.excerpt != null && location.excerpt!.isNotEmpty) {
            _currentPageExcerpt = location.excerpt;
          }
        });
        _checkBookmarkStatus();
        _progressRepo.saveProgress(
          BookProgressRecord(
            bookHash: widget.book.hash,
            cfi: location.cfi,
            chapterIndex: location.chapterIndex,
            charOffset: location.charOffset,
            percentage: location.percentage,
            updatedAt: location.updatedAt ?? DateTime.now().millisecondsSinceEpoch,
          ),
        );
        _checkAndShowCompletionCeremony(location.percentage);
      }),
      engine.tocStream.listen((toc) {
        if (!mounted || !identical(engine, _engine)) return;
        setState(() => _tableOfContents = toc);
      }),
      engine.selectionStream.listen((selection) {
        if (!mounted || !identical(engine, _engine)) return;
        if (selection == null || selection.text.isEmpty) {
          if (_selectedText != null || _activeSelection != null) {
            setState(() {
              _activeSelection = null;
              _selectedText = null;
              _selectedCfi = null;
            });
          }
        } else {
          setState(() {
            _activeSelection = selection;
            _selectedText = selection.text;
            _selectedCfi = selection.cfi;
            _showControls = false;
          });
        }
      }),
      engine.annotationTapStream.listen((cfi) {
        if (!mounted || !identical(engine, _engine)) return;
        _showAnnotationEditSheet(cfi);
      }),
      engine.toggleControlsStream.listen((_) {
        if (!mounted || !identical(engine, _engine)) return;
        _toggleControls();
      }),
      engine.errorStream.listen((error) {
        if (!mounted || !identical(engine, _engine)) return;
        _isSearchingNotifier.value = false;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Reader error: $error')),
        );
      }),
    ]);

    if (engine.state == ReaderEngineState.ready) {
      _watchdogTimer?.cancel();
      _isReady = true;
    }
    if (engine.currentLocation != null) {
      _currentLocation = engine.currentLocation;
    }
    if (engine.tableOfContents.isNotEmpty) {
      _tableOfContents = engine.tableOfContents;
    }
  }

  Future<void> _handleEngineFailure(String error) async {
    _watchdogTimer?.cancel();
    if (!mounted) return;

    // Hand off fixed-layout EPUBs or native failures to FoliateWebViewReaderEngine.
    if (widget.engine == null &&
        _engine is! FoliateWebViewReaderEngine &&
        !_isSwitchingToFallback) {
      _isSwitchingToFallback = true;
      final prevEngine = _engine;
      await _disposeEngineSubscriptions();
      await prevEngine.dispose();

      if (!mounted) return;
      final fallback = FoliateWebViewReaderEngine();
      setState(() {
        _engine = fallback;
        _isReady = false;
        _engineError = null;
      });
      _bindEngine(fallback);
      await _openBookWithCurrentEngine();
      _isSwitchingToFallback = false;
      return;
    }

    if (mounted) {
      setState(() {
        _engineError = error;
      });
    }
  }

  Future<void> _openBookWithCurrentEngine() async {
    final generation = ++_engineGeneration;

    final results = await Future.wait<dynamic>([
      _progressRepo.getBookSettings(widget.book.hash),
      StorageService.instance.getBookBytes(widget.book),
      _progressRepo.getAnnotations(widget.book.hash),
      _progressRepo.getBookmarks(widget.book.hash),
      _progressRepo.getProgress(widget.book.hash),
    ]);
    if (!mounted || generation != _engineGeneration) return;

    final savedSettings = results[0] as ReaderSettings;
    final bytes = results[1] as Uint8List?;
    final annotations = results[2] as List<Annotation>;
    final bookmarks = results[3] as List<Bookmark>;
    final savedProgress = results[4] as BookProgressRecord?;

    final effective = _computeEffectiveSettings(savedSettings);
    if (savedSettings.stayAwake) {
      ScreenAwakeService.instance.setKeepScreenOn(true);
    }

    if (bytes == null || bytes.isEmpty) {
      _watchdogTimer?.cancel();
      setState(() {
        _settings = savedSettings;
        _annotations = annotations;
        _bookmarks = bookmarks;
        _engineError =
            'Book file could not be found at path: ${widget.book.filePath ?? 'internal storage'}';
      });
      return;
    }

    setState(() {
      _settings = savedSettings;
      _annotations = annotations;
      _bookmarks = bookmarks;
    });

    final targetCfi = widget.initialCfi ?? savedProgress?.cfi ?? widget.book.cfi;
    await _engine.openBook(
      ReaderBookSource(book: widget.book, bytes: bytes),
      initialCfi: targetCfi,
      initialSettings: effective,
      initialAnnotations: annotations,
    );

    if (!mounted || generation != _engineGeneration) return;
    if (_engine.state == ReaderEngineState.ready && !_isReady) {
      _watchdogTimer?.cancel();
      setState(() {
        _isReady = true;
        _engineError = null;
      });
    } else if (_engine.state == ReaderEngineState.error) {
      await _handleEngineFailure(
        _engine.errorMessage ?? 'Unable to open book.',
      );
    }
    await _checkBookmarkStatus();
  }

  ReaderSettings _computeEffectiveSettings(ReaderSettings base) {
    if (!mounted) return base;
    final mediaQuery = MediaQuery.of(context);
    final topSafe = mediaQuery.padding.top;
    final bottomSafe = mediaQuery.padding.bottom;
    final screenWidth = mediaQuery.size.width;

    final effectiveTop = (topSafe + 60.0).clamp(96.0, 160.0);
    final effectiveBottom = (bottomSafe + 64.0).clamp(80.0, 140.0);
    final effectiveSide = (screenWidth * base.margin).clamp(28.0, 72.0);

    final isWide = screenWidth >= 850;
    final shouldTwoPage =
        base.twoPagesLandscape || (isWide && screenWidth > mediaQuery.size.height);

    return base.copyWith(
      paddingTop: effectiveTop,
      paddingBottom: effectiveBottom,
      marginSide: effectiveSide,
      twoPagesLandscape: shouldTwoPage,
    );
  }

  void _applySettings(ReaderSettings newSettings) {
    final prevAwake = _settings.stayAwake;
    setState(() => _settings = newSettings);
    if (prevAwake != newSettings.stayAwake) {
      ScreenAwakeService.instance.setKeepScreenOn(newSettings.stayAwake);
    }
    final effective = _computeEffectiveSettings(newSettings);
    _engine.applySettings(effective);
    _progressRepo.saveBookSettings(widget.book.hash, newSettings);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isReady) {
      final effective = _computeEffectiveSettings(_settings);
      _engine.applySettings(effective);
    }
  }

  Future<void> _reloadAnnotations() async {
    final loaded =
        await _progressRepo.getAnnotations(widget.book.hash);
    if (mounted) {
      setState(() => _annotations = loaded);
    }
  }

  Future<void> _reloadBookmarks() async {
    final loaded =
        await _progressRepo.getBookmarks(widget.book.hash);
    if (mounted) {
      setState(() => _bookmarks = loaded);
    }
  }

  void _navigateSection(int delta) {
    if (_tableOfContents.isEmpty) return;
    final currentSec = (_currentLocation?.currentSection ?? 1) - 1;
    final nextSec = (currentSec + delta).clamp(0, _tableOfContents.length - 1);
    if (nextSec != currentSec) {
      final href = _tableOfContents[nextSec].href;
      if (href != null && href.isNotEmpty) {
        _engine.goToTarget(href);
      }
    }
  }

  void _navigateToFirstSection() {
    if (_tableOfContents.isEmpty) return;
    final href = _tableOfContents.first.href;
    if (href != null && href.isNotEmpty) {
      _engine.goToTarget(href);
    }
  }

  void _navigateToLastSection() {
    if (_tableOfContents.isEmpty) return;
    final href = _tableOfContents.last.href;
    if (href != null && href.isNotEmpty) {
      _engine.goToTarget(href);
    }
  }

  void _openTOC() {
    if (MediaQuery.of(context).size.width >= 850) {
      setState(() {
        _activeSidePanel = _activeSidePanel == ReaderSidePanelType.toc
            ? ReaderSidePanelType.none
            : ReaderSidePanelType.toc;
      });
    } else {
      _showTOCSheet();
    }
  }

  void _openSearch() {
    if (MediaQuery.of(context).size.width >= 850) {
      setState(() {
        _activeSidePanel = _activeSidePanel == ReaderSidePanelType.search
            ? ReaderSidePanelType.none
            : ReaderSidePanelType.search;
      });
    } else {
      _showSearchSheet();
    }
  }

  void _openAppearance() {
    if (MediaQuery.of(context).size.width >= 850) {
      setState(() {
        _activeSidePanel = _activeSidePanel == ReaderSidePanelType.appearance
            ? ReaderSidePanelType.none
            : ReaderSidePanelType.appearance;
      });
    } else {
      _showThemeCustomizeSheet();
    }
  }

  Future<void> _checkBookmarkStatus() async {
    if (_currentLocation?.cfi == null) return;
    final bookmarked = await _progressRepo.isBookmarked(
      widget.book.hash,
      _currentLocation!.cfi,
    );
    if (mounted && bookmarked != _isBookmarked) {
      setState(() => _isBookmarked = bookmarked);
    }
  }

  Future<void> _toggleBookmark() async {
    if (_currentLocation?.cfi == null) return;
    final cfi = _currentLocation!.cfi;
    final isCurrently =
        await _progressRepo.isBookmarked(widget.book.hash, cfi);

    if (isCurrently) {
      await _progressRepo.deleteBookmark(widget.book.hash, cfi);
      if (mounted) {
        setState(() => _isBookmarked = false);
        _reloadBookmarks();
      }
    } else {
      final now = DateTime.now().millisecondsSinceEpoch;
      final bookmark = Bookmark(
        id: const Uuid().v4(),
        bookHash: widget.book.hash,
        cfi: cfi,
        chapterIndex: _currentLocation?.chapterIndex,
        charOffset: _currentLocation?.charOffset,
        chapterTitle: _getCurrentChapterTitle(),
        percentage: _currentLocation?.percentage ?? widget.book.percentage,
        pageNumber: _currentLocation?.currentLocation,
        createdAt: now,
        updatedAt: now,
      );
      await _progressRepo.saveBookmark(bookmark);
      if (mounted) {
        setState(() => _isBookmarked = true);
        _reloadBookmarks();
      }
    }
  }

  String? _getCurrentChapterTitle() {
    if (_tableOfContents.isEmpty || _currentLocation?.cfi == null) return null;
    if (_currentLocation!.currentSection != null &&
        _currentLocation!.currentSection! < _tableOfContents.length) {
      return _tableOfContents[_currentLocation!.currentSection!].label;
    }
    return null;
  }

  String _formatHeaderTitle() {
    final ch = _getCurrentChapterTitle() ?? _currentLocation?.sectionTitle;
    if (ch != null && ch.trim().isNotEmpty) {
      final clean = ch.trim();
      final chapterMatch = RegExp(
        r'^(chapter|ch\.|act|part|section|book|scene)\s*([0-9ivxlcdm]+|\w+)',
        caseSensitive: false,
      ).firstMatch(clean);
      if (chapterMatch != null) {
        final word = chapterMatch.group(1)!;
        final num = chapterMatch.group(2)!;
        return '${word[0].toUpperCase()}${word.substring(1).toLowerCase()} $num';
      }
      if (clean.length <= 20) {
        return clean;
      }
      final stripped = clean.split(RegExp(r'[:\-—|]')).first.trim();
      if (stripped.isNotEmpty && stripped.length <= 20) {
        return stripped;
      }
      if (_currentLocation?.currentSection != null) {
        return 'Chapter ${_currentLocation!.currentSection! + 1}';
      }
      final words = clean.split(RegExp(r'\s+'));
      return words.take(2).join(' ');
    }

    final rawTitle = widget.book.title.trim();
    final stripped = rawTitle.split(RegExp(r'[:\-—|(\[]')).first.trim();
    if (stripped.isNotEmpty && stripped.length <= 22) {
      return stripped;
    }
    if (_currentLocation?.currentSection != null) {
      return 'Chapter ${_currentLocation!.currentSection! + 1}';
    }
    final words =
        (stripped.isNotEmpty ? stripped : rawTitle).split(RegExp(r'\s+'));
    return words.take(2).join(' ');
  }

  void _toggleOrientationLock() {
    setState(() => _isOrientationLocked = !_isOrientationLocked);
    if (_isOrientationLocked) {
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    } else {
      SystemChrome.setPreferredOrientations([]);
    }
  }

  void _toggleTts() {
    if (_isTtsActive) {
      _stopTts();
    } else {
      _startTts();
    }
  }

  Future<void> _showAnnotationEditSheet(String cfi) async {
    _hideControlsTimer?.cancel();
    final annotations =
        await _progressRepo.getAnnotations(widget.book.hash);
    final index = annotations.indexWhere((a) => a.cfi == cfi);
    final annotation = index != -1
        ? annotations[index]
        : Annotation(
            id: const Uuid().v4(),
            bookHash: widget.book.hash,
            cfi: cfi,
            chapterIndex: _currentLocation?.chapterIndex,
            charOffset: _currentLocation?.charOffset,
            text: '',
            createdAt: DateTime.now().millisecondsSinceEpoch,
          );

    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AnnotationEditSheet(
        annotation: annotation,
        bookTitle: widget.book.title,
        author: widget.book.author,
        coverUri: widget.book.coverUri,
        onUpdate: (updated) async {
          await _progressRepo.saveAnnotation(updated);
          await _engine.addAnnotation(updated);
          _reloadAnnotations();
        },
        onDelete: () async {
          await _progressRepo.deleteAnnotation(widget.book.hash, cfi);
          await _engine.deleteAnnotation(cfi);
          _reloadAnnotations();
        },
      ),
    ).then((_) => _resetInactivityTimer());
  }

  void _showLayoutSheet() {
    _hideControlsTimer?.cancel();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ReaderLayoutSheet(
        settings: _settings,
        accentColor: AdwaitaColors.getThemeAccent(
          _settings.theme.id,
          _settings.isDarkMode,
        ),
        onSettingsChanged: _applySettings,
      ),
    ).then((_) => _resetInactivityTimer());
  }

  Future<void> _showThemeCustomizeSheet() async {
    _hideControlsTimer?.cancel();
    if (_currentPageExcerpt == null || _currentPageExcerpt!.isEmpty) {
      final liveText = await _engine.getCurrentPageText();
      if (liveText != null && liveText.isNotEmpty) {
        _currentPageExcerpt = liveText;
      }
    }
    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ReaderThemeCustomizeSheet(
        settings: _settings,
        sampleExcerpt: _currentPageExcerpt ??
            (_currentLocation?.sectionTitle != null
                ? 'Section: ${_currentLocation!.sectionTitle}\n\nHe sighed. \u201cBel, you have known your whole life that you cannot remain in Tyre.\u201d \u201cI am not a child,\u201d I hissed, heat rising in my cheeks...'
                : null),
        accentColor: AdwaitaColors.getThemeAccent(
          _settings.theme.id,
          _settings.isDarkMode,
        ),
        onSettingsChanged: _applySettings,
      ),
    ).then((_) => _resetInactivityTimer());
  }

  Future<void> _showTOCSheet() async {
    _hideControlsTimer?.cancel();
    final bookmarks =
        await _progressRepo.getBookmarks(widget.book.hash);
    if (!mounted) return;

    final themeAccent = AdwaitaColors.getThemeAccent(
      _settings.theme.id,
      _settings.isDarkMode,
    );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ReaderTOCSheet(
        book: widget.book,
        toc: _tableOfContents,
        bookmarks: bookmarks,
        currentLocation: _currentLocation,
        accentColor: themeAccent,
        pageNumberSource: _settings.pageNumberSource,
        onPageNumberSourceChanged: (source) {
          _applySettings(_settings.copyWith(pageNumberSource: source));
        },
        onChapterSelected: (href) => _engine.goToTarget(href),
        onDeleteBookmark: (b) async {
          await _progressRepo.deleteBookmark(widget.book.hash, b.cfi);
          _checkBookmarkStatus();
        },
      ),
    ).then((_) => _resetInactivityTimer());
  }

  void _showReaderMenuSheet() {
    _hideControlsTimer?.cancel();
    final themeAccent = AdwaitaColors.getThemeAccent(
      _settings.theme.id,
      _settings.isDarkMode,
    );

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(ctx).viewInsets.bottom,
        ),
        child: StatefulBuilder(
          builder: (context, setSheetState) {
            return FloatingReaderMenu(
              brightness: _brightness,
              onBrightnessChanged: (val) {
                setSheetState(() {});
                setState(() => _brightness = val);
              },
              currentFontSize: _settings.fontSize,
              accentColor: themeAccent,
              onFontSizeChanged: (newSize) {
                setSheetState(() {});
                _applySettings(_settings.copyWith(fontSize: newSize));
              },
              isStayAwake: _settings.stayAwake,
              onToggleStayAwake: () {
                setSheetState(() {});
                _toggleStayAwake();
              },
              progressPercentage:
                  (_currentLocation?.percentage ?? widget.book.percentage),
              progressLabel: _currentLocation != null
                  ? (_currentLocation!.totalLocations != null &&
                          _currentLocation!.totalLocations! > 0
                      ? 'Page ${_currentLocation!.currentLocation ?? 1} of ${_currentLocation!.totalLocations}  •  ${_currentLocation!.percentage.round()}%'
                      : '${_currentLocation!.percentage.round()}%')
                  : '${widget.book.percentage.round()}%',
              onScrubPercentage: (val) => _engine.goToPercentage(val),
              onPrevPage: () => _engine.previousPage(),
              onNextPage: () => _engine.nextPage(),
              onClose: () => Navigator.of(ctx).pop(),
              onOpenTOC: () {
                Navigator.of(ctx).pop();
                _openTOC();
              },
              onOpenSearch: () {
                Navigator.of(ctx).pop();
                _openSearch();
              },
              onStartTTS: () {
                Navigator.of(ctx).pop();
                _startTts();
              },
              onOpenLayout: () {
                Navigator.of(ctx).pop();
                _showLayoutSheet();
              },
              onOpenThemeCustomize: () {
                Navigator.of(ctx).pop();
                _openAppearance();
              },
              onOpenAppearance: () {
                Navigator.of(ctx).pop();
                _openAppearance();
              },
              isOrientationLocked: _isOrientationLocked,
              onToggleOrientation: () {
                setSheetState(() {});
                _toggleOrientationLock();
              },
              progressDisplayType: _settings.progressDisplayType,
              onProgressDisplayTypeChanged: (type) {
                setSheetState(() {});
                setState(() =>
                    _settings = _settings.copyWith(progressDisplayType: type));
                _progressRepo
                    .saveBookSettings(widget.book.hash, _settings);
              },
              progressDisplayLocation: _settings.progressDisplayLocation,
              onProgressDisplayLocationChanged: (loc) {
                setSheetState(() {});
                setState(() => _settings =
                    _settings.copyWith(progressDisplayLocation: loc));
                _progressRepo
                    .saveBookSettings(widget.book.hash, _settings);
              },
              currentTheme: _settings.theme,
              isDarkMode: _settings.isDarkMode,
              onThemeChanged: (newTheme, isDark) {
                setSheetState(() {});
                _applySettings(_settings.copyWith(
                  theme: newTheme,
                  isDarkMode: isDark,
                ));
              },
              currentFontFamily: _settings.fontFamily,
              onFontFamilyChanged: (fam) {
                setSheetState(() {});
                _applySettings(_settings.copyWith(fontFamily: fam));
              },
              overridePublisherFont: _settings.overridePublisherFont,
              onOverridePublisherFontChanged: (val) {
                setSheetState(() {});
                _applySettings(
                    _settings.copyWith(overridePublisherFont: val));
              },
              fontWeight: _settings.fontWeight,
              onFontWeightChanged: (w) {
                setSheetState(() {});
                _applySettings(_settings.copyWith(fontWeight: w));
              },
              lineHeight: _settings.lineHeight,
              onLineHeightChanged: (lh) {
                setSheetState(() {});
                _applySettings(_settings.copyWith(lineHeight: lh));
              },
              fullJustification: _settings.fullJustification,
              onFullJustificationChanged: (just) {
                setSheetState(() {});
                _applySettings(_settings.copyWith(fullJustification: just));
              },
              hyphenation: _settings.hyphenation,
              onHyphenationChanged: (hyph) {
                setSheetState(() {});
                _applySettings(_settings.copyWith(hyphenation: hyph));
              },
              pageFlipping: _settings.pageFlipping,
              onPageFlippingChanged: (flip) {
                setSheetState(() {});
                _applySettings(_settings.copyWith(pageFlipping: flip));
              },
              showPageSlider: _settings.showPageSlider,
              onShowPageSliderChanged: (val) {
                setSheetState(() {});
                setState(
                    () => _settings = _settings.copyWith(
                          showPageSlider: val,
                          showPageSliderExplicit: true,
                        ));
                _progressRepo
                    .saveBookSettings(widget.book.hash, _settings);
              },
              quickActionsBar: _settings.quickActionsBar,
              onQuickActionsBarChanged: (val) {
                setSheetState(() {});
                setState(() =>
                    _settings = _settings.copyWith(quickActionsBar: val));
                _progressRepo
                    .saveBookSettings(widget.book.hash, _settings);
              },
            );
          },
        ),
      ),
    ).then((_) => _resetInactivityTimer());
  }

  void _performSearch(String query, bool matchCase) {
    _searchSubscription?.cancel();
    _searchSectionsNotifier.value = [];
    _allSearchMatches.clear();
    _totalMatchesNotifier.value = 0;
    _currentSearchMatchIndex = -1;
    _currentSearchQuery = query;
    _matchCase = matchCase;
    _isSearchingNotifier.value = true;

    _searchSubscription = _engine
        .search(query, matchCase: matchCase)
        .listen(
      (section) {
        if (!mounted) return;
        final currentSections =
            List<SearchSection>.from(_searchSectionsNotifier.value)
              ..add(section);
        _searchSectionsNotifier.value = currentSections;
        _allSearchMatches.addAll(section.subitems);
        _totalMatchesNotifier.value = _allSearchMatches.length;
      },
      onError: (_) {
        if (mounted) _isSearchingNotifier.value = false;
      },
      onDone: () {
        if (mounted) _isSearchingNotifier.value = false;
      },
    );
  }

  void _clearSearch() {
    _searchSubscription?.cancel();
    _searchSubscription = null;
    _searchSectionsNotifier.value = [];
    _allSearchMatches.clear();
    _totalMatchesNotifier.value = 0;
    _currentSearchMatchIndex = -1;
    _currentSearchQuery = '';
    _isSearchingNotifier.value = false;
    _engine.clearSearch();
  }

  void _exitSearch() {
    _clearSearch();
    setState(() {
      _isSearchActive = false;
      _showControls = true;
    });
    _resetInactivityTimer();
  }

  void _onSelectSearchMatch(SearchResultItem match, int globalIndex) {
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
    setState(() {
      _currentSearchMatchIndex = globalIndex;
      _isSearchActive = true;
      _showControls = false;
    });
    _engine.goToTarget(match.cfi);
  }

  void _goToPrevSearchMatch() {
    if (_allSearchMatches.isEmpty) return;
    int newIdx = _currentSearchMatchIndex - 1;
    if (newIdx < 0) newIdx = _allSearchMatches.length - 1;
    setState(() => _currentSearchMatchIndex = newIdx);
    _engine.goToTarget(_allSearchMatches[newIdx].cfi);
  }

  void _goToNextSearchMatch() {
    if (_allSearchMatches.isEmpty) return;
    int newIdx = _currentSearchMatchIndex + 1;
    if (newIdx >= _allSearchMatches.length) newIdx = 0;
    setState(() => _currentSearchMatchIndex = newIdx);
    _engine.goToTarget(_allSearchMatches[newIdx].cfi);
  }

  void _showSearchSheet() {
    _hideControlsTimer?.cancel();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ReaderSearchSheet(
        initialQuery: _currentSearchQuery,
        initialMatchCase: _matchCase,
        sectionsNotifier: _searchSectionsNotifier,
        isSearchingNotifier: _isSearchingNotifier,
        totalMatchesNotifier: _totalMatchesNotifier,
        onSearch: _performSearch,
        onClear: _clearSearch,
        onSelectMatch: _onSelectSearchMatch,
      ),
    ).then((_) => _resetInactivityTimer());
  }

  Widget _buildFloatingSearchBar(FoliateThemeColors colors) {
    final hasMatches = _allSearchMatches.isNotEmpty;
    final matchLabel = hasMatches
        ? 'Match ${_currentSearchMatchIndex + 1} of ${_allSearchMatches.length}'
        : (_isSearchingNotifier.value ? 'Searching...' : 'No matches');

    return Material(
      elevation: 8,
      borderRadius: BorderRadius.circular(24),
      color: colors.headerBar.withValues(alpha: 0.96),
      child: Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: colors.border),
        ),
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.close_rounded, size: 20),
              tooltip: 'Exit search',
              onPressed: _exitSearch,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                matchLabel,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            IconButton(
              icon: const Icon(Icons.chevron_left_rounded, size: 22),
              tooltip: 'Previous match',
              onPressed: hasMatches ? _goToPrevSearchMatch : null,
            ),
            IconButton(
              icon: const Icon(Icons.chevron_right_rounded, size: 22),
              tooltip: 'Next match',
              onPressed: hasMatches ? _goToNextSearchMatch : null,
            ),
            IconButton(
              icon: const Icon(Icons.list_rounded, size: 20),
              tooltip: 'All results',
              onPressed: _showSearchSheet,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<FoliateThemeColors>() ??
        FoliateThemeColors.dark;
    final themeAccent = AdwaitaColors.getThemeAccent(
      _settings.theme.id,
      _settings.isDarkMode,
    );
    final readerBg = AdwaitaColors.getReaderBgColor(
      _settings.theme.id,
      _settings.isDarkMode,
    );
    final readerFg = AdwaitaColors.getReaderFgColor(
      _settings.theme.id,
      _settings.isDarkMode,
    );

    final isWide = MediaQuery.of(context).size.width >= 850;
    final showSidePanel =
        isWide && _activeSidePanel != ReaderSidePanelType.none;

    final readerStack = Stack(
      fit: StackFit.expand,
      children: [
        // Engine-agnostic reading viewport
        Positioned.fill(
          child: _engine.buildView(context),
        ),

        // Desktop Open Sidebar Button when sidebar is collapsed
        if (isWide && !showSidePanel)
          Positioned(
            top: 12 + MediaQuery.of(context).padding.top,
            left: 16,
            child: IconButton(
              icon: Icon(
                Icons.menu_rounded,
                color: readerFg.withValues(alpha: 0.75),
                size: 22,
              ),
              tooltip: 'Sidebar (Ctrl+T)',
              onPressed: () {
                setState(() => _activeSidePanel = ReaderSidePanelType.toc);
              },
            ),
          ),

        // In-App Software Brightness Dimming Overlay
        if (_brightness < 1.0)
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                color: Colors.black.withValues(
                  alpha: ((1.0 - _brightness) * 0.85).clamp(0.0, 0.9),
                ),
              ),
            ),
          ),

        // Top Center Chapter Title (Mobile only when controls are hidden)
        if (!isWide && !_showControls && !_isSearchActive)
          Positioned(
            top: 14 + MediaQuery.of(context).padding.top,
            left: 28,
            right: 28,
            child: Center(
              child: Text(
                _formatHeaderTitle(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: readerFg.withValues(alpha: 0.65),
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ),

        // Minimal Reading Page Number (Mobile only when controls are hidden)
        if (!isWide && !_showControls && !_isSearchActive && !_isTtsActive)
          Positioned(
            bottom: 12 + MediaQuery.of(context).padding.bottom,
            left: 0,
            right: 0,
            child: Center(
              child: Text(
                _currentLocation?.currentLocation != null
                    ? '${_currentLocation!.currentLocation}'
                    : '${(_currentLocation?.percentage ?? widget.book.percentage).round()}%',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: readerFg.withValues(alpha: 0.7),
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ),

        // Chapter / Book Progress Metric in Top Center (Mobile only when controls are visible)
        if (!isWide && _showControls && !_isSearchActive)
          ReaderProgressIndicator(
            location: _currentLocation,
            percentage: _currentLocation?.percentage ?? widget.book.percentage,
            displayType:
                _settings.progressDisplayType == ProgressDisplayType.pageNumber
                    ? ProgressDisplayType.pagesLeftInChapter
                    : _settings.progressDisplayType,
            displayLocation: ProgressDisplayLocation.topCenter,
            accentColor: themeAccent,
            onCycleDisplayType: () {
              final nextType = _settings.progressDisplayType.next();
              setState(() =>
                  _settings = _settings.copyWith(progressDisplayType: nextType));
              _progressRepo
                  .saveBookSettings(widget.book.hash, _settings);
            },
          ),

        // Floating In-Reader Search Stepper Bar
        if (_isSearchActive)
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            left: 16,
            right: 16,
            child: _buildFloatingSearchBar(colors),
          ),

        // Top Right Close Button (Mobile only)
        if (!isWide && _showControls && !_isSearchActive)
          ReaderCloseButton(
            onClose: () => Navigator.of(context).pop(),
            accentColor: themeAccent,
          ),

        // Animated Silk Ribbon Bookmark
        if (!isWide && !_showControls && _isBookmarked)
          SilkRibbonBookmark(
            isBookmarked: _isBookmarked,
            onToggle: _toggleBookmark,
          ),

        // Bottom Center Page Metric (Mobile only when controls are visible)
        if (!isWide && _showControls && !_isSearchActive && !_isTtsActive)
          Positioned(
            bottom: 16 + MediaQuery.of(context).padding.bottom,
            left: 64,
            right: 64,
            child: Center(
              child: Text(
                _currentLocation != null &&
                        _currentLocation!.currentLocation != null &&
                        _currentLocation!.totalLocations != null &&
                        _currentLocation!.totalLocations! > 0
                    ? '${_currentLocation!.currentLocation} of ${_currentLocation!.totalLocations}'
                    : '${(_currentLocation?.percentage ?? widget.book.percentage).round()}%',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: readerFg.withValues(alpha: 0.85),
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ),

        // Floating Bottom Page Scrubber Slider (Mobile only)
        if (!isWide &&
            _showControls &&
            !_isSearchActive &&
            _settings.showPageSlider &&
            !_isTtsActive)
          ReaderPageSliderBar(
            progressPercentage:
                (_currentLocation?.percentage ?? widget.book.percentage),
            location: _currentLocation,
            toc: _tableOfContents,
            accentColor: themeAccent,
            onScrubPercentage: (val) {
              _resetInactivityTimer();
              _engine.goToPercentage(val);
            },
            onPrevPage: () {
              _resetInactivityTimer();
              _engine.previousPage();
            },
            onNextPage: () {
              _resetInactivityTimer();
              _engine.nextPage();
            },
          ),

        // Floating Action Capsule (Mobile only)
        if (!isWide &&
            _showControls &&
            !_isSearchActive &&
            _selectedText == null &&
            !_isTtsActive)
          Positioned(
            bottom: 12 + MediaQuery.of(context).padding.bottom,
            right: 18,
            child: FloatingReaderCapsule(
              accentColor: themeAccent,
              onTap: _showReaderMenuSheet,
            ),
          ),

        // Desktop Bottom Reading Scrubber
        if (isWide)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: AnimatedSlide(
              offset: (_isHoveringBottom || _isScrubberPopoverOpen)
                  ? Offset.zero
                  : const Offset(0, 1.05),
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              child: DesktopReadingScrubber(
                location: _currentLocation,
                percentage:
                    _currentLocation?.percentage ?? widget.book.percentage,
                toc: _tableOfContents,
                accentColor: themeAccent,
                readerFg: readerFg,
                readerBg: readerBg,
                isTtsActive: _isTtsActive,
                onPrevPage: () {
                  _resetInactivityTimer();
                  _engine.previousPage();
                },
                onNextPage: () {
                  _resetInactivityTimer();
                  _engine.nextPage();
                },
                onUndo: () => _engine.historyBack(),
                onRedo: () => _engine.historyForward(),
                onScrubPercentage: (val) {
                  _resetInactivityTimer();
                  _engine.goToPercentage(val);
                },
                onToggleTts: _toggleTts,
                onFirstSection: _navigateToFirstSection,
                onPrevSection: () => _navigateSection(-1),
                onNextSection: () => _navigateSection(1),
                onLastSection: _navigateToLastSection,
                onLocationSubmitted: (loc) => _engine.goToLocation(loc),
                onPopoverVisibilityChanged: (isOpen) {
                  setState(() => _isScrubberPopoverOpen = isOpen);
                },
              ),
            ),
          ),

        // Floating Audio Control Bar (TTS Narration)
        if (_isTtsActive)
          Positioned(
            bottom: 12 + MediaQuery.of(context).padding.bottom,
            left: 12,
            right: 12,
            child: TtsFloatingBar(
              state: _ttsService.state,
              currentIndex: _ttsService.currentIndex,
              totalParagraphs: _ttsService.totalParagraphs,
              speechRate: _ttsService.speechRate,
              chapterTitle: _currentLocation?.sectionTitle,
              accentColor: themeAccent,
              isDarkMode: _settings.isDarkMode,
              onPlayPause: () {
                if (_ttsService.isPlaying) {
                  _ttsService.pause();
                } else {
                  _ttsService.play();
                }
              },
              onPrevious: () => _ttsService.previousParagraph(),
              onNext: () => _ttsService.nextParagraph(),
              onCycleSpeed: () => _ttsService.cycleSpeechRate(),
              onClose: _stopTts,
            ),
          ),

        // Contextual Selection Annotation Bar
        if (_selectedText != null)
          Positioned(
            bottom: 24,
            left: 0,
            right: 0,
            child: ReaderAnnotationBar(
              selectedText: _selectedText!,
              cfi: _selectedCfi,
              bookTitle: widget.book.title,
              author: widget.book.author,
              coverUri: widget.book.coverUri,
              onBeforeAction: () {
                _engine.clearSelection();
                if (mounted) {
                  setState(() {
                    _activeSelection = null;
                    _selectedText = null;
                    _selectedCfi = null;
                  });
                }
              },
              onSave: (cfi, color, note) async {
                final now = DateTime.now().millisecondsSinceEpoch;
                final sel = _activeSelection;
                final annotation = Annotation(
                  id: const Uuid().v4(),
                  bookHash: widget.book.hash,
                  cfi: cfi,
                  chapterIndex:
                      sel?.chapterIndex ?? _currentLocation?.chapterIndex,
                  charOffset:
                      sel?.startCharOffset ?? _currentLocation?.charOffset,
                  text: _selectedText!,
                  quotePrefix: sel?.quotePrefix,
                  quoteSuffix: sel?.quoteSuffix,
                  note: note,
                  color: color,
                  createdAt: now,
                  updatedAt: now,
                );
                await _progressRepo.saveAnnotation(annotation);
                await _engine.addAnnotation(annotation);
                await _engine.clearSelection();
                if (mounted) {
                  setState(() {
                    _activeSelection = null;
                    _selectedText = null;
                    _selectedCfi = null;
                  });
                  _reloadAnnotations();
                }
              },
              onDismiss: () {
                _engine.clearSelection();
                if (mounted) {
                  setState(() {
                    _activeSelection = null;
                    _selectedText = null;
                    _selectedCfi = null;
                  });
                }
              },
            ),
          ),

        // Engine Error View
        if (_engineError != null)
          _buildEngineErrorView(colors, readerBg, readerFg, themeAccent),

        // Full-screen Loading Overlay
        if (!_isReady && _engineError == null)
          Container(
            color: readerBg,
            child: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircularProgressIndicator(
                    valueColor: AlwaysStoppedAnimation<Color>(themeAccent),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Opening book...',
                    style: TextStyle(
                      fontSize: 13,
                      color: readerFg.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );

    final body = showSidePanel
        ? Row(
            children: [
              ReaderSidebarPanel(
                panelType: _activeSidePanel,
                book: widget.book,
                toc: _tableOfContents,
                currentLocation: _currentLocation,
                onChapterSelected: (href) {
                  _resetInactivityTimer();
                  _engine.goToTarget(href);
                },
                searchSectionsNotifier: _searchSectionsNotifier,
                isSearchingNotifier: _isSearchingNotifier,
                totalMatchesNotifier: _totalMatchesNotifier,
                onSearch: _performSearch,
                onClearSearch: _clearSearch,
                onSelectSearchMatch: _onSelectSearchMatch,
                settings: _settings,
                onSettingsChanged: _applySettings,
                bookmarks: _bookmarks,
                onSelectBookmark: (b) {
                  _resetInactivityTimer();
                  _engine.goToTarget(b.cfi);
                },
                onDeleteBookmark: (b) async {
                  await _progressRepo
                      .deleteBookmark(widget.book.hash, b.cfi);
                  _reloadBookmarks();
                  _checkBookmarkStatus();
                },
                annotations: _annotations,
                onSelectAnnotation: (ann) {
                  _resetInactivityTimer();
                  _engine.goToTarget(ann.cfi);
                },
                onDeleteAnnotation: (ann) async {
                  await _progressRepo
                      .deleteAnnotation(widget.book.hash, ann.cfi);
                  await _engine.deleteAnnotation(ann.cfi);
                  _reloadAnnotations();
                },
                onClose: () {
                  setState(() => _activeSidePanel = ReaderSidePanelType.none);
                },
                onBackToLibrary: () => Navigator.of(context).pop(),
                onPanelTypeChanged: (type) {
                  setState(() => _activeSidePanel = type);
                },
              ),
              Expanded(child: readerStack),
            ],
          )
        : readerStack;

    final interactiveBody = MouseRegion(
      onHover: (event) {
        if (!isWide) return;
        final screenHeight = MediaQuery.of(context).size.height;
        final isNearBottom = (screenHeight - event.position.dy) <= 75;
        if (isNearBottom != _isHoveringBottom) {
          setState(() => _isHoveringBottom = isNearBottom);
        }
      },
      onExit: (_) {
        if (_isHoveringBottom) {
          setState(() => _isHoveringBottom = false);
        }
      },
      child: body,
    );

    return Shortcuts(
      shortcuts: FoliateShortcuts.readerShortcuts,
      child: Actions(
        actions: <Type, Action<Intent>>{
          PageForwardIntent: CallbackAction<PageForwardIntent>(
            onInvoke: (_) {
              _resetInactivityTimer();
              _engine.nextPage();
              return null;
            },
          ),
          PageBackwardIntent: CallbackAction<PageBackwardIntent>(
            onInvoke: (_) {
              _resetInactivityTimer();
              _engine.previousPage();
              return null;
            },
          ),
          OpenSearchIntent: CallbackAction<OpenSearchIntent>(
            onInvoke: (_) {
              _openSearch();
              return null;
            },
          ),
          OpenTOCIntent: CallbackAction<OpenTOCIntent>(
            onInvoke: (_) {
              _openTOC();
              return null;
            },
          ),
          ToggleBookmarkIntent: CallbackAction<ToggleBookmarkIntent>(
            onInvoke: (_) {
              _toggleBookmark();
              return null;
            },
          ),
          OpenAppearanceIntent: CallbackAction<OpenAppearanceIntent>(
            onInvoke: (_) {
              _openAppearance();
              return null;
            },
          ),
          IncreaseFontSizeIntent: CallbackAction<IncreaseFontSizeIntent>(
            onInvoke: (_) {
              final nextSize = (_settings.fontSize + 1.0).clamp(10.0, 48.0);
              _applySettings(_settings.copyWith(fontSize: nextSize));
              return null;
            },
          ),
          DecreaseFontSizeIntent: CallbackAction<DecreaseFontSizeIntent>(
            onInvoke: (_) {
              final nextSize = (_settings.fontSize - 1.0).clamp(10.0, 48.0);
              _applySettings(_settings.copyWith(fontSize: nextSize));
              return null;
            },
          ),
          DismissOrEscapeIntent: CallbackAction<DismissOrEscapeIntent>(
            onInvoke: (_) {
              if (_activeSidePanel != ReaderSidePanelType.none) {
                setState(() => _activeSidePanel = ReaderSidePanelType.none);
              } else if (_isSearchActive) {
                _exitSearch();
              } else if (_showControls) {
                setState(() => _showControls = false);
              } else {
                Navigator.of(context).pop();
              }
              return null;
            },
          ),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            backgroundColor: readerBg,
            body: interactiveBody,
          ),
        ),
      ),
    );
  }

  Widget _buildEngineErrorView(
    FoliateThemeColors colors,
    Color readerBg,
    Color readerFg,
    Color themeAccent,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      color: readerBg,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Card(
              color: scheme.surface,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: scheme.error.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.error_outline_rounded,
                        color: scheme.error,
                        size: 30,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Unable to Open Book',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _engineError ?? 'Unknown reader error.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: scheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 24),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('Close'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonal(
                          onPressed: () {
                            setState(() {
                              _engineError = null;
                              _isReady = false;
                            });
                            _startWatchdogTimer();
                            _openBookWithCurrentEngine();
                          },
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
