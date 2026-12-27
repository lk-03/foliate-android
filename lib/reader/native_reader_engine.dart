import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../components/reader_hud_controls.dart';
import '../models/models.dart';
import '../services/book_progress_repository.dart';
import '../theme/adwaita_colors.dart';
import '../utils/layout_helper.dart';
import 'native/epub_block_parser.dart';
import 'native/epub_cfi_codec.dart';
import 'native/epub_isolate_loader.dart';
import 'native/native_page_view.dart';
import 'native/native_paginator.dart';
import 'reader_engine.dart';

/// Canonical alias matching the design spec name.
typedef NativeReaderEngine = NativeFlutterReaderEngine;

/// Pure-Flutter [ReaderEngine] powered by a background worker [Isolate] for
/// EPUB extraction, a scoped CSS & semantic block AST parser, progressive
/// `TextPainter` layout pagination, and crisp slide / cross-fade / scroll viewports.
class NativeFlutterReaderEngine implements ReaderEngine {
  final _stateController = StreamController<ReaderEngineState>.broadcast();
  final _errorController = StreamController<String>.broadcast();
  final _locationController = StreamController<ReadingLocation>.broadcast();
  final _tocController = StreamController<List<TOCItem>>.broadcast();
  final _selectionController =
      StreamController<ReaderTextSelection?>.broadcast();
  final _annotationTapController = StreamController<String>.broadcast();
  final _toggleControlsController = StreamController<void>.broadcast();
  final _renderVersion = ValueNotifier<int>(0);

  ReaderEngineState _state = ReaderEngineState.idle;
  String? _errorMessage;
  ReadingLocation? _currentLocation;
  List<TOCItem> _tableOfContents = const [];
  ReaderSettings _settings = const ReaderSettings();

  EpubIsolateLoader? _loader;
  String _bookHash = '';
  int _sessionGeneration = 0;
  Completer<void>? _paginationYieldCompleter;
  Timer? _paginationYieldTimer;

  final Map<int, EpubParsedChapter> _parsedChapters = {};
  final Map<String, String> _cssCache = {};
  final NativePageMapCache _pageCache = NativePageMapCache();
  final Map<int, ChapterPageLayout> _activeLayouts = {};

  Size _lastContentSize = const Size(360, 620);
  bool _isWideViewport = false;
  bool _isSpreadViewport = false;
  int _currentSpineIndex = 0;
  int _currentPageInChapter = 0;
  int _currentCharOffset = 0;
  bool _hasCompletedFullPagination = false;

  PageController? _singlePageController;
  PageController? _spreadPageController;
  final ScrollController _verticalScrollController = ScrollController();
  bool _isTurningPage = false;
  bool _ignorePageChanged = false;
  bool _hasActiveSelection = false;
  int _selectionClearEpoch = 0;
  final ValueNotifier<bool> _selectionLockNotifier = ValueNotifier<bool>(false);
  bool _didInitialScrollRestore = false;

  void _setSelectionActive(bool active) {
    _hasActiveSelection = active;
    if (_selectionLockNotifier.value != active) {
      _selectionLockNotifier.value = active;
    }
  }

  final Map<String, Annotation> _annotationsByCfi = {};
  String? _activeSearchQuery;
  bool _searchMatchCase = false;
  String? _highlightedTtsBlockId;
  bool _searchCancelled = false;

  // Jump history stack storing (spineIndex, charOffset)
  final List<({int spineIndex, int charOffset})> _navHistory = [];
  int _navHistoryIndex = -1;
  bool _isNavigatingHistory = false;

  @override
  String get engineName => 'native';

  @override
  ReaderEngineState get state => _state;

  @override
  Stream<ReaderEngineState> get stateStream => _stateController.stream;

  @override
  String? get errorMessage => _errorMessage;

  @override
  Stream<String> get errorStream => _errorController.stream;

  @override
  ReadingLocation? get currentLocation => _currentLocation;

  @override
  Stream<ReadingLocation> get locationStream => _locationController.stream;

  @override
  List<TOCItem> get tableOfContents => _tableOfContents;

  @override
  Stream<List<TOCItem>> get tocStream => _tocController.stream;

  @override
  ReaderSettings get settings => _settings;

  @override
  Stream<ReaderTextSelection?> get selectionStream => _selectionController.stream;

  @override
  Stream<String> get annotationTapStream => _annotationTapController.stream;

  @override
  Stream<void> get toggleControlsStream => _toggleControlsController.stream;

  void _setState(ReaderEngineState next) {
    if (_state == ReaderEngineState.disposed || _state == next) return;
    _state = next;
    if (!_stateController.isClosed) {
      _stateController.add(next);
    }
  }

  void _notifyRender() {
    if (_state != ReaderEngineState.disposed) {
      _renderVersion.value++;
    }
  }

  @override
  Future<void> openBook(
    ReaderBookSource source, {
    String? initialCfi,
    ReaderSettings? initialSettings,
    List<Annotation> initialAnnotations = const [],
  }) async {
    if (_state == ReaderEngineState.disposed) return;

    final gen = ++_sessionGeneration;
    _setState(ReaderEngineState.loading);
    _errorMessage = null;
    _bookHash = source.book.hash;
    if (initialSettings != null) {
      _settings = initialSettings;
    }

    _annotationsByCfi.clear();
    for (final a in initialAnnotations) {
      _annotationsByCfi[a.cfi] = a;
    }

    await _loader?.dispose();
    _loader = null;
    _parsedChapters.clear();
    _cssCache.clear();
    _activeLayouts.clear();
    _pageCache.clear();
    _hasCompletedFullPagination = false;
    _didInitialScrollRestore = false;

    try {
      final loader = await EpubIsolateLoader.open(
        bookHash: source.book.hash,
        filePath: source.book.filePath,
        bytes: source.bytes,
      );
      if (gen != _sessionGeneration || _state == ReaderEngineState.disposed) {
        await loader.dispose();
        return;
      }
      _loader = loader;

      if (loader.metadata.isFixedLayout) {
        _errorMessage =
            'Fixed-layout EPUB detected; hand off to WebView engine.';
        _setState(ReaderEngineState.error);
        return;
      }

      if (loader.metadata.spine.isEmpty) {
        _errorMessage = 'No readable chapters found in EPUB spine.';
        _setState(ReaderEngineState.error);
        return;
      }

      _tableOfContents = List.unmodifiable(
        loader.metadata.toc.isNotEmpty
            ? loader.metadata.toc
            : loader.metadata.spine
                .map((s) => TOCItem(label: 'Chapter ${s.index + 1}', href: s.href))
                .toList(),
      );

      // Resolve starting anchor: prioritize explicit initialCfi over potentially stale Book fields
      final hasExplicitCfi =
          initialCfi != null && initialCfi.trim().isNotEmpty;
      final targetRawCfi = hasExplicitCfi ? initialCfi : source.book.cfi;
      final hint = BookProgressRecord.parseAnchorHint(targetRawCfi);
      var targetSpine = (hasExplicitCfi ? hint.chapterIndex : null) ??
          source.book.chapterIndex ??
          hint.chapterIndex ??
          0;
      var targetOffset = (hasExplicitCfi ? hint.charOffset : null) ??
          source.book.charOffset ??
          hint.charOffset ??
          0;

      if (hint.spineRef != null) {
        targetSpine = _findSpineIndexForHref(hint.spineRef!) ?? targetSpine;
      } else if (targetRawCfi == null && source.book.percentage > 0) {
        targetSpine = _estimateSpineForPercentage(source.book.percentage);
      }

      targetSpine = targetSpine.clamp(0, loader.metadata.spine.length - 1);
      final chapter = await _ensureChapterParsed(targetSpine);
      if (gen != _sessionGeneration || _state == ReaderEngineState.disposed) {
        return;
      }

      if (chapter != null && targetRawCfi != null && targetRawCfi.isNotEmpty) {
        final resolved = EpubCfiCodec.resolveInChapter(
          chapter: chapter,
          cfi: targetRawCfi,
          charOffset: targetOffset,
        );
        targetOffset = resolved.charOffset;
      }

      _currentSpineIndex = targetSpine;
      _currentCharOffset = targetOffset;
      _ensureChapterLayout(targetSpine, _lastContentSize);

      final layout = _activeLayouts[targetSpine];
      if (layout != null && layout.pages.isNotEmpty) {
        if (targetRawCfi == null && source.book.percentage > 0) {
          _currentPageInChapter = _estimatePageInChapterForGlobalPct(
            targetSpine,
            source.book.percentage,
            layout.pages.length,
          );
        } else {
          _currentPageInChapter = _findPageIndexForCharOffset(layout, targetOffset);
        }
      } else {
        _currentPageInChapter = 0;
      }

      _resetPageControllers();

      _setState(ReaderEngineState.ready);
      if (!_tocController.isClosed) {
        _tocController.add(_tableOfContents);
      }
      _emitCurrentLocation();
      _notifyRender();

      unawaited(_runProgressivePagination(gen, _lastContentSize));
    } catch (e) {
      _errorMessage = 'Failed to open EPUB natively: $e';
      _setState(ReaderEngineState.error);
    }
  }

