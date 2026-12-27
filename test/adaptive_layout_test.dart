import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foliate/components/reader_bottom_sheets.dart';
import 'package:foliate/models/models.dart';
import 'package:foliate/theme/theme.dart';
import 'package:foliate/utils/layout_helper.dart';

void main() {
  group('Adaptive Mobile & Tablet Layout Tests', () {
    const testBook = Book(
      hash: 'test-hash-1',
      title: 'Adaptive Layout Book',
      author: 'Author Name',
      addedAt: 1725458000000,
    );

    const testTOC = [
      TOCItem(label: 'Chapter 1: The Beginning', href: 'chap1.xhtml'),
      TOCItem(label: 'Chapter 2: The Journey', href: 'chap2.xhtml'),
    ];

    const testBookmarks = [
      Bookmark(
        id: 'bm-1',
        bookHash: 'test-hash-1',
        cfi: 'epubcfi(/6/4!/4/2)',
        chapterTitle: 'Chapter 1',
        percentage: 12.5,
        createdAt: 1725458000000,
      ),
    ];

    test('Responsive grid column calculation clamps between 3 and 8 columns', () {
      int calculateColumns(double width) => (width / 135).clamp(3, 8).toInt();

      expect(calculateColumns(360), 3); // Small phone
      expect(calculateColumns(400), 3); // Standard phone
      expect(calculateColumns(800), 5); // Tablet landscape
      expect(calculateColumns(1080), 8); // Large tablet
    });

    test('FoliateLayout keeps mobile HUD while supporting landscape spread', () {
      expect(
        FoliateLayout.useDesktopChromeForMetrics(
          screenSize: const Size(1200, 800),
          platform: TargetPlatform.android,
        ),
        isFalse,
      );
      expect(
        FoliateLayout.useTwoPageSpread(
          width: 900,
          height: 500,
          twoPagesLandscape: true,
          isDesktopChrome: false,
        ),
        isTrue,
      );
      expect(
        FoliateLayout.useTwoPageSpread(
          width: 412,
          height: 915,
          twoPagesLandscape: true,
          isDesktopChrome: false,
        ),
        isFalse,
      );
    });

    testWidgets('ReaderTOCSheet renders TOC and Bookmarks tabs cleanly', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AdwaitaTheme.dark(),
          home: Scaffold(
            body: ReaderTOCSheet(
              book: testBook,
              toc: testTOC,
              bookmarks: testBookmarks,
              currentLocation: null,
              accentColor: Colors.orange,
              pageNumberSource: PageNumberSource.digitalBook,
              onPageNumberSourceChanged: (_) {},
              onChapterSelected: (_) {},
              onDeleteBookmark: (_) {},
            ),
          ),
        ),
      );

      expect(find.text('Adaptive Layout Book'), findsOneWidget);
      expect(find.text('Chapter 1: The Beginning'), findsOneWidget);
      expect(find.text('Bookmarks (1)'), findsOneWidget);
    });
  });
}
