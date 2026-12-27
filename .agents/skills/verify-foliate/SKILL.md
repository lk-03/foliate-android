---
name: verify-foliate
description: "Verification runbook for the Foliate Flutter reader app (Android & Linux Desktop). Runs flutter analyze, EPUB parsing and TextPainter pagination determinism unit tests, and widget tests for chapter navigation and local progress persistence, plus isolated Linux desktop launch."
---

# Verify Foliate

Scripted verification skill for `foliate` (Flutter mobile & Linux desktop EPUB reader). Every command isolates state into a run-scoped temp directory so user library files and `SharedPreferences` are never touched.

Read [the feature map](./features/README.md) before driving individual features.

## Launch

### Headless verification harness (primary)

No background server is required for static analysis, EPUB parsing/pagination unit tests, or widget tests. Initialize a run directory and verify Flutter tooling first:

```bash
export FOLIATE_RUN_ID="${FOLIATE_RUN_ID:-$(date +%Y%m%d-%H%M%S)-$$}"
.agents/skills/verify-foliate/scripts/verify_foliate.sh --doctor
```

### Live Linux desktop app (optional interactive smoke)

To launch the real Linux desktop binary with an empty, isolated data directory (auto-seeding `assets/dummy.epub` on first launch):

```bash
RUN_DIR="/tmp/foliate-verify-$FOLIATE_RUN_ID"
mkdir -p "$RUN_DIR/home/.local/share" "$RUN_DIR/evidence"
env HOME="$RUN_DIR/home" XDG_DATA_HOME="$RUN_DIR/home/.local/share" \
  flutter run -d linux >"$RUN_DIR/evidence/linux-run.log" 2>&1 &
echo $! >"$RUN_DIR/app.pid"
```

Ready state: `"Syncing files to device Linux"` / `"Flutter DevTools"` appears in `$RUN_DIR/evidence/linux-run.log`, and the `Foliate` window renders `MainShell` with `assets/dummy.epub` pre-seeded. Never launch a second instance pointing at the same `HOME` or `XDG_DATA_HOME`.

## Doctor

Read-only environment check verifying Flutter SDK, Dart SDK, project root, bundled `assets/dummy.epub`, and `.dart_tool/package_config.json`:

```bash
.agents/skills/verify-foliate/scripts/verify_foliate.sh --doctor
```

Expected exit code: `0`, printing `DOCTOR_OK` along with the resolved `flutter` version and evidence directory. If `flutter` is missing from `PATH`, add your Flutter SDK `bin/` directory (for example `export PATH="$HOME/development/flutter/bin:$PATH"`) before running.

## Drive

Run the verification suite or individual layers via the helper script (or invoke the underlying `flutter` commands directly):

1. **Static analysis (`flutter analyze`)**
   ```bash
   .agents/skills/verify-foliate/scripts/verify_foliate.sh --analyze
   ```
   Underlying command: `flutter analyze`

2. **EPUB parsing & `TextPainter` pagination determinism unit tests**
   ```bash
   .agents/skills/verify-foliate/scripts/verify_foliate.sh --unit
   ```
   Underlying commands:
   - `flutter test -r expanded test/epub_service_test.dart`
   - `flutter test -r expanded --plain-name "Scoped CSS & Block AST Parser Tests" test/native_reader_test.dart`
   - `flutter test -r expanded --plain-name "NativePaginator & Cache Tests" test/native_reader_test.dart`
   - `flutter test -r expanded --plain-name "EpubIsolateLoader & Fixed-Layout Routing Tests" test/native_reader_test.dart`
   - `flutter test -r expanded --plain-name "EpubCfiCodec & BookProgressRepository Tests" test/native_reader_test.dart`

3. **Chapter navigation & progress persistence widget tests**
   ```bash
   .agents/skills/verify-foliate/scripts/verify_foliate.sh --widget
   ```
   Underlying commands:
   - `flutter test -r expanded test/native_reader_test.dart`
   - `flutter test -r expanded test/reader_engine_test.dart`
   - `flutter test -r expanded test/reader_fallback_test.dart`
   - `flutter test -r expanded test/reader_improvements_test.dart`

4. **Full verification sweep (doctor + analyze + unit + widget + cleanup)**
   ```bash
   .agents/skills/verify-foliate/scripts/verify_foliate.sh --all
   ```

## Evidence

Proof artifacts are written to `/tmp/foliate-verify-$FOLIATE_RUN_ID/evidence/`:

- `doctor.log` — Flutter/Dart version and workspace asset verification
- `analyze.log` — full `flutter analyze` output and exit status
- `unit-epub-pagination.log` — expanded test transcript for EPUB parsing, Isolate loading, scoped CSS/CFI codec, and `TextPainter` pagination determinism
- `widget-navigation-persistence.log` — expanded widget test transcript proving TOC chapter navigation, `BookProgressRepository` persistence, reopen restoration, and `ReaderEngine` rendering
- `summary.txt` — step-by-step pass/fail summary with timestamps and exit codes

Proof standards:
- Assert `0` exit code and non-empty test case counts in `unit-epub-pagination.log` and `widget-navigation-persistence.log`; never skip tests or accept `No tests ran`.
- Confirm progress persistence via a second read (`BookProgressRepository.getProgress` + reopening a fresh `ReaderScreen`), not only an in-memory location callback.
- Proof files under `/tmp/foliate-verify-$FOLIATE_RUN_ID/evidence/` must remain intact after cleanup.

## Cleanup

Stops any live process launched via `$RUN_DIR/app.pid` (never killing by process name), removes temporary `home/` and scratch files, and preserves `evidence/`:

```bash
.agents/skills/verify-foliate/scripts/verify_foliate.sh --cleanup
```

## Helpers

- [verify_foliate.sh](./scripts/verify_foliate.sh) — executable verification runner supporting `--doctor`, `--analyze`, `--unit`, `--widget`, `--all`, and `--cleanup`. Respects `FOLIATE_RUN_ID` and `FLUTTER_BIN` environment overrides.
