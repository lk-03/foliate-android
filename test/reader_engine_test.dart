import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foliate/models/models.dart';
import 'package:foliate/reader/reader.dart';
import 'package:foliate/screens/reader_screen.dart';
import 'package:foliate/theme/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeReaderEngine implements ReaderEngine {
  final _stateController = StreamController<ReaderEngineState>.broadcast();
  final _errorController = StreamController<String>.broadcast();
  final _locationController = StreamController<ReadingLocation>.broadcast();
  final _tocController = StreamController<List<TOCItem>>.broadcast();
  final _selectionController = StreamController<ReaderTextSelection?>.broadcast();
  final _annotationTapController = StreamController<String>.broadcast();
  final _toggleControlsController = StreamController<void>.broadcast();

  ReaderEngineState _state = ReaderEngineState.idle;
  ReadingLocation? _location;
  List<TOCItem> _toc = const [];
  ReaderSettings _settings = const ReaderSettings();

  int nextCalls = 0;
  int prevCalls = 0;
  final List<String> targetedHrefs = [];
  final List<double> scrubbedPercentages = [];
  final List<ReaderSettings> appliedSettings = [];
  final List<Annotation> addedAnnotations = [];

  @override
  String get engineName => 'fake';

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
  List<TOCItem> get tableOfContents => _toc;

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

  @override
  Future<void> openBook(
    ReaderBookSource source, {
    String? initialCfi,
    ReaderSettings? initialSettings,
    List<Annotation> initialAnnotations = const [],
  }) async {
    if (initialSettings != null) {
      _settings = initialSettings;
    }
    _toc = const [
      TOCItem(label: 'Chapter 1: Opening', href: 'ch1.xhtml'),
      TOCItem(label: 'Chapter 2: Middle', href: 'ch2.xhtml'),
    ];
    _location = const ReadingLocation(
      cfi: 'epubcfi(/6/2!/4/2)',
      fraction: 0.1,
      percentage: 10.0,
      currentLocation: 5,
      totalLocations: 50,
      currentSection: 1,
      totalSections: 2,
      sectionTitle: 'Chapter 1: Opening',
    );
    _state = ReaderEngineState.ready;
    _stateController.add(ReaderEngineState.ready);
    _tocController.add(_toc);
    _locationController.add(_location!);
  }

  @override
  Widget buildView(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _toggleControlsController.add(null),
      child: const ColoredBox(
        key: Key('fake-reader-surface'),
        color: Color(0xFF1E1D1B),
        child: Center(child: Text('Fake Engine Viewport')),
      ),
    );
  }

  @override
  Future<void> applySettings(ReaderSettings settings) async {
    _settings = settings;
    appliedSettings.add(settings);
  }

  @override
  Future<String?> getCurrentPageText() async => 'Fake page excerpt';

  @override
  Future<void> nextPage() async => nextCalls++;

  @override
  Future<void> previousPage() async => prevCalls++;

  @override
  Future<void> goToTarget(String cfiOrHref) async {
    targetedHrefs.add(cfiOrHref);
  }

  @override
  Future<void> goToPercentage(double percentage) async {
    scrubbedPercentages.add(percentage);
  }

  @override
  Future<void> goToLocation(int location) async {}

  @override
  Future<void> historyBack() async {}

  @override
  Future<void> historyForward() async {}

  @override
  Stream<SearchSection> search(String query, {bool matchCase = false}) async* {
    yield SearchSection(
      label: 'Chapter 1: Opening',
      subitems: [
        SearchResultItem(
          cfi: 'epubcfi(/6/2!/4/2/10)',
          excerpt: SearchExcerpt(pre: 'Hello ', match: query, post: ' world'),
        ),
      ],
    );
  }

  @override
  Future<void> clearSearch() async {}

  @override
  Future<void> clearSelection() async => _selectionController.add(null);

  @override
  Future<void> loadAnnotations(List<Annotation> annotations) async {}

  @override
  Future<void> addAnnotation(Annotation annotation) async {
    addedAnnotations.add(annotation);
  }

  @override
  Future<void> deleteAnnotation(String cfi) async {}

  @override
  Future<List<String>> getChapterParagraphs() async => const ['Paragraph 1'];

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async => '.',
    );
  });

  group('FoliateWebViewReaderEngine Adapter Tests', () {
    test('Transitions lifecycle and deduplicates RELOCATE + PROGRESS_UPDATE', () async {
      final engine = FoliateWebViewReaderEngine();
      final bridge = engine.bridgeForTesting;

      final states = <ReaderEngineState>[];
      final locations = <ReadingLocation>[];
      final stateSub = engine.stateStream.listen(states.add);
      final locSub = engine.locationStream.listen(locations.add);

      final dummyBytes = Uint8List.fromList([1, 2, 3, 4]);
      await engine.openBook(
        ReaderBookSource(
          book: const Book(
            hash: 'h1',
            title: 'Book',
            author: 'Author',
            addedAt: 1000,
          ),
          bytes: dummyBytes,
        ),
      );
      expect(engine.state, equals(ReaderEngineState.loading));

      bridge.handleMessage(jsonEncode({'type': 'WEBVIEW_READY'}));
      await Future<void>.delayed(Duration.zero);
      expect(engine.state, equals(ReaderEngineState.ready));
      expect(states, containsAllInOrder([ReaderEngineState.loading, ReaderEngineState.ready]));

      bridge.handleMessage(jsonEncode({
        'type': 'RELOCATE',
        'payload': {
          'cfi': 'epubcfi(/6/4!/4/2)',
          'fraction': 0.254,
          'percentage': 25.4,
          'excerpt': 'Rich excerpt text',
          'location': {'current': 10, 'total': 40},
        },
      }));
      bridge.handleMessage(jsonEncode({
        'type': 'PROGRESS_UPDATE',
        'payload': {
          'cfi': 'epubcfi(/6/4!/4/2)',
          'fraction': 0.254,
          'percentage': 25,
          'location': {'current': 10, 'total': 40},
        },
      }));
      await Future<void>.delayed(Duration.zero);

      expect(locations.length, equals(1));
      expect(engine.currentLocation?.percentage, equals(25.4));
      expect(engine.currentLocation?.excerpt, equals('Rich excerpt text'));

      await stateSub.cancel();
      await locSub.cancel();
      await engine.dispose();
    });

    test('Streams search results, selection, TOC, and TTS paragraphs', () async {
      final engine = FoliateWebViewReaderEngine();
      final bridge = engine.bridgeForTesting;
      bridge.handleMessage(jsonEncode({'type': 'WEBVIEW_READY'}));

      final tocFuture = engine.tocStream.first;
      bridge.handleMessage(jsonEncode({
        'type': 'TOC_READY',
        'payload': [
          {'label': 'Intro', 'href': 'intro.xhtml'},
        ],
      }));
      final toc = await tocFuture;
      expect(toc.single.label, equals('Intro'));

      final selFuture = engine.selectionStream.first;
      bridge.handleMessage(jsonEncode({
        'type': 'TEXT_SELECTED',
        'payload': {'text': 'Selected passage', 'cfi': 'epubcfi(/6/2!/4)'},
      }));
      final selection = await selFuture;
      expect(selection?.text, equals('Selected passage'));

      final searchFuture = engine.search('passage').toList();
      bridge.handleMessage(jsonEncode({
        'type': 'SEARCH_RESULT',
        'payload': {
          'label': 'Intro',
          'subitems': [
            {
              'cfi': 'epubcfi(/6/2!/4)',
              'excerpt': {'pre': 'A ', 'match': 'passage', 'post': ' here'},
            }
          ],
        },
      }));
      bridge.handleMessage(jsonEncode({'type': 'SEARCH_DONE'}));
      final results = await searchFuture;
      expect(results.single.subitems.single.excerpt.match, equals('passage'));

      final ttsFuture = engine.getChapterParagraphs();
      bridge.handleMessage(jsonEncode({
        'type': 'TTS_TEXT',
        'payload': {'paragraphs': ['One.', 'Two.']},
      }));
      expect(await ttsFuture, equals(['One.', 'Two.']));

      await engine.dispose();
    });
  });

  group('NativeFlutterReaderEngine Adapter Tests', () {
    test('Opens EPUB bytes, exposes TOC/location, searches, and updates settings', () async {
      final dummyFile = File('assets/dummy.epub');
      expect(dummyFile.existsSync(), isTrue);
      final bytes = dummyFile.readAsBytesSync();

      final engine = NativeFlutterReaderEngine();
      const book = Book(
        hash: 'dummy-hash',
        title: 'Dummy',
        author: 'Author',
        addedAt: 1000,
      );

      await engine.openBook(ReaderBookSource(book: book, bytes: bytes));
      expect(engine.state, equals(ReaderEngineState.ready));
      expect(engine.tableOfContents, isNotEmpty);
      expect(engine.currentLocation, isNotNull);

      final paras = await engine.getChapterParagraphs();
      expect(paras, isNotEmpty);
      final token = paras.first
          .split(RegExp(r'\s+'))
          .firstWhere((w) => w.replaceAll(RegExp(r'[^a-zA-Z]'), '').length >= 4,
              orElse: () => '');
      if (token.isNotEmpty) {
        final clean = token.replaceAll(RegExp(r'[^a-zA-Z]'), '');
        final hits = await engine.search(clean).toList();
        expect(hits, isNotEmpty);
      }

      const updated = ReaderSettings(fontSize: 22.0, theme: ReaderThemeMode.sepia);
      await engine.applySettings(updated);
      expect(engine.settings.fontSize, equals(22.0));
      expect(engine.settings.theme, equals(ReaderThemeMode.sepia));

      await engine.dispose();
    });
  });

  group('ReaderScreen Seam Injection Test', () {
    testWidgets('ReaderScreen runs with any injected ReaderEngine without WebView', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final fakeEngine = _FakeReaderEngine();
      addTearDown(() => fakeEngine.dispose());

      const book = Book(
        hash: 'fake-book-hash',
        title: 'Fake Book',
        author: 'Author',
        filePath: 'assets/dummy.epub',
        addedAt: 1000,
      );

      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(
            extensions: [FoliateThemeColors.dark],
          ),
          home: ReaderScreen(
            book: book,
            engine: fakeEngine,
          ),
        ),
      );

      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('fake-reader-surface')), findsOneWidget);

      // Tap center to open HUD, then open the TOC modal sheet
      await tester.tapAt(tester.getCenter(find.byType(ReaderScreen)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byIcon(Icons.format_list_bulleted_rounded));
      await tester.pumpAndSettle();

      expect(find.text('Chapter 1: Opening'), findsOneWidget);

      await tester.tap(find.text('Chapter 2: Middle'));
      await tester.pump();
      expect(fakeEngine.targetedHrefs, contains('ch2.xhtml'));
    });
  });
}