  Future<EpubParsedChapter?> _ensureChapterParsed(int spineIndex) async {
    final existing = _parsedChapters[spineIndex];
    if (existing != null) return existing;

    final loader = _loader;
    if (loader == null ||
        spineIndex < 0 ||
        spineIndex >= loader.metadata.spine.length) {
      return null;
    }

    final spineItem = loader.metadata.spine[spineIndex];
    final html = await loader.loadChapterHtml(spineIndex);
    if (html == null) return null;

    final cssPaths = EpubBlockParser.extractLinkedStylesheetPaths(
      html,
      spineItem.archivePath,
    );
    final externalCss = <String>[];
    for (final cssPath in cssPaths) {
      var cssText = _cssCache[cssPath];
      if (cssText == null) {
        final cssBytes = await loader.loadAssetBytes(cssPath);
        if (cssBytes != null) {
          cssText = String.fromCharCodes(cssBytes);
          _cssCache[cssPath] = cssText;
        }
      }
      if (cssText != null) externalCss.add(cssText);
    }

    final tocTitle = _findTocLabelForHref(spineItem.href);
    final parsed = await EpubBlockParser.parseInBackground(
      spineIndex: spineIndex,
      rawHtml: html,
      href: spineItem.href,
      archivePath: spineItem.archivePath,
      defaultTitle: tocTitle ?? 'Chapter ${spineIndex + 1}',
      externalStylesheets: externalCss,
    );
    _parsedChapters[spineIndex] = parsed;
    return parsed;
  }

  ChapterPageLayout? _ensureChapterLayout(int spineIndex, Size contentSize) {
    final chapter = _parsedChapters[spineIndex];
    if (chapter == null) return null;

    final key = PageLayoutKey.from(
      bookHash: _bookHash,
      spineIndex: spineIndex,
      settings: _settings,
      contentSize: contentSize,
    );

    final cached = _pageCache.get(key);
    if (cached != null) {
      _activeLayouts[spineIndex] = cached;
      return cached;
    }

    final readerFg = AdwaitaColors.getReaderFgColor(
      _settings.theme.id,
      _settings.isDarkMode,
    );
    final accent = AdwaitaColors.getThemeAccent(
      _settings.theme.id,
      _settings.isDarkMode,
    );

    final layout = NativePaginator.paginateChapter(
      chapter: chapter,
      settings: _settings,
      contentSize: contentSize,
      textColor: readerFg,
      accentColor: accent,
    );
    _pageCache.put(key, layout);
    _activeLayouts[spineIndex] = layout;
    return layout;
  }

  Future<void> _runProgressivePagination(int generation, Size contentSize) async {
    final loader = _loader;
    if (loader == null) return;
    final total = loader.metadata.spine.length;

    // Order outward from current spine index so adjacent chapters are ready first
    final order = <int>[];
    for (var delta = 0; delta < total; delta++) {
      final forward = _currentSpineIndex + delta;
      final backward = _currentSpineIndex - delta;
      if (forward < total && !order.contains(forward)) order.add(forward);
      if (backward >= 0 && !order.contains(backward)) order.add(backward);
    }

    final sliceWatch = Stopwatch()..start();
    var needsEarlySync = false;

    for (var i = 0; i < order.length; i++) {
      final idx = order[i];
      if (generation != _sessionGeneration ||
          _state == ReaderEngineState.disposed) {
        return;
      }
      await _ensureChapterParsed(idx);
      if (generation != _sessionGeneration ||
          _state == ReaderEngineState.disposed) {
        return;
      }
      _ensureChapterLayout(idx, contentSize);
      if (idx < _currentSpineIndex) {
        needsEarlySync = true;
      }

      // Yield when exceeding a ~5ms UI-thread budget so frame input & scrolling
      // stay responsive on mobile devices during background pagination.
      if (sliceWatch.elapsedMilliseconds >= 5) {
        if (needsEarlySync) {
          _syncPageControllersPreservingAttached();
          needsEarlySync = false;
        }
        sliceWatch.reset();
        await _yieldPaginationFrame(const Duration(milliseconds: 2));
      } else if (i % 4 == 3) {
        await _yieldPaginationFrame(Duration.zero);
      }
    }

    if (generation == _sessionGeneration && _state == ReaderEngineState.ready) {
      _hasCompletedFullPagination = true;
      _syncPageControllersPreservingAttached();
      _emitCurrentLocation();
      _notifyRender();
    }
  }

  Future<void> _yieldPaginationFrame(Duration duration) {
    _cancelPaginationYield();
    final completer = Completer<void>();
    _paginationYieldCompleter = completer;
    _paginationYieldTimer = Timer(duration, () {
      if (identical(_paginationYieldCompleter, completer) &&
          !completer.isCompleted) {
        _paginationYieldCompleter = null;
        _paginationYieldTimer = null;
        completer.complete();
      }
    });
    return completer.future;
  }

