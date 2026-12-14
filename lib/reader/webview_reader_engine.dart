import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../components/page_curl_painter.dart';
import '../models/models.dart';
import '../theme/adwaita_colors.dart';
import 'reader_bridge.dart';
import 'reader_engine.dart';
import 'reader_webview.dart';

/// [ReaderEngine] adapter backed by `foliate-js` running inside `webview_flutter`
/// via [ReaderBridge] and [ReaderWebView].
class FoliateWebViewReaderEngine implements ReaderEngine {
  final ReaderBridge _bridge;

  final _stateController = StreamController<ReaderEngineState>.broadcast();
  final _errorController = StreamController<String>.broadcast();
  final _locationController = StreamController<ReadingLocation>.broadcast();
  final _tocController = StreamController<List<TOCItem>>.broadcast();
  final _selectionController = StreamController<ReaderTextSelection?>.broadcast();
  final _annotationTapController = StreamController<String>.broadcast();
  final _toggleControlsController = StreamController<void>.broadcast();

  ReaderEngineState _state = ReaderEngineState.idle;
  String? _errorMessage;
  ReadingLocation? _currentLocation;
  List<TOCItem> _tableOfContents = const [];
  ReaderSettings _settings = const ReaderSettings();

  ReaderBookSource? _pendingSource;
  String? _pendingInitialCfi;
  List<Annotation> _pendingAnnotations = const [];
  bool _hasOpenedPendingSource = false;

  StreamController<SearchSection>? _activeSearchController;
  Completer<List<String>>? _pendingTtsCompleter;

  // Navigation history stack for jump-back / jump-forward support
  final List<String> _navHistory = [];
  int _navHistoryIndex = -1;
  bool _isNavigatingHistory = false;

  FoliateWebViewReaderEngine({ReaderBridge? bridge})
      : _bridge = bridge ?? ReaderBridge() {
    _attachBridgeListeners();
  }

  /// Exposed only for unit tests inspecting the underlying IPC bridge.
  @visibleForTesting
  ReaderBridge get bridgeForTesting => _bridge;

  @override
  String get engineName => 'foliate-js';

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

  void _attachBridgeListeners() {
    _bridge.onReady = () {
      if (_state == ReaderEngineState.disposed) return;
      _errorMessage = null;
      _setState(ReaderEngineState.ready);
      _openPendingBookIfNeeded();
    };

    _bridge.onRelocate = (location) {
      if (_state == ReaderEngineState.disposed) return;
      // Preserve rich excerpt if a trailing PROGRESS_UPDATE packet omitted it
      final resolved = (location.excerpt == null || location.excerpt!.isEmpty) &&
              _currentLocation?.cfi == location.cfi &&
              _currentLocation?.excerpt != null
          ? location.copyWith(excerpt: _currentLocation!.excerpt)
          : location;

      // Deduplicate identical consecutive packets (RELOCATE + PROGRESS_UPDATE).
      // PROGRESS_UPDATE rounds percentage to an integer while keeping the same
      // cfi, fraction, and currentLocation, so compare fraction instead.
      final prev = _currentLocation;
      if (prev != null &&
          prev.cfi == resolved.cfi &&
          prev.currentLocation == resolved.currentLocation &&
          (prev.fraction - resolved.fraction).abs() < 0.0001 &&
          prev.excerpt == resolved.excerpt) {
        return;
      }

      _currentLocation = resolved;
      if (!_locationController.isClosed) {
        _locationController.add(resolved);
      }
    };

    _bridge.onProgressUpdate = (percentage, location) {
      // onRelocate already receives PROGRESS_UPDATE in ReaderBridge; no duplicate work needed.
    };

    _bridge.onTOCReady = (toc) {
      if (_state == ReaderEngineState.disposed) return;
      _tableOfContents = List.unmodifiable(toc);
      if (!_tocController.isClosed) {
        _tocController.add(_tableOfContents);
      }
    };

    _bridge.onSearchResult = (section) {
      final ctrl = _activeSearchController;
      if (ctrl != null && !ctrl.isClosed) {
        ctrl.add(section);
      }
    };

    _bridge.onSearchDone = () {
      final ctrl = _activeSearchController;
      if (ctrl != null && !ctrl.isClosed) {
        ctrl.close();
      }
    };

    _bridge.onTextSelected = (text, cfi) {
      if (_state == ReaderEngineState.disposed || text.isEmpty) return;
      if (!_selectionController.isClosed) {
        _selectionController.add(ReaderTextSelection(text: text, cfi: cfi));
      }
    };

    _bridge.onSelectionCleared = () {
      if (_state == ReaderEngineState.disposed) return;
      if (!_selectionController.isClosed) {
        _selectionController.add(null);
      }
    };

    _bridge.onAnnotationClicked = (cfi) {
      if (_state == ReaderEngineState.disposed || cfi.isEmpty) return;
      if (!_annotationTapController.isClosed) {
        _annotationTapController.add(cfi);
      }
    };

    _bridge.onTTSText = (paragraphs) {
      final completer = _pendingTtsCompleter;
      if (completer != null && !completer.isCompleted) {
        completer.complete(paragraphs);
      }
    };

    _bridge.onToggleControls = () {
      if (_state == ReaderEngineState.disposed) return;
      if (!_toggleControlsController.isClosed) {
        _toggleControlsController.add(null);
      }
    };

    _bridge.onError = (error) {
      if (_state == ReaderEngineState.disposed) return;
      final ctrl = _activeSearchController;
      if (ctrl != null && !ctrl.isClosed) {
        ctrl.addError(error);
        ctrl.close();
      }
      if (_state != ReaderEngineState.ready) {
        _errorMessage = error;
        _setState(ReaderEngineState.error);
      } else if (!_errorController.isClosed) {
        _errorController.add(error);
      }
    };
  }

