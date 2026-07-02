#!/usr/bin/env bash
# Paper 3 (Mytkowicz layout) -- one-command EdLab driver.
#
# Wraps the existing run_sqlite_layout_padding.sh / analyze_sqlite_layout.py
# pipeline plus optional cachegrind and perf TMA. Existing CSVs from earlier
# EdLab sessions are preserved; this script overwrites them on a fresh run.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
EDLAB_REPO_ROOT="$ROOT"
# shellcheck disable=SC1091
source "$ROOT/scripts/edlab_guard.sh"
edlab_require_or_exit "paper3_all"
edlab_check_python_deps

step() { printf '\n========== %s ==========\n' "$1"; }

step "collect hardware metadata"
"$ROOT/scripts/collect_hardware_metadata.sh" || true

step "fixed-flags SQLite layout padding"
REPS="${REPS:-30}" SQLITE_OPT_LEVEL="${SQLITE_OPT_LEVEL:-O2}" \
    "$SCRIPT_DIR/run_sqlite_layout_padding.sh"

step "analyze SQLite layout (fixed flags)"
python3 "$SCRIPT_DIR/analyze_sqlite_layout.py" || \
    printf 'WARN: analyzer failed (likely missing pandas/matplotlib). Install with: pip3 install --user pandas matplotlib numpy\n'

step "O2 vs O3 SQLite layout padding"
REPS="${REPS:-30}" "$SCRIPT_DIR/run_sqlite_o2_o3_padding.sh" || \
    printf 'WARN: O2/O3 run failed; verifier will mark this part PRELIMINARY.\n'

step "analyze SQLite O2 vs O3"
python3 "$SCRIPT_DIR/analyze_sqlite_o2_o3.py" || true

step "SQLite cachegrind (optional)"
"$SCRIPT_DIR/run_sqlite_cachegrind.sh" || \
    printf 'WARN: cachegrind step failed or unavailable; continuing.\n'

step "SQLite perf TMA (optional)"
"$SCRIPT_DIR/run_sqlite_perf_tma.sh" || \
    printf 'WARN: perf TMA step failed or unavailable; continuing.\n'

step "verify"
python3 "$SCRIPT_DIR/verify_edlab_outputs.py" || true

printf '\nPaper 3 outputs under %s/data/mytkowicz_sqlite and %s/plots/mytkowicz\n' \
    "$ROOT" "$ROOT"