  void _cancelPaginationYield() {
    _paginationYieldTimer?.cancel();
    _paginationYieldTimer = null;
    final completer = _paginationYieldCompleter;
    _paginationYieldCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  Future<void> _animateOrJumpControllerSafely(
    PageController? controller,
    int targetPage, {
    bool animate = false,
  }) async {
    if (controller == null || !controller.hasClients) return;
    final current = controller.page?.round();
    if (current == targetPage) return;

    final shouldAnimate = animate &&
        _settings.pageAnimationMode == PageAnimationMode.slide &&
        !_settings.reduceAnimation &&
        current != null &&
        (current - targetPage).abs() <= 2;

    _ignorePageChanged = true;
    try {
      if (shouldAnimate) {
        await controller.animateToPage(
          targetPage,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      } else {
        controller.jumpToPage(targetPage);
      }
    } finally {
      _ignorePageChanged = false;
    }
  }

  void _jumpControllerSafely(PageController? controller, int targetPage) {
    if (controller == null || !controller.hasClients) return;
    final current = controller.page?.round();
    if (current == targetPage) return;
    _ignorePageChanged = true;
    try {
      controller.jumpToPage(targetPage);
    } finally {
      _ignorePageChanged = false;
    }
  }

  void _syncPageControllersPreservingAttached() {
    final flat = _flattenedPages();
    final globalIdx = _globalIndexFor(_currentSpineIndex, _currentPageInChapter, flat);

    if (_singlePageController == null) {
      _singlePageController = PageController(initialPage: globalIdx);
    } else if (_singlePageController!.hasClients) {
      _jumpControllerSafely(_singlePageController, globalIdx);
    } else {
      _singlePageController!.dispose();
      _singlePageController = PageController(initialPage: globalIdx);
    }

    final spreadIdx = globalIdx ~/ 2;
    if (_spreadPageController == null) {
      _spreadPageController = PageController(initialPage: spreadIdx);
    } else if (_spreadPageController!.hasClients) {
      _jumpControllerSafely(_spreadPageController, spreadIdx);
    } else {
      _spreadPageController!.dispose();
      _spreadPageController = PageController(initialPage: spreadIdx);
    }
  }

  void _resetPageControllers() {
    final flat = _flattenedPages();
    final globalIdx = _globalIndexFor(_currentSpineIndex, _currentPageInChapter, flat);

    _singlePageController?.dispose();
    _singlePageController = PageController(initialPage: globalIdx);

    final spreadIdx = globalIdx ~/ 2;
    _spreadPageController?.dispose();
    _spreadPageController = PageController(initialPage: spreadIdx);
  }

  List<NativePage> _flattenedPages() {
    final loader = _loader;
    if (loader == null) return const [];
    final out = <NativePage>[];
    for (var i = 0; i < loader.metadata.spine.length; i++) {
      final layout = _activeLayouts[i];
      if (layout != null) {
        out.addAll(layout.pages);
      }
    }
    return out;
  }

  int _globalIndexFor(int spineIndex, int pageInChapter, List<NativePage> flat) {
    if (flat.isEmpty) return 0;
    for (var i = 0; i < flat.length; i++) {
      if (flat[i].spineIndex == spineIndex &&
          flat[i].pageIndexInChapter == pageInChapter) {
        return i;
      }
    }
    for (var i = 0; i < flat.length; i++) {
      if (flat[i].spineIndex >= spineIndex) return i;
    }
    return flat.length - 1;
  }

  void _emitCurrentLocation() {
    final loader = _loader;
    if (loader == null) return;
    final spineCount = loader.metadata.spine.length;
    final currentLayout = _activeLayouts[_currentSpineIndex];
    final chapterPages = currentLayout?.pages ?? const <NativePage>[];
    final safePageIdx = chapterPages.isNotEmpty
        ? _currentPageInChapter.clamp(0, chapterPages.length - 1)
        : 0;
    final activePage =
        chapterPages.isNotEmpty ? chapterPages[safePageIdx] : null;

    if (activePage != null) {
      _currentCharOffset = activePage.startCharOffset;
    }

    final int curLoc;
    final int totalLocs;
    final double fraction;

    if (_hasCompletedFullPagination) {
      final flat = _flattenedPages();
      totalLocs = flat.isNotEmpty ? flat.length : 1;
      final gIdx = _globalIndexFor(_currentSpineIndex, safePageIdx, flat);
      curLoc = gIdx + 1;
      fraction = totalLocs > 1 ? gIdx / (totalLocs - 1) : 0.0;
    } else {
      // Proportional byte-weight estimate while remaining chapters paginate
      final spine = loader.metadata.spine;
      final totalBytes = loader.metadata.totalBytes.clamp(1, 1 << 30);
      var bytesBefore = 0;
      for (var i = 0; i < _currentSpineIndex && i < spine.length; i++) {
        if (spine[i].linear) bytesBefore += spine[i].byteSize;
      }
      final curSpineBytes =
          _currentSpineIndex < spine.length ? spine[_currentSpineIndex].byteSize : 0;
      final chFrac = chapterPages.length > 1
          ? safePageIdx / (chapterPages.length - 1)
          : 0.0;
      fraction =
          ((bytesBefore + curSpineBytes * chFrac) / totalBytes).clamp(0.0, 1.0);
      totalLocs = (totalBytes / 1500).round().clamp(1, 100000);
      curLoc = (fraction * (totalLocs - 1)).round() + 1;
    }

    final chapterTotal = chapterPages.isNotEmpty ? chapterPages.length : 1;
    final chapterCurrent = safePageIdx + 1;

    final cfi = activePage?.cfi ??
        EpubCfiCodec.encode(
          spineIndex: _currentSpineIndex,
          charOffset: _currentCharOffset,
        );

    final loc = ReadingLocation(
      cfi: cfi,
      chapterIndex: _currentSpineIndex,
      charOffset: _currentCharOffset,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      fraction: fraction,
      percentage: fraction * 100.0,
      currentLocation: curLoc,
      totalLocations: totalLocs,
      currentSection: _currentSpineIndex + 1,
      totalSections: spineCount,
      sectionTitle: currentLayout?.chapterTitle ??
          _findTocLabelForHref(loader.metadata.spine[_currentSpineIndex].href) ??
          'Chapter ${_currentSpineIndex + 1}',
      excerpt: activePage?.excerpt,
      chapterCurrentPage: chapterCurrent,
      chapterTotalPages: chapterTotal,
      pagesLeftInChapter: (chapterTotal - chapterCurrent).clamp(0, chapterTotal),
    );

    _currentLocation = loc;
    if (!_locationController.isClosed) {
      _locationController.add(loc);
    }
  }

  void _recordHistoryAnchor() {
    if (_isNavigatingHistory) return;
    final entry =
        (spineIndex: _currentSpineIndex, charOffset: _currentCharOffset);
    if (_navHistoryIndex >= 0 && _navHistoryIndex < _navHistory.length - 1) {
      _navHistory.removeRange(_navHistoryIndex + 1, _navHistory.length);
    }
    if (_navHistory.isEmpty || _navHistory.last != entry) {
      _navHistory.add(entry);
      _navHistoryIndex = _navHistory.length - 1;
    }
  }

  Future<void> _navigateToPosition({
    required int spineIndex,
    int charOffset = 0,
    int? explicitPageInChapter,
    bool animate = false,
  }) async {
    final loader = _loader;
    if (loader == null || loader.metadata.spine.isEmpty) return;

    final targetSpine = spineIndex.clamp(0, loader.metadata.spine.length - 1);
    await _ensureChapterParsed(targetSpine);
    final layout = _ensureChapterLayout(targetSpine, _lastContentSize);
    if (_state == ReaderEngineState.disposed) return;

    _currentSpineIndex = targetSpine;
    _currentCharOffset = charOffset;
    if (_hasActiveSelection) {
      _selectionClearEpoch++;
      _setSelectionActive(false);
    }
    if (layout != null && layout.pages.isNotEmpty) {
      _currentPageInChapter = explicitPageInChapter != null
          ? explicitPageInChapter.clamp(0, layout.pages.length - 1)
          : _findPageIndexForCharOffset(layout, charOffset);
    } else {
      _currentPageInChapter = 0;
    }

    final flat = _flattenedPages();
    final globalIdx =
        _globalIndexFor(_currentSpineIndex, _currentPageInChapter, flat);

    _emitCurrentLocation();
    _notifyRender();

    await Future.wait([
      _animateOrJumpControllerSafely(
        _singlePageController,
        globalIdx,
        animate: animate,
      ),
      _animateOrJumpControllerSafely(
        _spreadPageController,
        globalIdx ~/ 2,
        animate: animate,
      ),
    ]);
  }

  @override
  Future<void> applySettings(ReaderSettings settings) async {
    _settings = settings;
    if (_loader != null && _parsedChapters.containsKey(_currentSpineIndex)) {
      _ensureChapterLayout(_currentSpineIndex, _lastContentSize);
      final layout = _activeLayouts[_currentSpineIndex];
      if (layout != null && layout.pages.isNotEmpty) {
        _currentPageInChapter =
            _findPageIndexForCharOffset(layout, _currentCharOffset);
      }
      _hasCompletedFullPagination = false;
      _syncPageControllersPreservingAttached();
      _emitCurrentLocation();
      _notifyRender();
      unawaited(_runProgressivePagination(++_sessionGeneration, _lastContentSize));
    } else {
      _notifyRender();
    }
  }

  @override
  Future<String?> getCurrentPageText() async {
    final layout = _activeLayouts[_currentSpineIndex];
    if (layout != null && layout.pages.isNotEmpty) {
      final page = layout.pages[
          _currentPageInChapter.clamp(0, layout.pages.length - 1)];
      if (page.excerpt.isNotEmpty) return page.excerpt;
    }
    final ch = _parsedChapters[_currentSpineIndex];
    if (ch != null && ch.plainText.isNotEmpty) {
      return ch.plainText.length > 350
          ? '${ch.plainText.substring(0, 350)}...'
          : ch.plainText;
    }
    return null;
  }

  @override
  Future<void> nextPage() async {
    if (_isTurningPage) return;
    _isTurningPage = true;
    try {
      final loader = _loader;
      if (loader == null) return;

      final layout = _activeLayouts[_currentSpineIndex];
      final step = _isSpreadViewport ? 2 : 1;

      if (layout != null && _currentPageInChapter + step < layout.pages.length) {
        await _navigateToPosition(
          spineIndex: _currentSpineIndex,
          explicitPageInChapter: _currentPageInChapter + step,
          animate: true,
        );
        return;
      }

      if (_currentSpineIndex + 1 < loader.metadata.spine.length) {
        await _navigateToPosition(
          spineIndex: _currentSpineIndex + 1,
          explicitPageInChapter: 0,
          animate: true,
        );
      }
    } finally {
      _isTurningPage = false;
    }
  }

  @override
  Future<void> previousPage() async {
    if (_isTurningPage) return;
    _isTurningPage = true;
    try {
      final step = _isSpreadViewport ? 2 : 1;

      if (_currentPageInChapter - step >= 0) {
        await _navigateToPosition(
          spineIndex: _currentSpineIndex,
          explicitPageInChapter: _currentPageInChapter - step,
          animate: true,
        );
        return;
      }

      if (_currentPageInChapter > 0) {
        await _navigateToPosition(
          spineIndex: _currentSpineIndex,
          explicitPageInChapter: 0,
          animate: true,
        );
        return;
      }

      if (_currentSpineIndex > 0) {
        final prevSpine = _currentSpineIndex - 1;
        await _ensureChapterParsed(prevSpine);
        final prevLayout = _ensureChapterLayout(prevSpine, _lastContentSize);
        final lastPage = prevLayout != null && prevLayout.pages.isNotEmpty
            ? prevLayout.pages.length - 1
            : 0;
        await _navigateToPosition(
          spineIndex: prevSpine,
          explicitPageInChapter: lastPage,
          animate: true,
        );
      }
    } finally {
      _isTurningPage = false;
    }
  }

  @override
  Future<void> goToTarget(String cfiOrHref) async {
    final loader = _loader;
    if (loader == null) return;
    _recordHistoryAnchor();

    if (cfiOrHref.startsWith('epubcfi(')) {
      final parsed = EpubCfiCodec.decode(cfiOrHref);
      if (parsed?.spineIndex != null) {
        final sIdx = parsed!.spineIndex!.clamp(0, loader.metadata.spine.length - 1);
        final chapter = await _ensureChapterParsed(sIdx);
        var offset = parsed.charOffset ?? 0;
        if (chapter != null) {
          offset = EpubCfiCodec.resolveInChapter(
            chapter: chapter,
            cfi: cfiOrHref,
            charOffset: parsed.charOffset,
          ).charOffset;
        }
        await _navigateToPosition(spineIndex: sIdx, charOffset: offset);
        return;
      }
    }

    // Handle href with optional #fragment
    final parts = cfiOrHref.split('#');
    final filePart = parts.first;
    final fragment = parts.length > 1 ? parts.sublist(1).join('#') : '';

    var targetSpine = _currentSpineIndex;
    if (filePart.isNotEmpty) {
      targetSpine = _findSpineIndexForHref(filePart) ?? _currentSpineIndex;
    }

    final chapter = await _ensureChapterParsed(targetSpine);
    var charOffset = 0;
    if (chapter != null && fragment.isNotEmpty) {
      final blockIdx = chapter.anchorBlockIndexById[fragment];
      if (blockIdx != null && blockIdx < chapter.blocks.length) {
        charOffset = chapter.blocks[blockIdx].startCharOffset;
      }
    }

    await _navigateToPosition(spineIndex: targetSpine, charOffset: charOffset);
  }

  @override
  Future<void> goToPercentage(double percentage) async {
    final loader = _loader;
    if (loader == null) return;
    _recordHistoryAnchor();

    final clamped = percentage.clamp(0.0, 100.0);
    if (_hasCompletedFullPagination) {
      final flat = _flattenedPages();
      if (flat.isNotEmpty) {
        final idx = ((clamped / 100.0) * (flat.length - 1))
            .round()
            .clamp(0, flat.length - 1);
        final target = flat[idx];
        await _navigateToPosition(
          spineIndex: target.spineIndex,
          explicitPageInChapter: target.pageIndexInChapter,
        );
        return;
      }
    }

    final targetSpine = _estimateSpineForPercentage(clamped);
    await _ensureChapterParsed(targetSpine);
    final layout = _ensureChapterLayout(targetSpine, _lastContentSize);
    final pageCount = layout?.pages.length ?? 1;
    final pageIdx = _estimatePageInChapterForGlobalPct(
      targetSpine,
      clamped,
      pageCount,
    );
    await _navigateToPosition(
      spineIndex: targetSpine,
      explicitPageInChapter: pageIdx,
    );
  }

  @override
  Future<void> goToLocation(int location) async {
    _recordHistoryAnchor();
    final total = _currentLocation?.totalLocations;
    if (_hasCompletedFullPagination) {
      final flat = _flattenedPages();
      if (flat.isNotEmpty) {
        final idx = (location - 1).clamp(0, flat.length - 1);
        final target = flat[idx];
        await _navigateToPosition(
          spineIndex: target.spineIndex,
          explicitPageInChapter: target.pageIndexInChapter,
        );
        return;
      }
    }
    if (total != null && total > 1) {
      final pct = (((location - 1) / (total - 1)).clamp(0.0, 1.0)) * 100.0;
      await goToPercentage(pct);
    }
  }

  @override
  Future<void> historyBack() async {
    if (_navHistory.isEmpty || _navHistoryIndex < 0) return;
    final target = _navHistory[_navHistoryIndex];
    if (_navHistoryIndex > 0) _navHistoryIndex--;
    _isNavigatingHistory = true;
    try {
      await _navigateToPosition(
        spineIndex: target.spineIndex,
        charOffset: target.charOffset,
      );
    } finally {
      _isNavigatingHistory = false;
    }
  }

  @override
  Future<void> historyForward() async {
    if (_navHistory.isEmpty || _navHistoryIndex + 1 >= _navHistory.length) {
      return;
    }
    _navHistoryIndex++;
    final target = _navHistory[_navHistoryIndex];
    _isNavigatingHistory = true;
    try {
      await _navigateToPosition(
        spineIndex: target.spineIndex,
        charOffset: target.charOffset,
      );
    } finally {
      _isNavigatingHistory = false;
    }
  }

  @override
  Stream<SearchSection> search(String query, {bool matchCase = false}) async* {
    final trimmed = query.trim();
    final loader = _loader;
    if (trimmed.isEmpty || loader == null) {
      _activeSearchQuery = null;
      _notifyRender();
      return;
    }

    _searchCancelled = false;
    _activeSearchQuery = trimmed;
    _searchMatchCase = matchCase;
    _notifyRender();

    for (var i = 0; i < loader.metadata.spine.length; i++) {
      if (_searchCancelled || _state == ReaderEngineState.disposed) return;
      final spineItem = loader.metadata.spine[i];
      final tocTitle = _findTocLabelForHref(spineItem.href);
      final result = await loader.searchChapter(
        i,
        query: trimmed,
        matchCase: matchCase,
        defaultTitle: _parsedChapters[i]?.title ?? tocTitle ?? 'Chapter ${i + 1}',
      );

      if (_searchCancelled || _state == ReaderEngineState.disposed) return;
      if (result.items.isNotEmpty) {
        yield SearchSection(label: result.title, subitems: result.items);
      }
      await Future<void>.delayed(Duration.zero);
    }
  }

  @override
  Future<void> clearSearch() async {
    _searchCancelled = true;
    _activeSearchQuery = null;
    _notifyRender();
  }

  @override
  Future<void> clearSelection() async {
    _selectionClearEpoch++;
    _setSelectionActive(false);
    if (!_selectionController.isClosed) {
      _selectionController.add(null);
    }
    _notifyRender();
  }

  @override
  Future<void> loadAnnotations(List<Annotation> annotations) async {
    _annotationsByCfi.clear();
    for (final a in annotations) {
      _annotationsByCfi[a.cfi] = a;
    }
    _notifyRender();
  }

  @override
  Future<void> addAnnotation(Annotation annotation) async {
    _annotationsByCfi[annotation.cfi] = annotation;
    _notifyRender();
  }

  @override
  Future<void> deleteAnnotation(String cfi) async {
    _annotationsByCfi.remove(cfi);
    _notifyRender();
  }

  @override
  Future<List<String>> getChapterParagraphs() async {
    final chapter = await _ensureChapterParsed(_currentSpineIndex);
    if (chapter == null) return const [];
    return chapter.blocks
        .whereType<EpubTextBlock>()
        .map((b) => b.plainText)
        .where((t) => t.isNotEmpty)
        .toList();
  }

  @override
  Future<void> highlightTtsParagraph(int index) async {
    final chapter = _parsedChapters[_currentSpineIndex];
    if (chapter == null) return;
    final textBlocks = chapter.blocks.whereType<EpubTextBlock>().toList();
    if (index >= 0 && index < textBlocks.length) {
      _highlightedTtsBlockId = textBlocks[index].id;
      _notifyRender();
    }
  }

  @override
  Future<void> clearTtsHighlight() async {
    if (_highlightedTtsBlockId != null) {
      _highlightedTtsBlockId = null;
      _notifyRender();
    }
  }

  Future<void> _handleLinkTap(
    BuildContext context,
    String href,
    EpubLinkKind kind,
    int sourceSpineIndex,
  ) async {
    if (kind == EpubLinkKind.externalUrl) {
      await confirmAndLaunchExternalUrl(context: context, url: href);
      return;
    }

    final loader = _loader;
    if (loader == null) return;

    final parts = href.split('#');
    final filePart = parts.first;
    final fragment = parts.length > 1 ? parts.sublist(1).join('#') : '';

    var targetSpine = sourceSpineIndex;
    if (filePart.isNotEmpty) {
      final resolvedPath = loader.resolveRelativePath(
        loader.metadata.spine[sourceSpineIndex].archivePath,
        filePart,
      );
      targetSpine = _findSpineIndexForArchivePath(resolvedPath) ??
          _findSpineIndexForHref(filePart) ??
          sourceSpineIndex;
    }

    if (kind == EpubLinkKind.footnote && fragment.isNotEmpty) {
      final targetChapter = await _ensureChapterParsed(targetSpine);
      final noteText = targetChapter?.footnotesById[fragment];
      if (noteText != null && noteText.isNotEmpty && context.mounted) {
        final readerBg = AdwaitaColors.getReaderBgColor(
          _settings.theme.id,
          _settings.isDarkMode,
        );
        final readerFg = AdwaitaColors.getReaderFgColor(
          _settings.theme.id,
          _settings.isDarkMode,
        );
        final accent = AdwaitaColors.getThemeAccent(
          _settings.theme.id,
          _settings.isDarkMode,
        );
        await showNativeFootnoteDialog(
          context: context,
          noteText: noteText,
          backgroundColor: readerBg,
          foregroundColor: readerFg,
          accentColor: accent,
          onGoToNote: () => goToTarget(
            filePart.isNotEmpty
                ? '${loader.metadata.spine[targetSpine].href}#$fragment'
                : '#$fragment',
          ),
        );
        return;
      }
    }

    await goToTarget(
      filePart.isNotEmpty
          ? '${loader.metadata.spine[targetSpine].href}${fragment.isNotEmpty ? '#$fragment' : ''}'
          : '#$fragment',
    );
  }

  @override
  Widget buildView(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: _renderVersion,
      builder: (context, _, _) => LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : MediaQuery.of(context).size.width;
          final height = constraints.maxHeight.isFinite
              ? constraints.maxHeight
              : MediaQuery.of(context).size.height;

          final isWide = FoliateLayout.useDesktopChrome(
            context,
            layoutWidth: width,
          );
          final isSpread = FoliateLayout.useTwoPageSpread(
            width: width,
            height: height,
            twoPagesLandscape: _settings.twoPagesLandscape,
            isDesktopChrome: isWide,
          );
          final media = MediaQuery.of(context);
          final topPad = isWide ? 32.0 : media.padding.top + 60.0;
          final bottomPad = isWide ? 44.0 : media.padding.bottom + 56.0;
          final hMargin = isWide
              ? (width * _settings.margin).clamp(32.0, 88.0)
              : (width * _settings.margin).clamp(16.0, 64.0);

          final colWidth = isSpread
              ? ((width.clamp(0.0, 1350.0) - hMargin * 2 - 56.0) / 2.0)
                  .clamp(160.0, 680.0)
              : (width - hMargin * 2).clamp(160.0, 680.0);
          final colHeight = (height - topPad - bottomPad - 28.0).clamp(180.0, 2200.0);
          final nextSize = Size(colWidth, colHeight);

          if ((nextSize.width - _lastContentSize.width).abs() > 2.0 ||
              (nextSize.height - _lastContentSize.height).abs() > 2.0 ||
              _isWideViewport != isWide ||
              _isSpreadViewport != isSpread) {
            _lastContentSize = nextSize;
            _isWideViewport = isWide;
            _isSpreadViewport = isSpread;
            if (_parsedChapters.containsKey(_currentSpineIndex)) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (_state != ReaderEngineState.disposed) {
                  final layout =
                      _ensureChapterLayout(_currentSpineIndex, nextSize);
                  if (layout != null && layout.pages.isNotEmpty) {
                    _currentPageInChapter = _findPageIndexForCharOffset(
                      layout,
                      _currentCharOffset,
                    );
                  }
                  _hasCompletedFullPagination = false;
                  _syncPageControllersPreservingAttached();
                  _syncVerticalScrollToCurrentPage();
                  _notifyRender();
                  unawaited(
                    _runProgressivePagination(++_sessionGeneration, nextSize),
                  );
                }
              });
            }
          }