  @override
  Future<void> openBook(
    ReaderBookSource source, {
    String? initialCfi,
    ReaderSettings? initialSettings,
    List<Annotation> initialAnnotations = const [],
  }) async {
    if (_state == ReaderEngineState.disposed) return;

    _pendingSource = source;
    _pendingInitialCfi = initialCfi;
    _pendingAnnotations = List.of(initialAnnotations);
    _hasOpenedPendingSource = false;
    if (initialSettings != null) {
      _settings = initialSettings;
    }
    _errorMessage = null;

    if (_bridge.isReady) {
      _setState(ReaderEngineState.ready);
      await _openPendingBookIfNeeded();
    } else {
      _setState(ReaderEngineState.loading);
    }
  }

  Future<void> _openPendingBookIfNeeded() async {
    final source = _pendingSource;
    if (source == null || _hasOpenedPendingSource || !_bridge.isReady) return;
    _hasOpenedPendingSource = true;

    await _bridge.applyReaderSettings(_settings);
    final base64Epub = base64Encode(source.bytes);
    await _bridge.openBook(base64Epub, initialCfi: _pendingInitialCfi);
    if (_pendingAnnotations.isNotEmpty) {
      await _bridge.loadAnnotations(_pendingAnnotations);
    }
  }

  void _recordNavigationAnchor() {
    if (_isNavigatingHistory) return;
    final cfi = _currentLocation?.cfi;
    if (cfi == null || cfi.isEmpty) return;

    if (_navHistoryIndex >= 0 && _navHistoryIndex < _navHistory.length - 1) {
      _navHistory.removeRange(_navHistoryIndex + 1, _navHistory.length);
    }
    if (_navHistory.isEmpty || _navHistory.last != cfi) {
      _navHistory.add(cfi);
      _navHistoryIndex = _navHistory.length - 1;
    }
  }

  @override
  Future<void> applySettings(ReaderSettings settings) async {
    _settings = settings;
    await _bridge.applyReaderSettings(settings);
  }

  @override
  Future<String?> getCurrentPageText() => _bridge.getCurrentPageText();

  @override
  Future<void> nextPage() => _bridge.goNext();

  @override
  Future<void> previousPage() => _bridge.goPrev();

  @override
  Future<void> goToTarget(String cfiOrHref) async {
    _recordNavigationAnchor();
    await _bridge.goToHref(cfiOrHref);
  }

  @override
  Future<void> goToPercentage(double percentage) async {
    _recordNavigationAnchor();
    await _bridge.goToPercentage(percentage.clamp(0.0, 100.0));
  }

  @override
  Future<void> goToLocation(int location) async {
    _recordNavigationAnchor();
    final total = _currentLocation?.totalLocations;
    if (total != null && total > 1) {
      final pct = (((location - 1) / (total - 1)).clamp(0.0, 1.0)) * 100.0;
      await _bridge.goToPercentage(pct);
    } else {
      await _bridge.goToLocation(location);
    }
  }

