import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foliate/components/components.dart';
import 'package:foliate/components/dictionary_lookup_sheet.dart';
import 'package:foliate/models/models.dart';
import 'package:foliate/reader/native/epub_block_parser.dart';
import 'package:foliate/reader/native/epub_css_parser.dart';
import 'package:foliate/reader/native/native_page_view.dart';
import 'package:foliate/reader/native/native_paginator.dart';
import 'package:foliate/reader/reader.dart';
import 'package:foliate/screens/library_screen.dart';
import 'package:foliate/screens/main_shell.dart';
import 'package:foliate/screens/reader_screen.dart';
import 'package:foliate/services/dictionary_service.dart';
import 'package:foliate/services/epub_service.dart';
import 'package:foliate/services/storage_service.dart';
import 'package:foliate/services/tts_service.dart';
import 'package:foliate/theme/adwaita_theme.dart';
import 'package:foliate/utils/layout_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubTtsService extends TtsService {
  final List<String> spokenWords = [];

  @override
  Future<void> speakWord(String word) async {
    spokenWords.add(word);
  }
}

class _StubSelectionReaderEngine implements ReaderEngine {
  final _stateController = StreamController<ReaderEngineState>.broadcast();
  final _errorController = StreamController<String>.broadcast();
  final _locationController = StreamController<ReadingLocation>.broadcast();
  final _tocController = StreamController<List<TOCItem>>.broadcast();
  final _selectionController =
      StreamController<ReaderTextSelection?>.broadcast();
  final _annotationTapController = StreamController<String>.broadcast();
  final _toggleControlsController = StreamController<void>.broadcast();

  ReaderEngineState _state = ReaderEngineState.idle;
  ReadingLocation? _location;
  ReaderSettings _settings = const ReaderSettings();

  void emitSelection(ReaderTextSelection? selection) {
    _selectionController.add(selection);
  }

  @override
  String get engineName => 'stub';

  @override
  ReaderEngineState get state => _state;

  @override
  Stream<ReaderEngineState> get stateStream => _stateController.stream;

  @override
  String? get errorMessage => null;

  @override
  Stream<String> get errorStream => _errorController.stream;

  @override
  ReadingLocation? get currentLocation => _location;

  @override
  Stream<ReadingLocation> get locationStream => _locationController.stream;

  @override
  List<TOCItem> get tableOfContents => const [
        TOCItem(label: 'Chapter 1', href: 'ch1.xhtml'),
      ];

  @override
  Stream<List<TOCItem>> get tocStream => _tocController.stream;

  @override
  ReaderSettings get settings => _settings;

  @override
  Stream<ReaderTextSelection?> get selectionStream =>
      _selectionController.stream;

  @override
  Stream<String> get annotationTapStream => _annotationTapController.stream;

  @override
  Stream<void> get toggleControlsStream => _toggleControlsController.stream;

  @override
  Future<void> openBook(
    ReaderBookSource source, {
    String? initialCfi,
    ReaderSettings? initialSettings,
    List<Annotation> initialAnnotations = const [],
  }) async {
    if (initialSettings != null) _settings = initialSettings;
    _location = const ReadingLocation(
      cfi: 'epubcfi(/6/2!/4/2)',
      fraction: 0.25,
      percentage: 25.0,
      currentLocation: 10,
      totalLocations: 40,
      currentSection: 1,
      totalSections: 4,
      sectionTitle: 'Chapter 1',
    );
    _state = ReaderEngineState.ready;
    _stateController.add(ReaderEngineState.ready);
    _tocController.add(tableOfContents);
    _locationController.add(_location!);
  }

  @override
  Widget buildView(BuildContext context) {
    return const ColoredBox(color: Color(0xFF1E1D1B));
  }

  @override
  Future<void> applySettings(ReaderSettings settings) async {
    _settings = settings;
  }

  @override
  Future<String?> getCurrentPageText() async => 'Stub text';

  @override
  Future<void> nextPage() async {}

