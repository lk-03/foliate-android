#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
cd "$ROOT_DIR"

RUN_ID="${FOLIATE_RUN_ID:-$(date +%Y%m%d-%H%M%S)}"
RUN_DIR="/tmp/foliate-verify-$RUN_ID"
EVIDENCE_DIR="$RUN_DIR/evidence"
mkdir -p "$EVIDENCE_DIR"

resolve_flutter() {
  if [[ -n "${FLUTTER_BIN:-}" && -x "${FLUTTER_BIN}" ]]; then
    echo "$FLUTTER_BIN"
    return 0
  fi
  if command -v flutter >/dev/null 2>&1; then
    command -v flutter
    return 0
  fi
  if [[ -x "$HOME/development/flutter/bin/flutter" ]]; then
    echo "$HOME/development/flutter/bin/flutter"
    return 0
  fi
  return 1
}

run_doctor() {
  local log="$EVIDENCE_DIR/doctor.log"
  : >"$log"
  {
    echo "=== Foliate Verification Doctor ==="
    echo "Timestamp: $(date -Iseconds)"
    echo "Repo root: $ROOT_DIR"
    echo "Evidence dir: $EVIDENCE_DIR"

    if [[ ! -f "$ROOT_DIR/pubspec.yaml" ]] || ! grep -q "^name: foliate" "$ROOT_DIR/pubspec.yaml"; then
      echo "ERROR: Not in foliate repository root ($ROOT_DIR)."
      return 1
    fi
    if [[ ! -f "$ROOT_DIR/assets/dummy.epub" ]]; then
      echo "ERROR: Missing required test fixture assets/dummy.epub."
      return 1
    fi
    if [[ ! -f "$ROOT_DIR/.dart_tool/package_config.json" ]]; then
      echo "ERROR: Missing .dart_tool/package_config.json (run flutter pub get)."
      return 1
    fi

    local flutter_cmd
    if ! flutter_cmd="$(resolve_flutter)"; then
      echo "ERROR: flutter binary not found on PATH (and not at \$HOME/development/flutter/bin/flutter)."
      return 1
    fi
    echo "Flutter binary: $flutter_cmd"
    "$flutter_cmd" --version &&
    echo "DOCTOR_OK"
  } 2>&1 | tee "$log"
  return "${PIPESTATUS[0]}"
}

run_analyze() {
  local flutter_cmd
  flutter_cmd="$(resolve_flutter)" || {
    echo "ERROR: flutter binary not found; run --doctor first." >&2
    return 1
  }
  local log="$EVIDENCE_DIR/analyze.log"
  echo "=== Running flutter analyze ===" | tee "$log"
  "$flutter_cmd" analyze 2>&1 | tee -a "$log"
  local rc="${PIPESTATUS[0]}"
  if [[ $rc -eq 0 ]]; then
    echo "ANALYZE_OK" | tee -a "$log"
  fi
  return "$rc"
}

run_unit() {
  local flutter_cmd
  flutter_cmd="$(resolve_flutter)" || {
    echo "ERROR: flutter binary not found; run --doctor first." >&2
    return 1
  }
  local log="$EVIDENCE_DIR/unit-epub-pagination.log"
  {
    echo "=== Running EPUB Parsing & TextPainter Determinism Unit Tests ===" &&
    "$flutter_cmd" test -r expanded test/epub_service_test.dart &&
    "$flutter_cmd" test -r expanded --plain-name "Scoped CSS & Block AST Parser Tests" test/native_reader_test.dart &&
    "$flutter_cmd" test -r expanded --plain-name "EpubCfiCodec & BookProgressRepository Tests" test/native_reader_test.dart &&
    "$flutter_cmd" test -r expanded --plain-name "NativePaginator & Cache Tests" test/native_reader_test.dart &&
    "$flutter_cmd" test -r expanded --plain-name "EpubIsolateLoader & Fixed-Layout Routing Tests" test/native_reader_test.dart &&
    echo "UNIT_OK"
  } 2>&1 | tee "$log"
  return "${PIPESTATUS[0]}"
}

run_widget() {
  local flutter_cmd
  flutter_cmd="$(resolve_flutter)" || {
    echo "ERROR: flutter binary not found; run --doctor first." >&2
    return 1
  }
  local log="$EVIDENCE_DIR/widget-navigation-persistence.log"
  {
    echo "=== Running Chapter Navigation & Progress Persistence Widget Tests ===" &&
    "$flutter_cmd" test -r expanded test/native_reader_test.dart &&
    "$flutter_cmd" test -r expanded test/reader_engine_test.dart &&
    "$flutter_cmd" test -r expanded test/reader_fallback_test.dart &&
    "$flutter_cmd" test -r expanded test/reader_improvements_test.dart &&
    echo "WIDGET_OK"
  } 2>&1 | tee "$log"
  return "${PIPESTATUS[0]}"
}

run_cleanup() {
  if [[ -f "$RUN_DIR/app.pid" ]]; then
    local pid
    pid="$(cat "$RUN_DIR/app.pid" || true)"
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      kill "$pid" 2>/dev/null || true
      sleep 1
      kill -9 "$pid" 2>/dev/null || true
    fi
    rm -f "$RUN_DIR/app.pid"
  fi
  rm -rf "$RUN_DIR/home" "$RUN_DIR/scratch"
  echo "CLEANUP_OK (evidence preserved at $EVIDENCE_DIR)"
}

usage() {
  cat <<EOF
Usage: $(basename "$0") [--doctor | --analyze | --unit | --widget | --all | --cleanup]
Environment:
  FOLIATE_RUN_ID   Run identifier for /tmp/foliate-verify-\$FOLIATE_RUN_ID (default: timestamp)
  FLUTTER_BIN      Explicit path to flutter binary
EOF
}

if [[ $# -eq 0 ]]; then
  set -- --all
fi

case "$1" in
  --doctor)
    run_doctor
    ;;
  --analyze)
    run_analyze
    ;;
  --unit)
    run_unit
    ;;
  --widget)
    run_widget
    ;;
  --cleanup)
    run_cleanup
    ;;
  --all)
    summary="$EVIDENCE_DIR/summary.txt"
    : >"$summary"
    status=0
    if run_doctor; then echo "doctor: PASS" >>"$summary"; else echo "doctor: FAIL" >>"$summary"; status=1; fi
    if [[ $status -eq 0 ]]; then
      if run_analyze; then echo "analyze: PASS" >>"$summary"; else echo "analyze: FAIL" >>"$summary"; status=1; fi
    fi
    if [[ $status -eq 0 ]]; then
      if run_unit; then echo "unit: PASS" >>"$summary"; else echo "unit: FAIL" >>"$summary"; status=1; fi
    fi
    if [[ $status -eq 0 ]]; then
      if run_widget; then echo "widget: PASS" >>"$summary"; else echo "widget: FAIL" >>"$summary"; status=1; fi
    fi
    run_cleanup
    cat "$summary"
    exit $status
    ;;
  -h|--help)
    usage
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac
