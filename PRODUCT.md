# Product

<!-- impeccable:product-schema 1 -->

## Platform

android

## Users

Dedicated digital-book readers on Android phones and tablets (with Linux desktop as a secondary reading environment) who build personal EPUB collections, read offline across sessions, annotate passages, and want their reading state ready for future cross-device sync without losing local ownership.

## Product Purpose

Deliver a fast, distraction-free, local-first EPUB reading and library experience that handles file management, offline reading, highlights/bookmarks, full-text search, TTS narration, and reading-habit tracking natively—while maintaining a clean anchor and repository architecture ready for future Supabase cross-device sync.

## Positioning

A local-first, cross-device sync-oriented EPUB reader uniting SHA-256 content-addressed book identity (so renamed or moved files never duplicate catalog entries) with a dual-engine architecture: a pure-Flutter `NativeFlutterReaderEngine` (background Isolate EPUB/XHTML parsing, deterministic `TextPainter` pagination, native highlights/search, and fast horizontal slide / cross-fade page transitions) as primary for reflowable EPUBs, and a bundled offline `foliate-js` WebView engine for fixed-layout EPUBs and fallback.

## Operating Context

- **Primary device**: Android smartphones/tablets (e.g., portrait single-column mobile reading, scoped/folder storage sync such as `/storage/emulated/0/Books`).
- **Secondary environment**: Linux desktop (landscape two-page spread and docked sidebar workflows).
- **Core user workflows**: Navigating the 3-tab app shell (`Home`, `Library`, `Highlights`); importing local `.epub` files or linking auto-synced folders; reading offline with highlights (`chapterIndex` + `charOffset` + `epubcfi(...)`), bookmarks, in-book search, and TTS; resuming progress seamlessly across engines and future sync targets.

## Capabilities and Constraints

- **Local-first persistence with sync-ready seams**: Reading progress, annotations, bookmarks, and per-book settings persist locally behind `BookProgressRepository` (`SharedPreferencesBookProgressRepository`) with `updatedAt` timestamps and `BookProgressRecord.fromSupabaseMap` + `EpubCfiCodec` CFI-to-offset resolution ready for future Supabase sync.
- **Zero mandatory accounts**: All core reading, library, and annotation features work without sign-in or cloud dependency.
- **Dual-runtime engine boundary (`ReaderEngine`)**: Reflowable EPUBs default to `NativeFlutterReaderEngine`; `pre-paginated` fixed-layout EPUBs and unrecoverable parse errors fall back cleanly to offline `FoliateWebViewReaderEngine` (`assets/foliate-bundle.js`).
- **Content-addressed identity**: Every imported EPUB is identified by the SHA-256 hash of its bytes.
- **Offline assets & release distribution**: Zero runtime CDN dependency; release updates resolve via GitHub Releases (`lk-03/foliate-android`) with Android `FileProvider` install support.
- **Page transitions & reader reliability**: 3D page-curl animation is removed entirely in favor of fast, crisp horizontal slide, cross-fade, and vertical scroll transitions, along with fixing the existing Reader `WidgetSpan`/`TextPainter` crash and tap-zone/multi-page-skip bugs.
- **Undecided**: Live Supabase backend table schema/sync conflict resolution UX (explicitly deferred until remote sync is wired).

## Brand Commitments

- **Product name**: Foliate (adapted from the desktop Foliate ecosystem with GNOME/Libadwaita-inspired clarity and warm editorial reading ergonomics).
- **Bundled assets**: Offline fonts in `assets/fonts/` (`Noto Serif`, `Literata`, `EB Garamond`, `Newsreader`, `Lora`, `Inter`, `Source Serif 4`, `Bitter`), `assets/icon.png`, `assets/dummy.epub`, `assets/reader.html`, and `assets/foliate-bundle.js`.

## Evidence on Hand

- Application codebase under `lib/` and 160 passing automated unit/widget tests under `test/`.
- Verification runbook at `.agents/skills/verify-foliate/SKILL.md`.
- Sample verification EPUB at `assets/dummy.epub`.

## Product Principles

1. **Reading content leads; chrome recedes**: Controls, bars, and metadata earn their space only when summoned and stay clear of prose.
2. **Local-first by default, sync-ready by design**: Full offline utility today with clean repository seams (`ReaderEngine`, `BookProgressRepository`) and deterministic character anchors (`chapterIndex + charOffset` + `epubcfi`) for cross-device continuity.
3. **Never duplicate or lose a book**: Content-addressed storage and resilient CFI/offset fallback protect user libraries and highlights across file moves, app updates, and engine handoffs.
4. **Mobile speed first**: Heavy EPUB parsing, XHTML decoding, and full-book search stay off the UI thread so page turns stay responsive on Android.

## Accessibility & Inclusion

- Supports system text scaling and configurable reader typography (size, line height, weight, justification, margins), dark/light themes, Reduced Animation toggle, and keyboard shortcuts on wide/desktop layouts.
- WCAG AA (>= 4.5:1) contrast enforced across reading surface foregrounds and link accents; 48dp Android touch-target sizing and screen-reader semantics remain active improvement areas identified in source audits.