  @override
  Future<void> previousPage() async {}

  @override
  Future<void> goToTarget(String cfiOrHref) async {}

  @override
  Future<void> goToPercentage(double percentage) async {}

  @override
  Future<void> goToLocation(int location) async {}

  @override
  Future<void> historyBack() async {}

  @override
  Future<void> historyForward() async {}

  @override
  Stream<SearchSection> search(String query, {bool matchCase = false}) =>
      const Stream.empty();

  @override
  Future<void> clearSearch() async {}

  @override
  Future<void> clearSelection() async => _selectionController.add(null);

  @override
  Future<void> loadAnnotations(List<Annotation> annotations) async {}

  @override
  Future<void> addAnnotation(Annotation annotation) async {}

  @override
  Future<void> deleteAnnotation(String cfi) async {}

  @override
  Future<List<String>> getChapterParagraphs() async => const ['Paragraph'];

  @override
  Future<void> highlightTtsParagraph(int index) async {}

  @override
  Future<void> clearTtsHighlight() async {}

  @override
  Future<void> dispose() async {
    _state = ReaderEngineState.disposed;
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

List<int> _buildSyntheticEpub({
  required String opfXml,
  Map<String, List<int>> extraFiles = const {},
}) {
  final archive = Archive();

  void addString(String path, String content) {
    final data = utf8.encode(content);
    archive.addFile(ArchiveFile(path, data.length, data));
  }

  addString(
    'META-INF/container.xml',
    '<?xml version="1.0" encoding="UTF-8"?>'
        '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
        '<rootfiles><rootfile full-path="OEBPS/content.opf" '
        'media-type="application/oebps-package+xml"/></rootfiles></container>',
  );
  addString('OEBPS/content.opf', opfXml);
  for (final entry in extraFiles.entries) {
    archive.addFile(
      ArchiveFile(entry.key, entry.value.length, entry.value),
    );
  }
  return ZipEncoder().encode(archive);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FoliateLayout mobile-first breakpoints', () {
    test('phone landscape and tablets stay in mobile HUD', () {
      expect(
        FoliateLayout.useDesktopChromeForMetrics(
          screenSize: const Size(904, 407),
          platform: TargetPlatform.android,
          isWeb: false,
        ),
        isFalse,
      );
      expect(
        FoliateLayout.useDesktopChromeForMetrics(
          screenSize: const Size(1024, 768),
          platform: TargetPlatform.android,
          isWeb: false,
        ),
        isFalse,
      );
      expect(
        FoliateLayout.useDesktopChromeForMetrics(
          screenSize: const Size(1024, 768),
          platform: TargetPlatform.linux,
          isWeb: false,
        ),
        isFalse,
      );
    });

    test('two-page spread activates only in wide landscape when enabled', () {
      expect(
        FoliateLayout.useTwoPageSpread(
          width: 900,
          height: 400,
          twoPagesLandscape: true,
          isDesktopChrome: false,
        ),
        isTrue,
      );
      expect(
        FoliateLayout.useTwoPageSpread(
          width: 900,
          height: 400,
          twoPagesLandscape: false,
          isDesktopChrome: false,
        ),
        isFalse,
      );
    });
  });

