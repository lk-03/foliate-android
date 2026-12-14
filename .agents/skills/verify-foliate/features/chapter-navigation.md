# Chapter navigation

Chapter navigation lets a reader move across pages and chapters via edge taps, horizontal swipes, keyboard shortcuts, Table of Contents selection, and desktop two-page spreads or continuous scroll mode.

## Sub-features

- `nav-toc-jump` jumps to a chosen chapter from the mobile TOC bottom sheet or docked desktop sidebar.
- `nav-page-turn` advances or rewinds pages via `PageView`, `RepaintPageCurlHost`, edge taps, or keyboard arrows.
- `nav-viewport-modes` switches cleanly between single-page (`slide`/`curlShader`), desktop two-page spread, and continuous vertical `ListView` scroll.
- `nav-fallback-route` swaps to `FoliateWebViewReaderEngine` or renders the native reader cleanly when WebView is unavailable.

## How to get to it (user POV)

- Open a book from Home or Library into `ReaderScreen`.
- On wide screens (`width >= 850`), click a chapter in the docked left `ReaderSidebarPanel` TOC or press `Ctrl+T` / `ArrowRight` / `ArrowLeft`.
- On mobile screens, tap the center to open HUD controls, tap the TOC button, and choose a chapter.

## Driving it with verify_foliate.sh

Preconditions:

- `.agents/skills/verify-foliate/scripts/verify_foliate.sh --doctor` exits `0` with `DOCTOR_OK`.

- **TOC & engine seam navigation.** Run `flutter test -r expanded test/reader_engine_test.dart`. `ReaderScreen` renders `ReaderEngine` output without WebView and routes TOC taps (`Chapter 2: Middle`) to `goToTarget('ch2.xhtml')`.
- **Wide-table & scroll/curl switching.** Run `flutter test -r expanded --plain-name "NativeFlutterReaderEngine Interactive Widget Tests" test/native_reader_test.dart`. `RepaintPageCurlHost` renders in `curlShader` mode, tapping `Inspect full table` opens the scrollable modal, and switching to `PageAnimationMode.scroll` renders a `ListView`.
- **Desktop dual-pane layout & fallback.** Run `flutter test -r expanded test/desktop_reader_ui_test.dart` and `flutter test -r expanded test/reader_fallback_test.dart`. Docked `ReaderSidebarPanel`, `SelectionArea`, and `PageView` render cleanly on desktop and mobile without hanging on `"Opening book..."`.
- **Proof.** Run `.agents/skills/verify-foliate/scripts/verify_foliate.sh --widget`. Exit code `0` and `WIDGET_OK` appear in `evidence/widget-navigation-persistence.log`.

## Gotchas

- `SelectionArea` must exist once per visible viewport (`wrapInSelectionArea: false` on off-screen `RepaintPageCurlHost` snapshots and paired desktop spread columns) or widget tests asserting `findsOneWidget` on `SelectionArea` will fail.
- Wide tables (`columnCount > 3`) use a tap-to-inspect modal instead of inline horizontal scroll so horizontal page-turn swipes do not fight table scrolling.
