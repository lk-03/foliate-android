import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/widgets.dart';
import '../models/models.dart';

/// Lifecycle states of a [ReaderEngine] instance.
enum ReaderEngineState {
  idle,
  loading,
  ready,
  error,
  disposed,
}

/// Book payload passed to [ReaderEngine.openBook].
///
/// Decouples callers from how a specific engine reads or encodes book data
/// (e.g., raw EPUB bytes for a native Dart parser vs. base64 for a WebView).
@immutable
class ReaderBookSource {
  final Book book;
  final Uint8List bytes;

  const ReaderBookSource({
    required this.book,
    required this.bytes,
  });
}

/// Active text selection emitted by a [ReaderEngine].
@immutable
class ReaderTextSelection {
  final String text;
  final String? cfi;
  final int? chapterIndex;
  final int? startCharOffset;
  final int? endCharOffset;
  final String? quotePrefix;
  final String? quoteSuffix;

  /// Normalized vertical position in the viewport (`0.0` top .. `1.0` bottom)
  /// used to dock the annotation toolbar away from the selected lines.
  final double? anchorYFraction;

  const ReaderTextSelection({
    required this.text,
    this.cfi,
    this.chapterIndex,
    this.startCharOffset,
    this.endCharOffset,
    this.quotePrefix,
    this.quoteSuffix,
    this.anchorYFraction,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReaderTextSelection &&
          runtimeType == other.runtimeType &&
          text == other.text &&
          cfi == other.cfi &&
          chapterIndex == other.chapterIndex &&
          startCharOffset == other.startCharOffset &&
          endCharOffset == other.endCharOffset &&
          anchorYFraction == other.anchorYFraction;

  @override
  int get hashCode => Object.hash(
        text,
        cfi,
        chapterIndex,
        startCharOffset,
        endCharOffset,
        anchorYFraction,
      );
}

/// Abstract seam decoupling reader UI, state management, highlights, TTS, and
/// progress persistence from the underlying book rendering engine.
///
/// Concrete adapters (e.g., `FoliateWebViewReaderEngine` backed by `foliate-js`
/// + `webview_flutter`, or `NativeFlutterReaderEngine` backed by pure Dart EPUB
/// pagination) sit behind this interface so the rest of the app can swap engines
/// without code changes.
abstract class ReaderEngine {
  /// Human-readable identifier for diagnostics/UI (e.g., `"foliate-js"`, `"native"`).
  String get engineName;

  /// Current lifecycle state of the engine.
  ReaderEngineState get state;

  /// Broadcast stream of lifecycle state transitions.
  Stream<ReaderEngineState> get stateStream;

  /// Latest fatal or initialization error message when [state] is [ReaderEngineState.error].
  String? get errorMessage;

  /// Broadcast stream of non-fatal runtime errors emitted after initialization.
  Stream<String> get errorStream;

  // --- Location & Progress ---

  /// Most recently reported reading location, or `null` before first relocation.
  ReadingLocation? get currentLocation;

  /// Broadcast stream of reading location updates on page turns, jumps, or relayouts.
  Stream<ReadingLocation> get locationStream;

  // --- Table of Contents ---

  /// Latest resolved table of contents for the open book.
  List<TOCItem> get tableOfContents;

  /// Broadcast stream emitting updated table of contents entries.
  Stream<List<TOCItem>> get tocStream;

  // --- Typography & Appearance ---

  /// Currently active typography and appearance settings.
  ReaderSettings get settings;

  /// Applies typography, theme, layout, and pagination settings to the viewport.
  Future<void> applySettings(ReaderSettings settings);

  /// Extracts a short snippet of visible text on the current page (e.g., for previews).
  Future<String?> getCurrentPageText();

  // --- Lifecycle & Viewport ---

  /// Opens [source] at [initialCfi] (or start of book), hydrating [initialSettings]
  /// and [initialAnnotations].
  Future<void> openBook(
    ReaderBookSource source, {
    String? initialCfi,
    ReaderSettings? initialSettings,
    List<Annotation> initialAnnotations = const [],
  });

  /// Builds the engine's interactive reading surface widget.
  Widget buildView(BuildContext context);

  /// Releases all resources, controllers, and streams owned by this engine.
  Future<void> dispose();

  // --- Page Turn & Navigation ---

  /// Advances one page or scroll increment forward.
  Future<void> nextPage();

  /// Moves one page or scroll increment backward.
  Future<void> previousPage();

  /// Navigates to a CFI range, spine href, TOC target, or search match anchor.
  Future<void> goToTarget(String cfiOrHref);

  /// Navigates to a 0–100 percentage position in the book.
  Future<void> goToPercentage(double percentage);

  /// Navigates to a 1-based global reading location index.
  Future<void> goToLocation(int location);

  /// Navigates backward in reading jump history, if supported.
  Future<void> historyBack();

  /// Navigates forward in reading jump history, if supported.
  Future<void> historyForward();

  // --- Full-Text Search ---

  /// Streams matching sections for [query]. Cancelling the subscription stops active work.
  Stream<SearchSection> search(String query, {bool matchCase = false});

  /// Clears any active in-viewport search highlights.
  Future<void> clearSearch();

  // --- Highlights, Annotations & Selection ---

  /// Broadcast stream of text selection changes (`null` when selection clears).
  Stream<ReaderTextSelection?> get selectionStream;

  /// Clears any active text selection in the reading surface.
  Future<void> clearSelection();

  /// Bulk-hydrates saved highlights/annotations into the reading surface.
  Future<void> loadAnnotations(List<Annotation> annotations);

  /// Renders or updates a highlight/annotation in the reading surface.
  Future<void> addAnnotation(Annotation annotation);

  /// Removes a rendered highlight/annotation by [cfi].
  Future<void> deleteAnnotation(String cfi);

  /// Broadcast stream emitting the CFI of an annotation tapped by the user.
  Stream<String> get annotationTapStream;

  // --- Chrome & Text-to-Speech ---

  /// Broadcast stream triggered when the user taps the center reading zone to toggle HUD.
  Stream<void> get toggleControlsStream;

  /// Extracts readable paragraphs from the active chapter for TTS narration.
  Future<List<String>> getChapterParagraphs();

  /// Highlights the paragraph at [index] during active TTS playback.
  Future<void> highlightTtsParagraph(int index);

  /// Clears any active TTS paragraph highlight.
  Future<void> clearTtsHighlight();
}
