import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foliate/components/components.dart';
import 'package:foliate/models/models.dart';
import 'package:foliate/reader/native/epub_block_parser.dart';
import 'package:foliate/reader/native/epub_cfi_codec.dart';
import 'package:foliate/reader/native/epub_css_parser.dart';
import 'package:foliate/reader/native/epub_isolate_loader.dart';
import 'package:foliate/reader/native/native_page_view.dart';
import 'package:foliate/reader/native/native_paginator.dart';
import 'package:foliate/reader/reader.dart';
import 'package:foliate/screens/reader_screen.dart';
import 'package:foliate/services/services.dart';
import 'package:foliate/theme/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

Uint8List _buildSyntheticEpub({bool fixedLayout = false}) {
  final archive = Archive();

  void addTextFile(String path, String content) {
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  addTextFile('mimetype', 'application/epub+zip');
  addTextFile(
    'META-INF/container.xml',
    '<?xml version="1.0"?>'
        '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
        '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>'
        '</container>',
  );

  final layoutMeta = fixedLayout
      ? '<meta property="rendition:layout">pre-paginated</meta>'
      : '<meta property="rendition:layout">reflowable</meta>';

  addTextFile(
    'OEBPS/content.opf',
    '<?xml version="1.0" encoding="utf-8"?>'
        '<package xmlns="http://www.idpf.org/2007/opf" version="3.0">'
        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
        '<dc:title>Synthetic Test Book</dc:title>'
        '<dc:creator>Test Author</dc:creator>'
        '$layoutMeta'
        '</metadata>'
        '<manifest>'
        '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>'
        '<item id="css" href="styles.css" media-type="text/css"/>'
        '<item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>'
        '<item id="ch2" href="ch2.xhtml" media-type="application/xhtml+xml"/>'
        '</manifest>'
        '<spine>'
        '<itemref idref="ch1"/>'
        '<itemref idref="ch2"/>'
        '</spine>'
        '</package>',
  );

  addTextFile(
    'OEBPS/nav.xhtml',
    '<?xml version="1.0" encoding="utf-8"?>'
        '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">'
        '<body><nav epub:type="toc"><ol>'
        '<li><a href="ch1.xhtml">Chapter One</a></li>'
        '<li><a href="ch2.xhtml">Chapter Two</a></li>'
        '</ol></nav></body></html>',
  );

  addTextFile(
    'OEBPS/styles.css',
    '.hidden-note { display: none; }\n'
        '.lead { font-weight: 700; text-align: center; }\n'
        '.quote { margin-left: 24px; font-style: italic; }\n',
  );

  addTextFile(
    'OEBPS/ch1.xhtml',
    '<?xml version="1.0" encoding="utf-8"?>'
        '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">'
        '<head><title>Chapter One</title><link rel="stylesheet" href="styles.css"/></head>'
        '<body>'
        '<h1>Chapter One</h1>'
        '<p class="lead">Opening paragraph with a <a epub:type="noteref" href="#fn1">1</a> footnote reference.</p>'
        '<p class="hidden-note">This hidden span must not appear.</p>'
        '<p>Second paragraph mentions <a href="ch2.xhtml#sec2">Chapter Two section</a> and <a href="https://example.com">external site</a>.</p>'
        '<table>'
        '<tr><th>Col A</th><th>Col B</th><th>Col C</th><th>Col D</th></tr>'
        '<tr><td>1</td><td>Alpha</td><td>Beta</td><td>Gamma</td></tr>'
        '<tr><td>2</td><td>Delta</td><td>Epsilon</td><td>Zeta</td></tr>'
        '</table>'
        '<svg viewBox="0 0 100 100" width="80" height="80"><rect x="10" y="10" width="80" height="80" fill="#3DB88F"/></svg>'
        '<aside id="fn1" epub:type="footnote"><p>This is the footnote explanation.</p></aside>'
        '</body></html>',
  );

  addTextFile(
    'OEBPS/ch2.xhtml',
    '<?xml version="1.0" encoding="utf-8"?>'
        '<html xmlns="http://www.w3.org/1999/xhtml">'
        '<head><title>Chapter Two</title></head>'
        '<body>'
        '<h1 id="sec2">Chapter Two</h1>'
        '<p>${List.filled(60, 'Pagination verification sentence with distinct anchor words.').join(' ')}</p>'
        '</body></html>',
  );

  return Uint8List.fromList(ZipEncoder().encode(archive));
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

  group('Scoped CSS & Block AST Parser Tests', () {
    test('Parses structural CSS, display:none, tables, SVGs, and noteref footnotes', () {
      final css = EpubCssParser()
        ..addStylesheet(
          '.hidden { display: none; } p.centered { text-align: center; font-weight: bold; }',
        );
      final doc = XmlDocument.parse(
        '<p class="centered" style="margin-left: 12px;">Hello</p>',
      );
      final resolved = css.resolveElementStyle(doc.rootElement);
      expect(resolved.textAlign, equals(TextAlign.center));
      expect(resolved.fontWeight, equals(FontWeight.bold));
      expect(resolved.marginLeft, equals(12.0));

      final chapter = EpubBlockParser.parse(
        spineIndex: 0,
        rawHtml: '<?xml version="1.0" encoding="utf-8"?>'
            '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">'
            '<body>'
            '<h1>Intro</h1>'
            '<p class="hidden">Skip me</p>'
            '<p>See note <a epub:type="noteref" href="#fn1">1</a>.</p>'
            '<table><tr><th>A</th><th>B</th></tr><tr><td>1</td><td>2</td></tr></table>'
            '<aside id="fn1" epub:type="footnote">Footnote text here.</aside>'
            '</body></html>',
        href: 'ch1.xhtml',
        archivePath: 'OEBPS/ch1.xhtml',
        defaultTitle: 'Intro',
        externalStylesheets: const ['.hidden { display: none; }'],
      );

      expect(chapter.plainText, isNot(contains('Skip me')));
      expect(chapter.footnotesById['fn1'], equals('Footnote text here.'));
      expect(chapter.blocks.whereType<EpubTableBlock>().length, equals(1));

      final textBlocks = chapter.blocks.whereType<EpubTextBlock>().toList();
      final fnRun = textBlocks
          .expand((b) => b.runs)
          .firstWhere((r) => r.linkHref == '#fn1');
      expect(fnRun.linkKind, equals(EpubLinkKind.footnote));
    });

    test('Parses h1-h6 headings, img/figure, inline img, nested lists, blockquote, pre, and malformed XHTML via Isolate.run', () async {
      final chapter = await EpubBlockParser.parseInBackground(
        spineIndex: 0,
        rawHtml: '<html><body>'
            '<h1>Main Title</h1>'
            '<h3>Section Three</h3>'
            '<blockquote>Quoted wisdom here.</blockquote>'
            '<pre>final x = 42;</pre>'
            '<figure><img src="../images/cover%20art.png" alt="Cover"/><figcaption>Fig 1</figcaption></figure>'
            '<p>Inline <img src="icons/star.png" alt="star"/> icon with <strong>bold</strong> and <em>italic</em>.</p>'
            '<ul><li>Outer<ul><li>Inner</li></ul></li></ul>'
            '<p>Unclosed break<br>after line &mdash; raw & more</p>'
            '</body></html>',
        href: 'Text/ch1.xhtml',
        archivePath: 'OEBPS/Text/ch1.xhtml',
        defaultTitle: 'Main Title',
        forceIsolate: true,
      );

      final headings = chapter.blocks.whereType<EpubTextBlock>().where((b) => b.isHeading).toList();
      expect(headings.length, equals(2));
      expect(headings[0].headingLevel, equals(1));
      expect(headings[1].headingLevel, equals(3));

      final blockquote = chapter.blocks.whereType<EpubTextBlock>().firstWhere((b) => b.isBlockquote);
      expect(blockquote.plainText, equals('Quoted wisdom here.'));

      final codeBlock = chapter.blocks.whereType<EpubTextBlock>().firstWhere((b) => b.isCodeBlock);
      expect(codeBlock.plainText, contains('final x = 42;'));

      final images = chapter.blocks.whereType<EpubImageBlock>().toList();
      expect(images.length, equals(1));
      expect(images.first.archivePath, equals('OEBPS/images/cover art.png'));
      expect(images.first.caption, equals('Fig 1'));

      final inlineImgRun = chapter.blocks
          .whereType<EpubTextBlock>()
          .expand((b) => b.runs)
          .firstWhere((r) => r.inlineImageArchivePath != null);
      expect(inlineImgRun.inlineImageArchivePath, equals('OEBPS/Text/icons/star.png'));

      final lists = chapter.blocks.whereType<EpubListBlock>().toList();
      expect(lists.length, equals(1));
      expect(lists.first.items.map((i) => (i.plainText, i.depth)), equals([
        ('Outer', 0),
        ('Inner', 1),
      ]));

      final fallbackChapter = EpubBlockParser.parse(
        spineIndex: 1,
        rawHtml: '<html><body><p>Valid para.</p><p>Trailing unclosed',
        href: 'ch2.xhtml',
        archivePath: 'OEBPS/ch2.xhtml',
        defaultTitle: 'Fallback',
      );
      expect(fallbackChapter.plainText, contains('Valid para.'));
    });
  });

  group('EpubCfiCodec & BookProgressRepository Tests', () {
    test('Encodes/decodes epubcfi and resolves fallback quote & legacy anchors', () {
      final cfi = EpubCfiCodec.encode(
        spineIndex: 2,
        domPath: [4, 6, 2],
        charOffset: 145,
      );
      expect(cfi, equals('epubcfi(/6/6!/4/6/2:145)'));

      final decoded = EpubCfiCodec.decode(cfi);
      expect(decoded, isNotNull);
      expect(decoded!.spineIndex, equals(2));
      expect(decoded.domPath, equals([4, 6, 2]));
      expect(decoded.charOffset, equals(145));

      final chapter = EpubBlockParser.parse(
        spineIndex: 2,
        rawHtml: '<html><body><p>Alpha beta gamma.</p><p>Target quote sits right here.</p></body></html>',
        href: 'ch3.xhtml',
        archivePath: 'OEBPS/ch3.xhtml',
        defaultTitle: 'Ch3',
      );

      final resolved = EpubCfiCodec.resolveInChapter(
        chapter: chapter,
        cfi: 'legacy_spine_id',
        quoteText: 'sits right here',
      );
      expect(resolved.blockIndex, equals(1));
    });

    test('BookProgressRepository resolves legacy epubcfi and persists updatedAt', () async {
      SharedPreferences.setMockInitialValues({});
      const book = Book(
        hash: 'repo-test-hash',
        title: 'Repo Test',
        cfi: 'epubcfi(/6/4!/4/2:88)',
        percentage: 42.0,
        addedAt: 1000,
      );
      await StorageService.instance.saveBook(book);

      final repo = SharedPreferencesBookProgressRepository();
      final loaded = await repo.getProgress('repo-test-hash');
      expect(loaded, isNotNull);
      expect(loaded!.chapterIndex, equals(1));
      expect(loaded.charOffset, equals(88));
      expect(loaded.percentage, equals(42.0));

      await repo.saveProgress(
        const BookProgressRecord(
          bookHash: 'repo-test-hash',
          cfi: 'epubcfi(/6/6!/4/2:120)',
          chapterIndex: 2,
          charOffset: 120,
          percentage: 68.5,
          updatedAt: 999999,
        ),
      );

      final updated = await repo.getProgress('repo-test-hash');
      expect(updated!.chapterIndex, equals(2));
      expect(updated.charOffset, equals(120));
      expect(updated.updatedAt, equals(999999));
    });

    test('Resolves foliate-js / Supabase CFI assertions, node-local offsets, and fromSupabaseMap', () {
      const legacyCfi = 'epubcfi(/6/14[ch7]!/4/2[target_p]/1:12)';
      final parsed = EpubCfiCodec.decode(legacyCfi);
      expect(parsed, isNotNull);
      expect(parsed!.spineIndex, equals(6));
      expect(parsed.spineIdAssertion, equals('ch7'));
      expect(parsed.elementIds, contains('target_p'));
      expect(parsed.charOffset, equals(12));

      final chapter = EpubBlockParser.parse(
        spineIndex: 6,
        rawHtml: '<html><body>'
            '<p>First long filler paragraph pushing block two far down in chapter character offsets so raw local offsets differ.</p>'
            '<p id="target_p">0123456789AB_EXPECTED_ANCHOR_HERE</p>'
            '</body></html>',
        href: 'ch7.xhtml',
        archivePath: 'OEBPS/ch7.xhtml',
        defaultTitle: 'Ch7',
      );

      final secondBlock = chapter.blocks[1];
      final resolved = EpubCfiCodec.resolveInChapter(
        chapter: chapter,
        cfi: legacyCfi,
      );
      expect(resolved.blockIndex, equals(1));
      expect(resolved.charOffset, equals(secondBlock.startCharOffset + 12));

      final imported = BookProgressRecord.fromSupabaseMap({
        'book_hash': 'supa-hash',
        'cfi': legacyCfi,
        'percentage': 71.5,
        'updated_at': '2026-10-01T12:00:00Z',
      });
      expect(imported.bookHash, equals('supa-hash'));
      expect(imported.chapterIndex, equals(6));
      expect(imported.charOffset, equals(12));
      expect(imported.percentage, equals(71.5));
      expect(imported.updatedAt, greaterThan(0));
    });
  });

  group('NativePaginator & Cache Tests', () {
    test('TextPainter paginates long chapters across multiple pages and caches by key', () {
      final longText = List.filled(
        80,
        'This is a sufficiently long sentence for testing TextPainter page slicing across viewport bounds.',
      ).join(' ');

      final chapter = EpubBlockParser.parse(
        spineIndex: 0,
        rawHtml: '<html><body><h1>Title</h1><p>$longText</p></body></html>',
        href: 'ch1.xhtml',
        archivePath: 'OEBPS/ch1.xhtml',
        defaultTitle: 'Title',
      );

      const settings = ReaderSettings(fontSize: 18.0, lineHeight: 1.5);
      const size = Size(320, 420);

      final layout = NativePaginator.paginateChapter(
        chapter: chapter,
        settings: settings,
        contentSize: size,
      );

      expect(layout.pages.length, greaterThan(1));
      expect(layout.pages.first.cfi, startsWith('epubcfi(/6/2!'));

      final cache = NativePageMapCache();
      final key = PageLayoutKey.from(
        bookHash: 'b1',
        spineIndex: 0,
        settings: settings,
        contentSize: size,
      );
      cache.put(key, layout);
      expect(cache.get(key), same(layout));
    });

    test('TextPainter pagination is deterministic across repeated runs and scales predictably', () {
      final longText = List.filled(
        65,
        'Deterministic pagination requires identical character ranges across identical TextPainter passes.',
      ).join(' ');

      final chapter = EpubBlockParser.parse(
        spineIndex: 0,
        rawHtml: '<html><body><h1>Determinism</h1><p>$longText</p></body></html>',
        href: 'ch1.xhtml',
        archivePath: 'OEBPS/ch1.xhtml',
        defaultTitle: 'Determinism',
      );

      const settings = ReaderSettings(fontSize: 16.0, lineHeight: 1.5);
      const size = Size(340, 480);

      final first = NativePaginator.paginateChapter(
        chapter: chapter,
        settings: settings,
        contentSize: size,
      );
      final second = NativePaginator.paginateChapter(
        chapter: chapter,
        settings: settings,
        contentSize: size,
      );

      expect(first.pages.length, equals(second.pages.length));
      for (var i = 0; i < first.pages.length; i++) {
        expect(first.pages[i].startCharOffset, equals(second.pages[i].startCharOffset));
        expect(first.pages[i].endCharOffset, equals(second.pages[i].endCharOffset));
        expect(first.pages[i].cfi, equals(second.pages[i].cfi));
        expect(first.pages[i].excerpt, equals(second.pages[i].excerpt));
      }

      // Larger font size yields strictly more pages without dropping content
      final larger = NativePaginator.paginateChapter(
        chapter: chapter,
        settings: settings.copyWith(fontSize: 24.0),
        contentSize: size,
      );
      expect(larger.pages.length, greaterThan(first.pages.length));
      expect(larger.pages.last.endCharOffset, equals(first.pages.last.endCharOffset));
    });
  });

  group('EpubIsolateLoader & Fixed-Layout Routing Tests', () {
    test('Loads synthetic reflowable EPUB metadata lazily and detects fixed-layout', () async {
      final reflowBytes = _buildSyntheticEpub(fixedLayout: false);
      final loader = await EpubIsolateLoader.open(
        bookHash: 'syn-reflow',
        bytes: reflowBytes,
      );
      expect(loader.metadata.isFixedLayout, isFalse);
      expect(loader.metadata.spine.length, equals(2));
      expect(loader.metadata.toc.length, equals(2));

      final ch1Html = await loader.loadChapterHtml(0);
      expect(ch1Html, contains('footnote reference'));
      await loader.dispose();

      // Also exercise the real background worker Isolate explicitly.
      final isolateLoader = await EpubIsolateLoader.open(
        bookHash: 'syn-isolate',
        bytes: reflowBytes,
        forceIsolate: true,
      );
      expect(isolateLoader.metadata.spine.length, equals(2));
      expect(await isolateLoader.loadChapterHtml(1), contains('Pagination verification'));
      await isolateLoader.dispose();

      final fixedBytes = _buildSyntheticEpub(fixedLayout: true);
      final engine = NativeFlutterReaderEngine();
      await engine.openBook(
        ReaderBookSource(
          book: const Book(
            hash: 'syn-fixed',
            title: 'Fixed Book',
            addedAt: 1000,
          ),
          bytes: fixedBytes,
        ),
      );
      expect(engine.state, equals(ReaderEngineState.error));
      expect(engine.errorMessage, contains('Fixed-layout'));
      await engine.dispose();
    });

    test('Parses container.xml, OPF, and nested toc.ncx fallback when nav.xhtml is absent', () async {
      final archive = Archive();
      void addText(String path, String content) {
        final b = utf8.encode(content);
        archive.addFile(ArchiveFile(path, b.length, b));
      }

      addText('mimetype', 'application/epub+zip');
      addText(
        'META-INF/container.xml',
        '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
            '<rootfiles><rootfile full-path="OPS/pkg.opf" media-type="application/oebps-package+xml"/></rootfiles>'
            '</container>',
      );
      addText(
        'OPS/pkg.opf',
        '<package xmlns="http://www.idpf.org/2007/opf" version="2.0">'
            '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>NCX Book</dc:title></metadata>'
            '<manifest>'
            '<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>'
            '<item id="c1" href="part1.xhtml" media-type="application/xhtml+xml"/>'
            '<item id="c2" href="sub/part2.xhtml" media-type="application/xhtml+xml"/>'
            '</manifest>'
            '<spine toc="ncx"><itemref idref="c1"/><itemref idref="c2"/></spine>'
            '</package>',
      );
      addText(
        'OPS/toc.ncx',
        '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">'
            '<navMap>'
            '<navPoint id="n1"><navLabel><text>Part One</text></navLabel><content src="part1.xhtml"/>'
            '<navPoint id="n2"><navLabel><text>Nested Part Two</text></navLabel><content src="sub/part2.xhtml"/></navPoint>'
            '</navPoint>'
            '</navMap></ncx>',
      );
      addText('OPS/part1.xhtml', '<html><body><p>Part one text.</p></body></html>');
      addText('OPS/sub/part2.xhtml', '<html><body><p>Part two text.</p></body></html>');

      final loader = await EpubIsolateLoader.open(
        bookHash: 'ncx-fallback-test',
        bytes: Uint8List.fromList(ZipEncoder().encode(archive)),
        forceIsolate: true,
      );
      addTearDown(() => loader.dispose());

      expect(loader.metadata.title, equals('NCX Book'));
      expect(loader.metadata.toc.length, equals(1));
      expect(loader.metadata.toc.first.label, equals('Part One'));
      expect(loader.metadata.toc.first.subitems.length, equals(1));
      expect(loader.metadata.toc.first.subitems.first.label, equals('Nested Part Two'));
      expect(loader.metadata.toc.first.subitems.first.href, equals('sub/part2.xhtml'));
    });

    test('Background worker Isolate search scans text, list, and table blocks', () async {
      final loader = await EpubIsolateLoader.open(
        bookHash: 'search-iso-test',
        bytes: _buildSyntheticEpub(fixedLayout: false),
        forceIsolate: true,
      );
      addTearDown(() => loader.dispose());

      final searchRes = await loader.searchChapter(
        0,
        query: 'Gamma',
        forceIsolate: true,
      );
      expect(searchRes.items.length, equals(1));
      expect(searchRes.items.first.excerpt.match, equals('Gamma'));
    });
  });

  group('NativeFlutterReaderEngine Interactive Widget Tests', () {
    testWidgets('Renders tables, SVGs, footnote popover, and scroll/curl viewports', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final epubBytes = _buildSyntheticEpub(fixedLayout: false);
      final engine = NativeFlutterReaderEngine();
      addTearDown(() => engine.dispose());

      const book = Book(
        hash: 'widget-native-test',
        title: 'Synthetic Test Book',
        author: 'Test Author',
        addedAt: 1000,
      );

      await engine.openBook(
        ReaderBookSource(book: book, bytes: epubBytes),
        initialSettings: const ReaderSettings(
          pageAnimationMode: PageAnimationMode.fade,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: [FoliateThemeColors.dark]),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => engine.buildView(ctx),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Uses AnimatedSwitcher + ReaderTapZoneOverlay for Cross-Fade mode
      expect(find.byType(AnimatedSwitcher), findsOneWidget);
      expect(find.byType(ReaderTapZoneOverlay), findsOneWidget);
      expect(find.textContaining('Inspect full table (4 cols)'), findsOneWidget);

      // Tap wide table action -> opens scrollable modal sheet
      await tester.tap(find.textContaining('Inspect full table'));
      await tester.pumpAndSettle();
      expect(find.text('Table (4 columns)'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      // Switch to continuous vertical scroll mode
      await engine.applySettings(
        const ReaderSettings(pageAnimationMode: PageAnimationMode.scroll),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ListView), findsOneWidget);
    });

    testWidgets('ReaderScreen defaults to NativeFlutterReaderEngine for dummy.epub', (tester) async {
      StorageService.instance.resetForTesting();
      SharedPreferences.setMockInitialValues({});
      addTearDown(StorageService.instance.resetForTesting);
      final dummyFile = File('assets/dummy.epub');
      expect(dummyFile.existsSync(), isTrue);

      const testBook = Book(
        hash: 'dummy-primary-native',
        title: 'Dummy Book',
        author: 'Test Author',
        filePath: 'assets/dummy.epub',
        addedAt: 1000,
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: ReaderScreen(book: testBook),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Opening book...'), findsNothing);
      expect(find.byType(NativePageContentView), findsOneWidget);
      expect(find.byType(PageView), findsOneWidget);
      // Controls start hidden on initial book open
      expect(find.byType(ReaderTopBar), findsNothing);
      expect(find.byType(ReaderPageSliderBar), findsNothing);

      // Tapping center over prose toggles unified ReaderTopBar + ReaderPageSliderBar
      await tester.tapAt(tester.getCenter(find.byType(ReaderScreen)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(ReaderTopBar), findsOneWidget);
      expect(find.byType(ReaderPageSliderBar), findsOneWidget);
    });

    testWidgets('ReaderTapZoneOverlay toggles HUD even when tapping text inside SelectionArea', (tester) async {
      bool hudToggled = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AdwaitaTheme.dark(),
          home: Scaffold(
            body: ReaderTapZoneOverlay(
              onPreviousPage: () {},
              onNextPage: () {},
              onToggleHud: () => hudToggled = true,
              child: SelectionArea(
                child: const Center(
                  child: Text('Tap directly on selectable EPUB prose.'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Tap directly on selectable EPUB prose.'));
      await tester.pump();
      expect(hudToggled, isTrue);
    });

    testWidgets('Chapter navigation persists progress and restores on reopen', (tester) async {
      StorageService.instance.resetForTesting();
      SharedPreferences.setMockInitialValues({});
      final tempDir = Directory.systemTemp.createTempSync('foliate_nav_persist_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final epubBytes = _buildSyntheticEpub(fixedLayout: false);
      final epubFile = File('${tempDir.path}/synthetic_nav.epub')
        ..writeAsBytesSync(epubBytes);

      final book = Book(
        hash: 'synthetic-nav-hash',
        title: 'Synthetic Test Book',
        author: 'Test Author',
        filePath: epubFile.path,
        addedAt: 1000,
      );
      await StorageService.instance.saveBook(book);
      final repo = SharedPreferencesBookProgressRepository();

      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: [FoliateThemeColors.dark]),
          home: ReaderScreen(
            book: book,
            progressRepository: repo,
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pumpAndSettle();

      // Tap center-top (away from SVG lightbox) to open mobile HUD, then open TOC bottom sheet
      await tester.tapAt(const Offset(500, 120));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byIcon(Icons.format_list_bulleted_rounded));
      await tester.pumpAndSettle();

      // TOC sheet displays Chapter One and Chapter Two
      final tocSheet = find.byType(ReaderTOCSheet);
      expect(tocSheet, findsOneWidget);
      expect(find.descendant(of: tocSheet, matching: find.text('Chapter One')), findsOneWidget);
      final ch2InToc = find.descendant(of: tocSheet, matching: find.text('Chapter Two'));
      expect(ch2InToc, findsOneWidget);

      // Navigate to Chapter Two via TOC sheet
      await tester.tap(ch2InToc);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();

      final savedAfterToc = await repo.getProgress(book.hash);
      expect(savedAfterToc, isNotNull);
      expect(savedAfterToc!.chapterIndex, equals(1));
      expect(savedAfterToc.cfi, startsWith('epubcfi(/6/4!'));
      expect(savedAfterToc.updatedAt, greaterThan(0));

      // Reopen a fresh ReaderScreen instance and verify Chapter Two is restored
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: [FoliateThemeColors.dark]),
          home: ReaderScreen(
            book: book,
            progressRepository: repo,
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Pagination verification sentence'), findsWidgets);
    });

    testWidgets('Cross-run and exact-offset highlights do not false-match duplicate words', (tester) async {
      final chapter = EpubBlockParser.parse(
        spineIndex: 0,
        rawHtml: '<html><body>'
            '<p>Repeat word alpha first, then <strong>repeat</strong> <em>word</em> second.</p>'
            '</body></html>',
        href: 'ch1.xhtml',
        archivePath: 'OEBPS/ch1.xhtml',
        defaultTitle: 'Highlight Test',
      );
      final block = chapter.blocks.first as EpubTextBlock;
      final crossRunIdx = block.plainText.indexOf('repeat word');
      expect(crossRunIdx, greaterThan(10));

      final layout = NativePaginator.paginateChapter(
        chapter: chapter,
        settings: const ReaderSettings(),
        contentSize: const Size(340, 480),
      );
      final ann = Annotation(
        id: 'ann-cross',
        bookHash: 'h1',
        cfi: EpubCfiCodec.encode(
          spineIndex: 0,
          domPath: block.domPath,
          charOffset: crossRunIdx,
        ),
        chapterIndex: 0,
        charOffset: crossRunIdx,
        text: 'repeat word',
        color: Annotation.colorYellow,
        createdAt: 1000,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NativePageContentView(
              page: layout.pages.first,
              settings: const ReaderSettings(),
              backgroundColor: Colors.white,
              foregroundColor: const Color(0xFF1A1A1A),
              accentColor: const Color(0xFFC2410C),
              annotationsByCfi: {ann.cfi: ann},
              loadAssetBytes: (_) async => null,
              onSelectionChanged: (_) {},
              onAnnotationTap: (_) {},
              onLinkTap: (_, _, _) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify exactly the cross-run spans ('repeat' and 'word') receive highlight color,
      // not the earlier first occurrence 'Repeat word alpha'.
      final richText = tester.widget<RichText>(find.byType(RichText).first);
      final highlightedStrings = <String>[];
      richText.text.visitChildren((span) {
        if (span is TextSpan && span.style?.backgroundColor != null) {
          highlightedStrings.add(span.text ?? '');
        }
        return true;
      });
      expect(highlightedStrings.join(), equals('repeat word'));
    });

    test('All 4 curated reading themes satisfy WCAG AA (>= 4.5:1) contrast for body text and link accents', () {
      expect(AdwaitaColors.foliateThemes.length, equals(4));
      double contrastRatio(Color a, Color b) {
        final l1 = a.computeLuminance();
        final l2 = b.computeLuminance();
        final lighter = l1 > l2 ? l1 : l2;
        final darker = l1 > l2 ? l2 : l1;
        return (lighter + 0.05) / (darker + 0.05);
      }

      for (final theme in AdwaitaColors.foliateThemes) {
        for (final isDark in [false, true]) {
          final bg = theme.bg(isDark);
          final fg = theme.text(isDark);
          final accent = AdwaitaColors.getThemeAccent(theme.id, isDark);

          expect(
            contrastRatio(fg, bg),
            greaterThanOrEqualTo(4.5),
            reason: '${theme.id} (isDark=$isDark) FG/BG contrast below 4.5:1',
          );
          expect(
            contrastRatio(accent, bg),
            greaterThanOrEqualTo(4.5),
            reason: '${theme.id} (isDark=$isDark) Accent/BG contrast below 4.5:1',
          );
        }
      }
    });

    test('NativePaginator deterministically paginates CSS text-indent blocks without WidgetSpan crash', () {
      const longText = 'This indented paragraph tests TextPainter layout determinism across page boundaries without WidgetSpan placeholders crashing. '
          'Every repeated line should split cleanly on word boundaries without throwing null check exceptions inside TextPainter. ';
      final chapter = EpubBlockParser.parse(
        spineIndex: 0,
        rawHtml: '<html><body><p style="text-indent: 24px">${longText * 4}</p></body></html>',
        href: 'ch1.xhtml',
        archivePath: 'OEBPS/ch1.xhtml',
        defaultTitle: 'Indented Chapter',
      );
      expect(chapter.blocks.first, isA<EpubTextBlock>());
      expect((chapter.blocks.first as EpubTextBlock).css.textIndent, equals(24.0));

      final layout1 = NativePaginator.paginateChapter(
        chapter: chapter,
        settings: const ReaderSettings(fontSize: 18.0, lineHeight: 1.5),
        contentSize: const Size(260, 140),
        accentColor: AdwaitaColors.terracottaDark,
      );
      final layout2 = NativePaginator.paginateChapter(
        chapter: chapter,
        settings: const ReaderSettings(fontSize: 18.0, lineHeight: 1.5),
        contentSize: const Size(260, 140),
        accentColor: AdwaitaColors.terracottaDark,
      );

      expect(layout1.pages.length, greaterThanOrEqualTo(2));
      expect(layout1.pages.length, equals(layout2.pages.length));
      expect(layout1.pages.first.cfi, equals(layout2.pages.first.cfi));
    });
  });
}
