# EPUB parsing & pagination

EPUB parsing and pagination extracts metadata, spine order, table of contents, structural CSS, images, tables, footnotes, and deterministically slices chapters into pages via `TextPainter`.

## Sub-features

- `epub-metadata` parses OPF metadata, SHA-256 hash, cover, and fixed-layout vs reflowable flags.
- `epub-blocks-css` resolves scoped structural CSS (`display: none`, headings, blockquotes), tables, SVGs, and `noteref` footnotes.
- `epub-cfi` encodes and decodes `epubcfi(...)` anchors with quote-text fallback matching.
- `pagination-determinism` produces identical page slices and character offsets across repeated `TextPainter` runs.
- `isolate-lazy-load` loads chapter HTML and assets lazily via `EpubIsolateLoader` without blocking on fixed-layout rejection.

## How to get to it (user POV)

- Import or open any `.epub` file from the Home carousel, Library grid, or sample `assets/dummy.epub` seeded on first launch.
- Change typography settings (font size, line height, margins, theme) inside the reader appearance sheet or sidebar to trigger re-pagination.

## Driving it with verify_foliate.sh

Preconditions:

- `.agents/skills/verify-foliate/scripts/verify_foliate.sh --doctor` exits `0` with `DOCTOR_OK`.
- `assets/dummy.epub` exists in the repository.

- **Static analysis.** Verify zero analyzer errors or lints across parser, paginator, and engine modules. Run `.agents/skills/verify-foliate/scripts/verify_foliate.sh --analyze`. Exit code `0` and `ANALYZE_OK` appear in `analyze.log`.
- **EPUB service & corrupted bytes.** Run `flutter test -r expanded test/epub_service_test.dart`. All 4 tests pass, verifying SHA-256 determinism, `dummy.epub` chapter extraction, and empty/corrupt byte resilience.
- **Scoped CSS, blocks & footnotes.** Run `flutter test -r expanded --plain-name "Scoped CSS & Block AST Parser Tests" test/native_reader_test.dart`. `display: none` text is excluded, tables and footnotes are extracted, and `noteref` links classify as `EpubLinkKind.footnote`.
- **Pagination determinism & cache.** Run `flutter test -r expanded --plain-name "NativePaginator & Cache Tests" test/native_reader_test.dart`. Repeated `NativePaginator.paginateChapter` calls yield identical `startCharOffset`, `endCharOffset`, `cfi`, and `excerpt` values, and scaling font size from `16.0` to `24.0` increases page count while preserving total character coverage.
- **Proof.** Run `.agents/skills/verify-foliate/scripts/verify_foliate.sh --unit`. Exit code `0` and `UNIT_OK` appear in `evidence/unit-epub-pagination.log`.

## Gotchas

- `EpubIsolateLoader.open` uses an inline archive index for small in-memory buffers (`<= 128 KB`, such as `assets/dummy.epub` in tests) unless `forceIsolate: true` is passed or a real disk `filePath` is provided; widget tests exercising the real worker `Isolate` must allow async completion via `tester.runAsync`.
- `NativePaginator` relies on `TextPainter` metrics; changing font families or line height invalidates `PageLayoutKey`.
- Fixed-layout (`rendition:layout="pre-paginated"`) EPUBs intentionally cause `NativeFlutterReaderEngine` to emit `ReaderEngineState.error` so `ReaderScreen` hands off to `FoliateWebViewReaderEngine`.
