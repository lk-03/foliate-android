# Chapter navigation

Chapter navigation lets a reader move across pages and chapters via edge taps, horizontal swipes, Table of Contents selection, landscape two-page spreads, or continuous scroll mode.

## Sub-features

- `nav-toc-jump` jumps to a chosen chapter from the TOC bottom sheet.
- `nav-page-turn` advances or rewinds pages via `PageView` and edge taps.
- `nav-viewport-modes` switches cleanly between single-page, landscape two-page spread, and continuous vertical `ListView` scroll.
- `nav-fallback-route` swaps to `FoliateWebViewReaderEngine` or renders the native reader cleanly when WebView is unavailable.

## How to get to it (user POV)

- Open a book from Home or Library into `ReaderScreen`.
- Tap the center to open HUD controls, tap the TOC button, and choose a chapter.

## Driving it with verify_foliate.sh

Preconditions:

- `.agents/skills/verify-foliate/scripts/verify_foliate.sh --doctor` exits `0` with `DOCTOR_OK`.

- **TOC & engine seam navigation.** Run `flutter test -r expanded test/reader_engine_test.dart`. `ReaderScreen` renders `ReaderEngine` output without WebView and routes TOC taps (`Chapter 2: Middle`) to `goToTarget('ch2.xhtml')`.
- **Wide-table & scroll/curl switching.** Run `flutter test -r expanded --plain-name "NativeFlutterReaderEngine Interactive Widget Tests" test/native_reader_test.dart`. `RepaintPageCurlHost` renders in `curlShader` mode, tapping `Inspect full table` opens the scrollable modal, and switching to `PageAnimationMode.scroll` renders a `ListView`.
- **Mobile HUD layout & fallback.** Run `flutter test -r expanded test/reader_improvements_test.dart` and `flutter test -r expanded test/reader_fallback_test.dart`. `NativePageContentView` and `PageView` render cleanly on phones and tablets without hanging on `"Opening book..."`.
- **Proof.** Run `.agents/skills/verify-foliate/scripts/verify_foliate.sh --widget`. Exit code `0` and `WIDGET_OK` appear in `evidence/widget-navigation-persistence.log`.

## Gotchas

- Wide tables (`columnCount > 3`) use a tap-to-inspect modal instead of inline horizontal scroll so horizontal page-turn swipes do not fight table scrolling.
