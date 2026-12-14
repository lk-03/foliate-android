# Progress persistence

Progress persistence records the reader's current `chapterIndex`, `charOffset`, `percentage`, `cfi`, and `updatedAt` locally via `BookProgressRepository` and restores the book to that exact chapter and offset when reopened.

## Sub-features

- `persist-relocate` writes a `BookProgressRecord` on every engine `locationStream` emission.
- `persist-legacy-read` parses legacy `epubcfi(...)` strings and spine IDs transparently when `chapterIndex`/`charOffset` are absent.
- `persist-reopen` restores a reopened `ReaderScreen` to the persisted chapter rather than resetting to chapter 0.

## How to get to it (user POV)

- Turn pages or jump to a chapter inside `ReaderScreen`, close the reader (`Close` / Back), and reopen the same book from Home or Library.

## Driving it with verify_foliate.sh

Preconditions:

- `.agents/skills/verify-foliate/scripts/verify_foliate.sh --doctor` exits `0` with `DOCTOR_OK`.
- Tests use isolated `SharedPreferences.setMockInitialValues({})` and temporary directories.

- **Legacy CFI & timestamp repository check.** Run `flutter test -r expanded --plain-name "EpubCfiCodec & BookProgressRepository Tests" test/native_reader_test.dart`. `SharedPreferencesBookProgressRepository.getProgress` resolves `epubcfi(/6/4!/4/2:88)` to `chapterIndex == 1`, `charOffset == 88`, and `saveProgress` persists updated `chapterIndex`, `charOffset`, and `updatedAt`.
- **End-to-end TOC jump & reopen persistence.** Run `flutter test -r expanded --plain-name "Chapter navigation persists progress and restores on reopen" test/native_reader_test.dart`. Tapping `Chapter Two` updates `BookProgressRepository` to `chapterIndex == 1` with `epubcfi(/6/4!...)`, and pumping a fresh `ReaderScreen` restores `Chapter Two` content (`Pagination verification sentence`).
- **Proof.** Run `.agents/skills/verify-foliate/scripts/verify_foliate.sh --widget`. Exit code `0` and `WIDGET_OK` appear in `evidence/widget-navigation-persistence.log`.

## Gotchas

- `BookProgressRepository` is 100% local-first (`SharedPreferences`); no Supabase or cloud sync is configured in this repository.
- Confirming an in-memory `ReadingLocation` update is insufficient proof; always re-query `BookProgressRepository.getProgress` and reopen a fresh `ReaderScreen`.
- When testing on a live Linux desktop run, use an isolated `HOME` and `XDG_DATA_HOME` so SharedPreferences JSON files do not collide with the user's real library.