  group('EpubService namespace-agnostic metadata & spine fallback', () {
    test('extracts non-dc prefixed OPF metadata and round-trips through Book',
        () async {
      final opf = '''<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" xmlns:ns0="http://purl.org/dc/elements/1.1/">
  <metadata>
    <ns0:title>Namespaced Title</ns0:title>
    <ns0:creator role="aut">Primary Author</ns0:creator>
    <ns0:publisher>Foliate Press</ns0:publisher>
    <ns0:language>en</ns0:language>
    <ns0:date>2025-05-01</ns0:date>
    <ns0:description>&lt;p&gt;Rich &lt;b&gt;summary&lt;/b&gt; text.&lt;/p&gt;</ns0:description>
    <ns0:subject>Sci-Fi</ns0:subject>
    <ns0:subject>Classics</ns0:subject>
  </metadata>
  <manifest/>
  <spine/>
</package>''';

      final bytes = _buildSyntheticEpub(opfXml: opf);
      final tempDir = Directory.systemTemp.createTempSync('epub_meta_ns_');
      try {
        final book = await EpubService.parseEpubBytes(
          bytes: Uint8List.fromList(bytes),
          coversDir: tempDir,
        );

        expect(book.title, 'Namespaced Title');
        expect(book.author, 'Primary Author');
        expect(book.publisher, 'Foliate Press');
        expect(book.language, 'en');
        expect(book.publishedDate, '2025-05-01');
        expect(book.description, 'Rich summary text.');
        expect(book.subjects, containsAll(['Sci-Fi', 'Classics']));

        final restored = Book.fromMap(book.toMap());
        expect(restored.publisher, 'Foliate Press');
        expect(restored.language, 'en');
        expect(restored.description, 'Rich summary text.');
        expect(restored.subjects, equals(book.subjects));
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('falls back to spine XHTML title and first image when OPF omits them',
        () async {
      final opf = '''<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="2.0">
  <metadata/>
  <manifest>
    <item id="ch1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine>
    <itemref idref="ch1"/>
  </spine>
</package>''';
      final ch1 = '''<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml">
  <head><title>Spine Fallback Title</title></head>
  <body>
    <img src="../images/fallback.png" alt="Cover"/>
    <p>Opening paragraph.</p>
  </body>
</html>''';
      final pngBytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
      );

      final bytes = _buildSyntheticEpub(
        opfXml: opf,
        extraFiles: {
          'OEBPS/text/ch1.xhtml': utf8.encode(ch1),
          'OEBPS/images/fallback.png': pngBytes,
        },
      );
      final tempDir = Directory.systemTemp.createTempSync('epub_meta_spine_');
      try {
        final book = await EpubService.parseEpubBytes(
          bytes: Uint8List.fromList(bytes),
          coversDir: tempDir,
        );

        expect(book.title, 'Spine Fallback Title');
        expect(book.coverUri, isNotNull);
        expect(File(book.coverUri!).existsSync(), isTrue);
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });
  });

  group('Dictionary IPA enrichment & Pronunciation UI', () {
    test('mergeEntries backfills phonetic IPA onto Wiktionary entry', () {
      const wiktionary = DictionaryEntry(
        word: 'ephemeral',
        meanings: [
          DictionaryMeaning(
            partOfSpeech: 'adjective',
            definitions: ['Lasting for a short time.'],
          ),
        ],
      );
      const freeDict = DictionaryEntry(
        word: 'ephemeral',
        phonetic: '/ɪˈfɛm.ə.ɹəl/',
        audioUrl: 'https://example.com/ephemeral.mp3',
        meanings: [
          DictionaryMeaning(
            partOfSpeech: 'adjective',
            definitions: ['Short-lived.'],
          ),
        ],
      );

      final merged = DictionaryService.mergeEntries(wiktionary, freeDict);
      expect(merged, isNotNull);
      expect(merged!.phonetic, '/ɪˈfɛm.ə.ɹəl/');
      expect(merged.audioUrl, 'https://example.com/ephemeral.mp3');
      expect(merged.meanings.first.definitions.first,
          'Lasting for a short time.');
    });

    testWidgets(
        'DictionaryLookupSheet renders Pronunciation section and speaks word',
        (tester) async {
      final tts = _StubTtsService();
      const entry = DictionaryEntry(
        word: 'lucid',
        phonetic: '/ˈluː.sɪd/',
        meanings: [
          DictionaryMeaning(
            partOfSpeech: 'adjective',
            definitions: ['Expressed clearly; easy to understand.'],
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AdwaitaTheme.dark(),
          home: Scaffold(
            body: DictionaryLookupSheet(
              query: 'lucid',
              initialEntry: entry,
              ttsService: tts,
            ),
          ),
        ),
      );

      expect(find.text('Pronunciation'), findsOneWidget);
      expect(find.text('/ˈluː.sɪd/'), findsWidgets);
      expect(find.text('Listen'), findsOneWidget);

      await tester.tap(find.text('Listen'));
      await tester.pump();
      expect(tts.spokenWords, ['lucid']);
      await tester.pump(const Duration(milliseconds: 700));
    });
  });

  group('Reader top bar, scroll footer & dynamic selection bar', () {
    testWidgets('ReaderTopBar uses tune/settings icon instead of Aa',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AdwaitaTheme.dark(),
          home: Scaffold(
            body: Stack(
              children: [
                ReaderTopBar(
                  title: 'Test Chapter',
                  isBookmarked: false,
                  onBack: () {},
                  onSearch: () {},
                  onToggleBookmark: () {},
                  onOpenToc: () {},
                  onOpenAppearance: () {},
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.byIcon(Icons.tune_rounded), findsOneWidget);
      expect(find.text('Aa'), findsNothing);
    });

    testWidgets('ScrollModeMarginaliaFooter docks chapter and progress together',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AdwaitaTheme.dark(),
          home: Scaffold(
            body: Stack(
              children: [
                ScrollModeMarginaliaFooter(
                  chapterTitle: 'Chapter IV: Into the Void',
                  location: const ReadingLocation(
                    cfi: 'epubcfi(/6/4!/4/2)',
                    fraction: 0.5,
                    percentage: 50.0,
                    currentLocation: 12,
                    totalLocations: 24,
                  ),
                  percentage: 50.0,
                  displayType: ProgressDisplayType.pageNumber,
                  displayLocation: ProgressDisplayLocation.bottomCenter,
                  backgroundColor: const Color(0xFF1E1D1B),
                  foregroundColor: const Color(0xFFF6F5F4),
                  onCycleDisplayType: () {},
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('Chapter IV: Into the Void'), findsOneWidget);
      expect(find.text('Page 12 of 24'), findsOneWidget);
    });

    testWidgets(
        'ReaderAnnotationBar flips to top when bottom-half text is selected',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final engine = _StubSelectionReaderEngine();
      const book = Book(
        hash: 'sel-test-book',
        title: 'Selection Test Book',
        addedAt: 1725458000000,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AdwaitaTheme.dark(),
          home: ReaderScreen(
            book: book,
            engine: engine,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Emit a bottom-line selection (anchorYFraction = 0.85 > 0.58)
      engine.emitSelection(
        const ReaderTextSelection(
          text: 'bottom',
          cfi: 'epubcfi(/6/2!/4/2)',
          anchorYFraction: 0.85,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final barFinder = find.byType(ReaderAnnotationBar);
      expect(barFinder, findsOneWidget);
      final topRect = tester.getRect(barFinder);
      expect(topRect.top, lessThan(200));

      // Emit a top-line selection (anchorYFraction = 0.2 < 0.58)
      engine.emitSelection(
        const ReaderTextSelection(
          text: 'top',
          cfi: 'epubcfi(/6/2!/4/2)',
          anchorYFraction: 0.2,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final bottomRect = tester.getRect(barFinder);
      expect(bottomRect.bottom, greaterThan(600));
    });
  });

  group('Standalone image promotion & high-DPR sizing', () {
    test(
        'promotes <p><img>, <div><a><img></a></div>, and <p><svg><image/></svg></p> to full-size EpubImageBlock',
        () async {
      const html = '''<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:xlink="http://www.w3.org/1999/xlink">
  <body>
    <p class="center"><img src="images/backcover.png" alt="Back Cover"/></p>
    <div class="cover"><a href="ch1.xhtml"><img src="images/plate.png" width="600px" height="900px"/></a></div>
    <p><svg viewBox="0 0 800 1200"><image xlink:href="images/svgcover.png"/></svg></p>
    <p>Inline <img src="icons/star.png"/> icon inside prose.</p>
  </body>
</html>''';

      final chapter = await EpubBlockParser.parseInBackground(
        spineIndex: 0,
        href: 'ch1.xhtml',
        archivePath: 'OEBPS/ch1.xhtml',
        defaultTitle: 'Back Cover',
        rawHtml: html,
      );

      final imageBlocks = chapter.blocks.whereType<EpubImageBlock>().toList();
      expect(imageBlocks.length, 3);
      expect(imageBlocks[0].archivePath, 'OEBPS/images/backcover.png');
      expect(imageBlocks[1].archivePath, 'OEBPS/images/plate.png');
      expect(imageBlocks[1].intrinsicWidth, 600);
      expect(imageBlocks[1].intrinsicHeight, 900);
      expect(imageBlocks[2].archivePath, 'OEBPS/images/svgcover.png');
      expect(imageBlocks[2].intrinsicWidth, 800);
      expect(imageBlocks[2].intrinsicHeight, 1200);

      // Prose-mixed inline image remains an inline run
      final textBlocks = chapter.blocks.whereType<EpubTextBlock>().toList();
      expect(textBlocks.length, 1);
      expect(
        textBlocks.first.runs.any(
          (r) => r.inlineImageArchivePath == 'OEBPS/icons/star.png',
        ),
        isTrue,
      );

      // Verify pagination allocates full content width instead of tiny 20px icon height
      final layout = NativePaginator.paginateChapter(
        chapter: chapter,
        settings: const ReaderSettings(),
        contentSize: const Size(360, 640),
        textColor: const Color(0xFFF6F5F4),
      );
      final imageSlices = layout.pages
          .expand((p) => p.slices)
          .whereType<NativeImageSlice>()
          .toList();
      expect(imageSlices.length, 3);
      expect(imageSlices.first.displayWidth, 360);
      expect(imageSlices.first.displayHeight, greaterThan(300));
    });

    testWidgets(
        'NativePageContentView renders promoted raster images at full displayWidth on 3x DPR screens',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pngBytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
      );
      const imgBlock = EpubImageBlock(
        id: 'back_cover_img',
        domPath: [2],
        startCharOffset: 0,
        endCharOffset: 0,
        archivePath: 'OEBPS/images/backcover.png',
      );
      const page = NativePage(
        spineIndex: 0,
        pageIndexInChapter: 0,
        chapterTitle: 'Back Cover',
        startCharOffset: 0,
        endCharOffset: 0,
        cfi: 'epubcfi(/6/2!/4/2)',
        excerpt: '',
        slices: [
          NativeImageSlice(
            block: imgBlock,
            displayWidth: 320,
            displayHeight: 460,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AdwaitaTheme.dark(),
          home: Scaffold(
            body: Center(
              child: NativePageContentView(
                page: page,
                settings: const ReaderSettings(),
                backgroundColor: const Color(0xFF1E1D1B),
                foregroundColor: const Color(0xFFF6F5F4),
                accentColor: Colors.orange,
                annotationsByCfi: const {},
                loadAssetBytes: (_) async => pngBytes,
                onSelectionChanged: (_) {},
                onAnnotationTap: (_) {},
                onLinkTap: (_, _, _) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final imgFinder = find.byType(Image);
      expect(imgFinder, findsOneWidget);
      final renderedSize = tester.getSize(imgFinder);
      expect(renderedSize.width, equals(320));
    });
  });

  group('Library pinning, FAB, Yearly progress fill & Default settings', () {
    testWidgets(
        'LibraryScreen sorts pinned books first, shows heart marker, and removes inline plus button',
        (tester) async {
      const bookNormal = Book(
        hash: 'book-a',
        title: 'Normal Book',
        author: 'Author A',
        addedAt: 1000,
      );
      const bookPinned = Book(
        hash: 'book-b',
        title: 'Pinned Book',
        author: 'Author B',
        isPinned: true,
        addedAt: 2000,
      );
      const bookFavorite = Book(
        hash: 'book-c',
        title: 'Favorite Book',
        author: 'Author C',
        isFavorite: true,
        addedAt: 3000,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AdwaitaTheme.dark(),
          home: Scaffold(
            body: LibraryScreen(
              books: const [bookNormal, bookFavorite, bookPinned],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Plus icon removed from filter bar in favor of static bottom-right FAB
      expect(find.byIcon(Icons.add_rounded), findsNothing);
      // Favorite heart & pin markers render on cards
      expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
      expect(find.byIcon(Icons.push_pin_rounded), findsOneWidget);

      // Pinned book appears first (top-left of grid before Normal Book)
      final pinnedPos = tester.getTopLeft(find.text('Pinned Book').first);
      final normalPos = tester.getTopLeft(find.text('Normal Book').first);
      expect(pinnedPos.dy <= normalPos.dy, isTrue);
      if ((pinnedPos.dy - normalPos.dy).abs() < 2) {
        expect(pinnedPos.dx, lessThan(normalPos.dx));
      }
    });

    testWidgets(
        'MainShell shows static bottom-right FAB on Home/Library and no redundant palette button',
        (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('foliate_mainshell_test_');
      StorageService.instance.resetForTesting();
      StorageService.instance.setAppDocDirForTesting(tempDir);
      addTearDown(() {
        StorageService.instance.resetForTesting();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });
      SharedPreferences.setMockInitialValues({
        'foliate_first_launch_completed': true,
      });
      tester.view.physicalSize = const Size(520, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AdwaitaTheme.dark(),
            home: const MainShell(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 3));

      expect(find.byIcon(Icons.palette_outlined), findsNothing);
      expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsOneWidget);
      final fabRect = tester.getRect(find.byType(FloatingActionButton));
      expect(fabRect.right, greaterThan(420));
      expect(fabRect.bottom, greaterThan(600));
    });

    testWidgets(
        'YearlyBooksReadSection shows grayscale top-to-bottom fill for active books',
        (tester) async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final finished = Book(
        hash: 'yr-fin',
        title: 'Finished Tale',
        author: 'Author 1',
        percentage: 100.0,
        addedAt: nowMs,
        lastReadAt: nowMs,
      );
      final reading = Book(
        hash: 'yr-read',
        title: 'Halfway Odyssey',
        author: 'Author 2',
        percentage: 42.0,
        addedAt: nowMs,
        lastReadAt: nowMs,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AdwaitaTheme.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: YearlyBooksReadSection(
                books: [finished, reading],
                habits: const ReadingHabits(booksFinishedThisYear: ['yr-fin']),
                onBookTap: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1 book finished · 1 reading'), findsOneWidget);
      expect(find.text('Finished Tale'), findsOneWidget);
      expect(find.text('Halfway Odyssey'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      expect(find.text('42%'), findsOneWidget);
      expect(find.byType(ColorFiltered), findsWidgets);
    });

    testWidgets(
        'SettingsSheet includes Default Reading Settings and omits About section',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AdwaitaTheme.dark(),
            home: const Scaffold(
              body: SettingsSheet(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Default Reading Settings'), findsOneWidget);
      expect(find.text('About'), findsNothing);
      expect(find.text('Foliate Mobile'), findsNothing);
      expect(find.text('foliate-js Engine Active'), findsNothing);
    });

    test(
        'StorageService isolates global defaults from per-book remembered overrides',
        () async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService.instance;

      const globalDefaults = ReaderSettings(
        fontSize: 20.0,
        fontFamily: 'lora',
        pageAnimationMode: PageAnimationMode.fade,
      );
      await storage.saveDefaultReaderSettings(globalDefaults);

      // Unopened book inherits global defaults
      final unopened = await storage.getBookSettings('unopened-hash');
      expect(unopened.fontSize, 20.0);
      expect(unopened.fontFamily, 'lora');
      expect(unopened.pageAnimationMode, PageAnimationMode.fade);

      // Modifying a specific book persists only for that book
      final customBookA = globalDefaults.copyWith(
        fontSize: 14.0,
        fontFamily: 'literata',
      );
      await storage.saveBookSettings('book-a-hash', customBookA);

      final loadedA = await storage.getBookSettings('book-a-hash');
      final loadedDefaults = await storage.getDefaultReaderSettings();
      final loadedUnopenedB = await storage.getBookSettings('book-b-hash');

      expect(loadedA.fontSize, 14.0);
      expect(loadedA.fontFamily, 'literata');
      expect(loadedDefaults.fontSize, 20.0);
      expect(loadedDefaults.fontFamily, 'lora');
      expect(loadedUnopenedB.fontSize, 20.0);

      // Resetting book A reverts to global defaults
      final resetA = await storage.resetBookSettingsToDefault('book-a-hash');
      expect(resetA.fontSize, 20.0);
      expect(resetA.fontFamily, 'lora');
    });
  });

  group('Reading timer precision, serialized persistence & touch selection', () {
    test(
        'ReadingHabits.recordSession accumulates exact seconds without rounding up partial minutes',
        () {
      final day = DateTime.now();
      final dayKey = ReadingHabits.formatDate(day);

      var habits = const ReadingHabits();
      habits = habits.recordSession(45, now: day);
      expect(habits.dailyHistorySeconds[dayKey], 45);
      expect(habits.dailyHistory[dayKey], 0);
      expect(habits.todayMinutesRead, 0);

      // Adding another 30s crosses 1 minute (75s ~/ 60 == 1 min, not 2 min)
      habits = habits.recordSession(30, now: day);
      expect(habits.dailyHistorySeconds[dayKey], 75);
      expect(habits.dailyHistory[dayKey], 1);
      expect(habits.todayMinutesRead, 1);

      // Round-trip preserves dailyHistorySeconds
      final decoded = ReadingHabits.fromMap(habits.toMap());
      expect(decoded.dailyHistorySeconds[dayKey], 75);
      expect(decoded.dailyHistory[dayKey], 1);
    });

    test(
        'StorageService serializes concurrent progress and reading-time writes without clobbering progress',
        () async {
      StorageService.instance.resetForTesting();
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService.instance;
      const book = Book(
        hash: 'race-book',
        title: 'Race Book',
        author: 'Author',
        percentage: 10.0,
        cfi: 'epubcfi(/6/2!/4/0)',
        chapterIndex: 0,
        charOffset: 0,
        addedAt: 1000,
      );
      await storage.saveBook(book);

      // Fire progress update and reading time update concurrently
      await Future.wait([
        storage.updateBookProgress(
          'race-book',
          percentage: 68.5,
          cfi: 'epubcfi(/6/6!/4/120)',
          chapterIndex: 2,
          charOffset: 120,
        ),
        storage.recordReadingTime(90, bookHash: 'race-book'),
        storage.togglePinned('race-book'),
      ]);

      final books = await storage.getBooks();
      expect(books, hasLength(1));
      final updated = books.first;
      expect(updated.percentage, 68.5);
      expect(updated.cfi, 'epubcfi(/6/6!/4/120)');
      expect(updated.chapterIndex, 2);
      expect(updated.charOffset, 120);
      expect(updated.totalReadingTimeMs, 90000);
      expect(updated.isPinned, isTrue);
      expect(updated.updatedAt, greaterThan(0));
    });

    test(
        'NativeFlutterReaderEngine.openBook prioritizes initialCfi over stale Book fields',
        () async {
      const opf = '''<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>Anchor Priority Book</dc:title>
    <dc:creator>Tester</dc:creator>
  </metadata>
  <manifest>
    <item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="c2" href="ch2.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine>
    <itemref idref="c1"/>
    <itemref idref="c2"/>
  </spine>
</package>''';

      final epubBytes = Uint8List.fromList(
        _buildSyntheticEpub(
          opfXml: opf,
          extraFiles: {
            'OEBPS/ch1.xhtml': utf8.encode(
              '<html><body><h1>One</h1><p>First chapter body.</p></body></html>',
            ),
            'OEBPS/ch2.xhtml': utf8.encode(
              '<html><body><h1>Two</h1><p>Second chapter body.</p></body></html>',
            ),
          },
        ),
      );

      final engine = NativeFlutterReaderEngine();
      addTearDown(engine.dispose);

      const staleBook = Book(
        hash: 'anchor-priority-book',
        title: 'Anchor Priority Book',
        author: 'Tester',
        chapterIndex: 0,
        charOffset: 0,
        cfi: 'epubcfi(/6/2!/4/0)',
        addedAt: 1000,
      );

      await engine.openBook(
        ReaderBookSource(book: staleBook, bytes: epubBytes),
        initialCfi: 'epubcfi(/6/4!/4/0)',
      );

      expect(engine.state, ReaderEngineState.ready);
      expect(engine.currentLocation?.chapterIndex, 1);
    });

    testWidgets(
        'NativePageContentView supports touch-first long-press & drag word selection without SelectionArea',
        (tester) async {
      tester.view.physicalSize = const Size(400, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const textBlock = EpubTextBlock(
        id: 'p-select',
        domPath: [2],
        startCharOffset: 0,
        endCharOffset: 38,
        tag: 'p',
        runs: [
          EpubInlineRun(
            text: 'Touch selection works seamlessly here.',
            startCharOffset: 0,
            endCharOffset: 38,
          ),
        ],
        css: CssStyleRule.empty,
        plainText: 'Touch selection works seamlessly here.',
      );

      const page = NativePage(
        spineIndex: 0,
        pageIndexInChapter: 0,
        chapterTitle: 'Selection Chapter',
        startCharOffset: 0,
        endCharOffset: 38,
        cfi: 'epubcfi(/6/2!/4/0)',
        excerpt: 'Touch selection works seamlessly here.',
        slices: [
          NativeTextSlice(
            block: textBlock,
            localStartChar: 0,
            localEndChar: 38,
            isFirstFragment: true,
            isLastFragment: true,
            estimatedHeight: 40,
          ),
        ],
      );

      final activeStates = <bool>[];
      ReaderTextSelection? latestSelection;
      var clearEpoch = 0;

      Widget buildSubject() => MaterialApp(
            theme: AdwaitaTheme.dark(),
            home: Scaffold(
              body: SizedBox(
                width: 360,
                height: 500,
                child: NativePageContentView(
                  page: page,
                  settings: const ReaderSettings(),
                  backgroundColor: const Color(0xFF1E1D1B),
                  foregroundColor: const Color(0xFFF6F5F4),
                  accentColor: Colors.orange,
                  annotationsByCfi: const {},
                  selectionClearEpoch: clearEpoch,
                  loadAssetBytes: (_) async => null,
                  onSelectionActiveChanged: activeStates.add,
                  onSelectionChanged: (sel) => latestSelection = sel,
                  onAnnotationTap: (_) {},
                  onLinkTap: (_, _, _) {},
                ),
              ),
            ),
          );

      await tester.pumpWidget(buildSubject());
      await tester.pumpAndSettle();

      // Verify SelectionArea is no longer wrapped inside NativePageContentView
      expect(find.byType(SelectionArea), findsNothing);

      final textOrigin = tester.getTopLeft(find.byType(RichText).first);
      final gesture = await tester.startGesture(textOrigin + const Offset(10, 10));
      // Hold past long-press threshold, then drag right across words
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveBy(const Offset(110, 0));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();

      expect(activeStates, contains(true));
      expect(latestSelection, isNotNull);
      expect(latestSelection!.text.trim(), isNotEmpty);
      expect(latestSelection!.anchorYFraction, isNotNull);

      // Clearing selection via selectionClearEpoch unlocks PageView physics
      clearEpoch = 1;
      await tester.pumpWidget(buildSubject());
      await tester.pumpAndSettle();
      expect(activeStates.last, isFalse);
    });
  });
}
