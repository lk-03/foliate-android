# Highlights & search

Highlights and search let readers select text to create colored annotations with margin notes, search across all book chapters with contextual excerpts, and jump directly to a saved highlight or search match.

## Sub-features

- `search-stream` streams `SearchSection` matches with `pre`/`match`/`post` excerpts across chapters.
- `search-jump` navigates the active `ReaderEngine` to a match's `epubcfi(...)` anchor.
- `highlight-crud` saves, renders, updates, and deletes colored highlights and notes via `BookProgressRepository` and `ReaderEngine`.

## How to get to it (user POV)

- Open Search from the mobile HUD menu or desktop sidebar (`Ctrl+F`) to query text and tap any result.
- Long-press and drag across text in the reader to open `ReaderAnnotationBar`, choose a highlight color or add a note, or tap an existing highlight to edit/delete it.

## Driving it with verify_foliate.sh

Preconditions:

- `.agents/skills/verify-foliate/scripts/verify_foliate.sh --doctor` exits `0` with `DOCTOR_OK`.

- **Native & WebView search streaming.** Run `flutter test -r expanded test/reader_engine_test.dart`. Both `FoliateWebViewReaderEngine` and `NativeFlutterReaderEngine` stream matching `SearchSection`s with excerpts and `ReaderEngine` callbacks.
- **Annotation persistence & bridge models.** Run `flutter test -r expanded test/models_and_bridge_test.dart`. Annotation and bookmark CRUD round-trips in `StorageService` pass alongside `ReaderBridge` IPC event tests.
- **Proof.** Run `.agents/skills/verify-foliate/scripts/verify_foliate.sh --widget` and check `evidence/widget-navigation-persistence.log`.

## Gotchas

- `ReaderScreen` suppresses Flutter's default Cut/Copy/Select All context menu inside `SelectionArea` so `ReaderAnnotationBar` can own selection actions without UI overlap.
- In-book search on `NativeFlutterReaderEngine` lazily parses unvisited spine chapters on demand; cancelling the stream stops remaining chapters cleanly.