  @override
  Future<void> historyBack() async {
    if (_navHistory.isNotEmpty && _navHistoryIndex >= 0) {
      final target = _navHistory[_navHistoryIndex];
      if (_navHistoryIndex > 0) {
        _navHistoryIndex--;
      }
      _isNavigatingHistory = true;
      try {
        await _bridge.goToHref(target);
      } finally {
        _isNavigatingHistory = false;
      }
      return;
    }
    await _bridge.historyBack();
  }

  @override
  Future<void> historyForward() async {
    if (_navHistory.isNotEmpty && _navHistoryIndex + 1 < _navHistory.length) {
      _navHistoryIndex++;
      final target = _navHistory[_navHistoryIndex];
      _isNavigatingHistory = true;
      try {
        await _bridge.goToHref(target);
      } finally {
        _isNavigatingHistory = false;
      }
      return;
    }
    await _bridge.historyForward();
  }

  @override
  Stream<SearchSection> search(String query, {bool matchCase = false}) {
    final prev = _activeSearchController;
    if (prev != null && !prev.isClosed) {
      prev.close();
    }

    late final StreamController<SearchSection> controller;
    controller = StreamController<SearchSection>(
      onCancel: () {
        if (identical(_activeSearchController, controller)) {
          _activeSearchController = null;
          _bridge.clearSearch();
        }
      },
    );
    _activeSearchController = controller;

    if (query.trim().isEmpty) {
      controller.close();
      return controller.stream;
    }

    _bridge.searchBook(query, matchCase: matchCase);
    return controller.stream;
  }

  @override
  Future<void> clearSearch() async {
    final ctrl = _activeSearchController;
    _activeSearchController = null;
    if (ctrl != null && !ctrl.isClosed) {
      await ctrl.close();
    }
    await _bridge.clearSearch();
  }

  @override
  Future<void> clearSelection() => _bridge.clearSelection();

  @override
  Future<void> loadAnnotations(List<Annotation> annotations) {
    _pendingAnnotations = List.of(annotations);
    return _bridge.loadAnnotations(annotations);
  }

  @override
  Future<void> addAnnotation(Annotation annotation) {
    return _bridge.addAnnotation(
      annotation.cfi,
      annotation.color,
      note: annotation.note,
    );
  }

  @override
  Future<void> deleteAnnotation(String cfi) => _bridge.deleteAnnotation(cfi);

  @override
  Future<List<String>> getChapterParagraphs() async {
    if (_state == ReaderEngineState.disposed) return const [];
    final completer = Completer<List<String>>();
    _pendingTtsCompleter = completer;
    await _bridge.getChapterText();
    try {
      return await completer.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => const [],
      );
    } finally {
      if (identical(_pendingTtsCompleter, completer)) {
        _pendingTtsCompleter = null;
      }
    }
  }

  @override
  Future<void> highlightTtsParagraph(int index) =>
      _bridge.highlightTtsParagraph(index);

  @override
  Future<void> clearTtsHighlight() => _bridge.clearTtsHighlight();

  @override
  Widget buildView(BuildContext context) {
    final readerBg = AdwaitaColors.getReaderBgColor(
      _settings.theme.id,
      _settings.isDarkMode,
    );
    final readerFg = AdwaitaColors.getReaderFgColor(
      _settings.theme.id,
      _settings.isDarkMode,
    );

    return PageCurlOverlay(
      enabled: true,
      settings: _settings,
      backgroundColor: readerBg,
      textColor: readerFg,
      onNextPage: () => nextPage(),
      onPrevPage: () => previousPage(),
      onToggleHUD: () {
        if (!_toggleControlsController.isClosed) {
          _toggleControlsController.add(null);
        }
      },
      child: ReaderWebView(bridge: _bridge),
    );
  }

  @override
  Future<void> dispose() async {
    if (_state == ReaderEngineState.disposed) return;
    _state = ReaderEngineState.disposed;

    await _bridge.clearTtsHighlight();
    _bridge.detachController();

    final searchCtrl = _activeSearchController;
    _activeSearchController = null;
    if (searchCtrl != null && !searchCtrl.isClosed) {
      await searchCtrl.close();
    }

    if (_pendingTtsCompleter != null && !_pendingTtsCompleter!.isCompleted) {
      _pendingTtsCompleter!.complete(const []);
    }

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