          return _buildViewport(
            context: context,
            isWide: isWide,
            isSpread: isSpread,
            topPad: topPad,
            bottomPad: bottomPad,
            hMargin: hMargin,
          );
        },
      ),
    );
  }

  Widget _buildViewport({
    required BuildContext context,
    required bool isWide,
    required bool isSpread,
    required double topPad,
    required double bottomPad,
    required double hMargin,
  }) {
    final readerBg = AdwaitaColors.getReaderBgColor(
      _settings.theme.id,
      _settings.isDarkMode,
    );
    final readerFg = AdwaitaColors.getReaderFgColor(
      _settings.theme.id,
      _settings.isDarkMode,
    );
    final accent = AdwaitaColors.getThemeAccent(
      _settings.theme.id,
      _settings.isDarkMode,
    );

    final pages = _flattenedPages();
    if (pages.isEmpty) {
      return Container(
        color: readerBg,
        child: Center(
          child: Text(
            'No readable text found in this book.',
            style: TextStyle(color: readerFg),
          ),
        ),
      );
    }

    // Mode 1: Continuous Vertical Scroll
    if (_settings.pageAnimationMode == PageAnimationMode.scroll ||
        _settings.pageFlipping == 'vertical') {
      return _buildVerticalScrollViewport(
        context: context,
        pages: pages,
        readerBg: readerBg,
        readerFg: readerFg,
        accent: accent,
        topPad: topPad,
        bottomPad: bottomPad,
        hMargin: hMargin,
      );
    }

    // Mode 2: Desktop Two-Page Spread
    if (isSpread) {
      return _buildSpreadViewport(
        context: context,
        pages: pages,
        readerBg: readerBg,
        readerFg: readerFg,
        accent: accent,
        hMargin: hMargin,
      );
    }

    // Mode 3: Single-Page Cross-Fade
    if (_settings.pageAnimationMode == PageAnimationMode.fade) {
      final globalIdx =
          _globalIndexFor(_currentSpineIndex, _currentPageInChapter, pages);
      final currentPage = pages[globalIdx];
      return Focus(
        autofocus: true,
        onKeyEvent: _handleKeyTurn,
        child: Container(
          color: readerBg,
          child: ReaderTapZoneOverlay(
            enableSwipe: true,
            suppressTap: _hasActiveSelection,
            onPreviousPage: () => previousPage(),
            onNextPage: () => nextPage(),
            onToggleHud: () => _toggleControlsController.add(null),
            child: AnimatedSwitcher(
              duration: _settings.reduceAnimation
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: KeyedSubtree(
                key: ValueKey('fade_page_$globalIdx'),
                child: _buildSinglePageFrame(
                  context: context,
                  page: currentPage,
                  readerBg: readerBg,
                  readerFg: readerFg,
                  accent: accent,
                  topPad: topPad,
                  bottomPad: bottomPad,
                  hMargin: hMargin,
                  wrapInSelectionArea: true,
                ),
              ),
            ),
          ),
        ),
      );
    }

    // Mode 4: Single-Page Horizontal (Slide / Instant)
    return Focus(
      autofocus: true,
      onKeyEvent: _handleKeyTurn,
      child: Container(
        color: readerBg,
        child: ReaderTapZoneOverlay(
          enableSwipe: false,
          suppressTap: _hasActiveSelection,
          onPreviousPage: () => previousPage(),
          onNextPage: () => nextPage(),
          onToggleHud: () => _toggleControlsController.add(null),
          child: ValueListenableBuilder<bool>(
            valueListenable: _selectionLockNotifier,
            builder: (context, isSelecting, _) => PageView.builder(
              controller: _singlePageController,
              itemCount: pages.length,
              physics: isSelecting ||
                      _settings.pageAnimationMode == PageAnimationMode.none
                  ? const NeverScrollableScrollPhysics()
                  : const ClampingScrollPhysics(),
              onPageChanged: (idx) {
                if (_ignorePageChanged) return;
                final target = pages[idx];
                _currentSpineIndex = target.spineIndex;
                _currentPageInChapter = target.pageIndexInChapter;
                _emitCurrentLocation();
              },
              itemBuilder: (context, idx) => _buildSinglePageFrame(
                context: context,
                page: pages[idx],
                readerBg: readerBg,
                readerFg: readerFg,
                accent: accent,
                topPad: topPad,
                bottomPad: bottomPad,
                hMargin: hMargin,
                wrapInSelectionArea: true,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSpreadViewport({
    required BuildContext context,
    required List<NativePage> pages,
    required Color readerBg,
    required Color readerFg,
    required Color accent,
    required double hMargin,
  }) {
    final spreadCount = (pages.length / 2).ceil();
    return Focus(
      autofocus: true,
      onKeyEvent: _handleKeyTurn,
      child: Container(
        color: readerBg,
        child: Stack(
          children: [
            PageView.builder(
              controller: _spreadPageController,
              itemCount: spreadCount,
              physics: const ClampingScrollPhysics(),
              onPageChanged: (spreadIdx) {
                if (_ignorePageChanged) return;
                final leftIdx = (spreadIdx * 2).clamp(0, pages.length - 1);
                final leftPage = pages[leftIdx];
                _currentSpineIndex = leftPage.spineIndex;
                _currentPageInChapter = leftPage.pageIndexInChapter;
                _emitCurrentLocation();
              },
              itemBuilder: (context, spreadIdx) {
                final leftIdx = spreadIdx * 2;
                final rightIdx = leftIdx + 1;
                final leftPage = pages[leftIdx];
                final rightPage = rightIdx < pages.length ? pages[rightIdx] : null;
                final totalPages =
                    _currentLocation?.totalLocations ?? pages.length;

                return Center(
                  child: SelectionArea(
                    contextMenuBuilder: (_, _) => const SizedBox.shrink(),
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 1350),
                      padding: EdgeInsets.symmetric(
                        horizontal: hMargin,
                        vertical: 32,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  child: SingleChildScrollView(
                                    physics: const NeverScrollableScrollPhysics(),
                                    child: NativePageContentView(
                                      page: leftPage,
                                      settings: _settings,
                                      backgroundColor: readerBg,
                                      foregroundColor: readerFg,
                                      accentColor: accent,
                                      annotationsByCfi: _annotationsByCfi,
                                      activeSearchQuery: _activeSearchQuery,
                                      searchMatchCase: _searchMatchCase,
                                      highlightedTtsBlockId: _highlightedTtsBlockId,
                                      loadAssetBytes: (p) =>
                                          _loader?.loadAssetBytes(p) ??
                                          Future.value(null),
                                      onSelectionChanged: (sel) =>
                                          _selectionController.add(sel),
                                      onAnnotationTap: (cfi) =>
                                          _annotationTapController.add(cfi),
                                      onLinkTap: (href, kind, sIdx) =>
                                          _handleLinkTap(context, href, kind, sIdx),
                                      wrapInSelectionArea: false,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Center(
                                  child: Text(
                                    'Loc. ${leftIdx + 1} of $totalPages',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: readerFg.withValues(alpha: 0.5),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 56),
                          Expanded(
                            child: rightPage != null
                                ? Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(
                                        child: SingleChildScrollView(
                                          physics: const NeverScrollableScrollPhysics(),
                                          child: NativePageContentView(
                                            page: rightPage,
                                            settings: _settings,
                                            backgroundColor: readerBg,
                                            foregroundColor: readerFg,
                                            accentColor: accent,
                                            annotationsByCfi: _annotationsByCfi,
                                            activeSearchQuery: _activeSearchQuery,
                                            searchMatchCase: _searchMatchCase,
                                            highlightedTtsBlockId:
                                                _highlightedTtsBlockId,
                                            loadAssetBytes: (p) =>
                                                _loader?.loadAssetBytes(p) ??
                                                Future.value(null),
                                            onSelectionChanged: (sel) =>
                                                _selectionController.add(sel),
                                            onAnnotationTap: (cfi) =>
                                                _annotationTapController.add(cfi),
                                            onLinkTap: (href, kind, sIdx) =>
                                                _handleLinkTap(
                                                  context,
                                                  href,
                                                  kind,
                                                  sIdx,
                                                ),
                                            wrapInSelectionArea: false,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      Center(
                                        child: Text(
                                          'Loc. ${rightIdx + 1} of $totalPages',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color:
                                                readerFg.withValues(alpha: 0.5),
                                          ),
                                        ),
                                      ),
                                    ],
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            Positioned.fill(
              child: Row(
                children: [
                  SizedBox(
                    width: 120,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () => previousPage(),
                    ),
                  ),
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () => _toggleControlsController.add(null),
                    ),
                  ),
                  SizedBox(
                    width: 120,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () => nextPage(),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _syncVerticalScrollToCurrentPage() {
    if (_settings.pageAnimationMode != PageAnimationMode.scroll &&
        _settings.pageFlipping != 'vertical') {
      return;
    }
    if (!_verticalScrollController.hasClients) return;
    final flat = _flattenedPages();
    if (flat.length <= 1) return;
    final globalIdx =
        _globalIndexFor(_currentSpineIndex, _currentPageInChapter, flat);
    final maxExtent = _verticalScrollController.position.maxScrollExtent;
    if (maxExtent <= 0) return;
    final targetOffset =
        (maxExtent * (globalIdx / (flat.length - 1))).clamp(0.0, maxExtent);
    _verticalScrollController.jumpTo(targetOffset);
  }

  Widget _buildVerticalScrollViewport({
    required BuildContext context,
    required List<NativePage> pages,
    required Color readerBg,
    required Color readerFg,
    required Color accent,
    required double topPad,
    required double bottomPad,
    required double hMargin,
  }) {
    final media = MediaQuery.paddingOf(context);
    final viewportTopMargin =
        _isWideViewport ? 16.0 : media.top + 12.0;
    final viewportBottomMargin = _isWideViewport
        ? 16.0
        : media.bottom + ScrollModeMarginaliaFooter.barHeight + 4.0;

    if (!_didInitialScrollRestore && pages.length > 1) {
      _didInitialScrollRestore = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_state != ReaderEngineState.disposed) {
          _syncVerticalScrollToCurrentPage();
        }
      });
    }

    return ReaderTapZoneOverlay(
      enableSwipe: false,
      suppressTap: _hasActiveSelection,
      onPreviousPage: () => _toggleControlsController.add(null),
      onNextPage: () => _toggleControlsController.add(null),
      onToggleHud: () => _toggleControlsController.add(null),
      child: Container(
        color: readerBg,
        padding: EdgeInsets.only(
          top: viewportTopMargin,
          bottom: viewportBottomMargin,
        ),
        child: NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification is ScrollEndNotification && pages.isNotEmpty) {
              final maxExtent = notification.metrics.maxScrollExtent;
              if (maxExtent > 0) {
                final frac =
                    (notification.metrics.pixels / maxExtent).clamp(0.0, 1.0);
                final idx = (frac * (pages.length - 1))
                    .round()
                    .clamp(0, pages.length - 1);
                _currentSpineIndex = pages[idx].spineIndex;
                _currentPageInChapter = pages[idx].pageIndexInChapter;
                _emitCurrentLocation();
              }
            }
            return false;
          },
            child: ValueListenableBuilder<bool>(
              valueListenable: _selectionLockNotifier,
              builder: (context, isSelecting, _) => ListView.builder(
                controller: _verticalScrollController,
                physics:
                    isSelecting ? const NeverScrollableScrollPhysics() : null,
                padding: EdgeInsets.only(
                  top: 12,
                  bottom: 24,
                  left: hMargin,
                  right: hMargin,
                ),
                itemCount: pages.length,
                itemBuilder: (context, idx) => Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: NativePageContentView(
                    page: pages[idx],
                    settings: _settings,
                    backgroundColor: readerBg,
                    foregroundColor: readerFg,
                    accentColor: accent,
                    annotationsByCfi: _annotationsByCfi,
                    activeSearchQuery: _activeSearchQuery,
                    searchMatchCase: _searchMatchCase,
                    highlightedTtsBlockId: _highlightedTtsBlockId,
                    loadAssetBytes: (p) =>
                        _loader?.loadAssetBytes(p) ?? Future.value(null),
                    selectionClearEpoch: _selectionClearEpoch,
                    onSelectionActiveChanged: _setSelectionActive,
                    onSelectionChanged: (sel) {
                      _setSelectionActive(sel != null && sel.text.isNotEmpty);
                      _selectionController.add(sel);
                    },
                    onAnnotationTap: (cfi) => _annotationTapController.add(cfi),
                    onLinkTap: (href, kind, sIdx) =>
                        _handleLinkTap(context, href, kind, sIdx),
                  ),
                ),
              ),
            ),
        ),
      ),
    );
  }

  Widget _buildSinglePageFrame({
    required BuildContext context,
    required NativePage page,
    required Color readerBg,
    required Color readerFg,
    required Color accent,
    required double topPad,
    required double bottomPad,
    required double hMargin,
    required bool wrapInSelectionArea,
  }) {
    return Container(
      color: readerBg,
      padding: EdgeInsets.only(
        top: topPad,
        bottom: bottomPad,
        left: hMargin,
        right: hMargin,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  physics: const NeverScrollableScrollPhysics(),
                  child: NativePageContentView(
                    page: page,
                    settings: _settings,
                    backgroundColor: readerBg,
                    foregroundColor: readerFg,
                    accentColor: accent,
                    annotationsByCfi: _annotationsByCfi,
                    activeSearchQuery: _activeSearchQuery,
                    searchMatchCase: _searchMatchCase,
                    highlightedTtsBlockId: _highlightedTtsBlockId,
                    loadAssetBytes: (p) =>
                        _loader?.loadAssetBytes(p) ?? Future.value(null),
                    selectionClearEpoch: _selectionClearEpoch,
                    onSelectionActiveChanged: _setSelectionActive,
                    onSelectionChanged: (sel) {
                      _setSelectionActive(sel != null && sel.text.isNotEmpty);
                      _selectionController.add(sel);
                    },
                    onAnnotationTap: (cfi) => _annotationTapController.add(cfi),
                    onLinkTap: (href, kind, sIdx) =>
                        _handleLinkTap(context, href, kind, sIdx),
                    wrapInSelectionArea: wrapInSelectionArea,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  KeyEventResult _handleKeyTurn(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent) {
      if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
          event.logicalKey == LogicalKeyboardKey.pageUp) {
        previousPage();
        return KeyEventResult.handled;
      } else if (event.logicalKey == LogicalKeyboardKey.arrowRight ||
          event.logicalKey == LogicalKeyboardKey.pageDown ||
          event.logicalKey == LogicalKeyboardKey.space) {
        nextPage();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  int _findPageIndexForCharOffset(ChapterPageLayout layout, int charOffset) {
    if (layout.pages.isEmpty) return 0;
    for (var i = 0; i < layout.pages.length; i++) {
      final p = layout.pages[i];
      if (charOffset >= p.startCharOffset && charOffset <= p.endCharOffset) {
        return i;
      }
    }
    for (var i = layout.pages.length - 1; i >= 0; i--) {
      if (charOffset >= layout.pages[i].startCharOffset) return i;
    }
    return 0;
  }

  int? _findSpineIndexForHref(String href) {
    final loader = _loader;
    if (loader == null) return null;
    final clean = href.split('#').first.replaceAll('\\', '/').toLowerCase();
    for (final s in loader.metadata.spine) {
      final sHref = s.href.split('#').first.replaceAll('\\', '/').toLowerCase();
      if (s.idref.toLowerCase() == clean ||
          sHref == clean ||
          sHref.endsWith(clean) ||
          clean.endsWith(sHref)) {
        return s.index;
      }
    }
    return null;
  }

  int? _findSpineIndexForArchivePath(String archivePath) {
    final loader = _loader;
    if (loader == null) return null;
    final clean = archivePath.toLowerCase();
    for (final s in loader.metadata.spine) {
      if (s.archivePath.toLowerCase() == clean) return s.index;
    }
    return null;
  }

  String? _findTocLabelForHref(String href) {
    final clean = href.split('#').first.replaceAll('\\', '/').toLowerCase();
    String? searchItems(List<TOCItem> items) {
      for (final item in items) {
        final itemHref =
            (item.href ?? '').split('#').first.replaceAll('\\', '/').toLowerCase();
        if (itemHref.isNotEmpty &&
            (itemHref == clean ||
                itemHref.endsWith(clean) ||
                clean.endsWith(itemHref))) {
          return item.label;
        }
        if (item.subitems.isNotEmpty) {
          final found = searchItems(item.subitems);
          if (found != null) return found;
        }
      }
      return null;
    }

    return searchItems(_tableOfContents);
  }

  int _estimateSpineForPercentage(double percentage) {
    final loader = _loader;
    if (loader == null || loader.metadata.spine.isEmpty) return 0;
    final targetBytes =
        (percentage.clamp(0.0, 100.0) / 100.0) * loader.metadata.totalBytes;
    var running = 0;
    for (final s in loader.metadata.spine) {
      running += s.linear ? s.byteSize : 0;
      if (running >= targetBytes) return s.index;
    }
    return loader.metadata.spine.length - 1;
  }

  int _estimatePageInChapterForGlobalPct(
    int spineIndex,
    double percentage,
    int pageCount,
  ) {
    final loader = _loader;
    if (loader == null || pageCount <= 1) return 0;
    final spine = loader.metadata.spine;
    final totalBytes = loader.metadata.totalBytes.clamp(1, 1 << 30);
    var before = 0;
    for (var i = 0; i < spineIndex && i < spine.length; i++) {
      if (spine[i].linear) before += spine[i].byteSize;
    }
    final curBytes = spineIndex < spine.length ? spine[spineIndex].byteSize : 1;
    final startPct = (before / totalBytes) * 100.0;
    final spanPct = ((curBytes / totalBytes) * 100.0).clamp(0.01, 100.0);
    final localFrac = ((percentage - startPct) / spanPct).clamp(0.0, 1.0);
    return (localFrac * (pageCount - 1)).round().clamp(0, pageCount - 1);
  }

  @override
  Future<void> dispose() async {
    if (_state == ReaderEngineState.disposed) return;
    _state = ReaderEngineState.disposed;
    _sessionGeneration++;
    _cancelPaginationYield();
    _searchCancelled = true;
    await _loader?.dispose();
    _loader = null;
    _singlePageController?.dispose();
    _spreadPageController?.dispose();
    _verticalScrollController.dispose();
    _selectionLockNotifier.dispose();
    _renderVersion.dispose();
    await Future.wait([
      _stateController.close(),
      _errorController.close(),
      _locationController.close(),
      _tocController.close(),
      _selectionController.close(),
      _annotationTapController.close(),
      _toggleControlsController.close(),
    ]);
  }
}
