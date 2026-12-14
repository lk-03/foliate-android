# Foliate verification map

This directory is the maintained source for verifying the user-facing behavior of Foliate. Read this index before driving the app, then use the matching feature file as the verification recipe.

## Baseline preconditions

- Run from the `foliate` repository root with `assets/dummy.epub` and `.dart_tool/package_config.json` present.
- Set `FOLIATE_RUN_ID` to isolate evidence under `/tmp/foliate-verify-$FOLIATE_RUN_ID/evidence/`.
- For live desktop runs (`flutter run -d linux`), isolate `HOME` and `XDG_DATA_HOME` inside `/tmp/foliate-verify-$FOLIATE_RUN_ID/home` so concurrent runs do not mutate user library state.
- Run `.agents/skills/verify-foliate/scripts/verify_foliate.sh --doctor` and require exit code `0` (`DOCTOR_OK`) before trusting any test run.
- Never drive a desktop instance that was not started by this verification run.

## Driving conventions

- Start every recipe from the baseline preconditions unless its `Preconditions:` list states otherwise.
- Use stable widget types, tooltips, labels, and `ReaderEngine` seams rather than raw screen coordinates.
- Treat every command in `verify_foliate.sh` as literal; do not relax assertions or pass `--no-pub` / skip flags silently.
- Verify persistence via a second read (`BookProgressRepository.getProgress` and reopening a fresh `ReaderScreen`), never via an in-memory variable alone.
- Run `--cleanup` after verification; proof artifacts under `evidence/` survive cleanup.

## Proof and skip reporting

- Capture command stdout, stderr, and exit codes into `/tmp/foliate-verify-$FOLIATE_RUN_ID/evidence/`.
- Static analysis proof is recorded in `analyze.log`.
- EPUB parsing and `TextPainter` pagination determinism proof is recorded in `unit-epub-pagination.log`.
- Widget chapter navigation and progress persistence proof is recorded in `widget-navigation-persistence.log`.
- Report any unreachable path with the attempted command and the unmet precondition (e.g., missing `flutter` binary on `PATH` or unmounted SDK); never report a skipped check as passing.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph describing the user-visible behavior, followed by exactly four H2 sections in order:

1. `Sub-features` lists short IDs with one line for each behavior.
2. `How to get to it (user POV)` lists every user entry point.
3. `Driving it with verify_foliate.sh` starts with `Preconditions:` and pairs each action with an exact command and observable result.
4. `Gotchas` lists traps that can waste or invalidate a verification run.

## Features

- [EPUB parsing & pagination](./epub-parsing-and-pagination.md) covers OPF/TOC extraction, scoped CSS/block AST, CFI encoding, and `TextPainter` determinism.
- [Chapter navigation](./chapter-navigation.md) covers TOC chapter jumps, desktop spreads, continuous scroll, and engine routing.
- [Progress persistence](./progress-persistence.md) covers saving `chapterIndex`, `charOffset`, `percentage`, `cfi`, and restoring position on reopen.
- [Highlights & search](./highlights-and-search.md) covers text selection annotations, full-text search excerpts, and jump-to-match.
