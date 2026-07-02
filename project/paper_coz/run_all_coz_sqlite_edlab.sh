#!/usr/bin/env bash
# Paper 1 (Coz, real) -- one-command EdLab driver:
#   1. build Coz from source (if missing)
#   2. build the SQLite case-study benchmark (before + after)
#   3. run Coz on the before-fix benchmark and capture the profile
#   4. run perf record/report for conventional-profiler comparison
#   5. (optional) generate the indirect->direct fix patch and rebuild after
#   6. run before/after timing comparison
#   7. analyze + verify
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
EDLAB_REPO_ROOT="$ROOT"
# shellcheck disable=SC1091
source "$ROOT/scripts/edlab_guard.sh"
edlab_require_or_exit "paper1_all_real_coz"
edlab_check_python_deps

LOG_DIR="$ROOT/data/coz"
mkdir -p "$LOG_DIR"

step() { printf '\n========== %s ==========\n' "$1"; }

step "collect hardware metadata"
"$ROOT/scripts/collect_hardware_metadata.sh" || true

step "build Coz from source"
if [ ! -x "$ROOT/third_party/install/coz/bin/coz" ]; then
    "$SCRIPT_DIR/build_coz_from_source.sh" || {
        printf 'WARN: Coz build failed; will continue and let verifier flag this BLOCKED.\n'
    }
else
    printf 'Coz already installed at %s\n' "$ROOT/third_party/install/coz"
fi

step "build SQLite case-study benchmark (before + after)"
"$SCRIPT_DIR/build_sqlite_case_study.sh" || {
    printf 'WARN: SQLite case-study build failed; subsequent steps may be BLOCKED.\n'
}

step "run Coz on before-fix benchmark"
"$SCRIPT_DIR/run_coz_sqlite_edlab.sh" || {
    printf 'WARN: Coz run failed; verifier will flag this BLOCKED.\n'
}

step "run perf record/report for conventional comparison"
"$SCRIPT_DIR/run_perf_sqlite_edlab.sh" || true

step "generate indirect->direct fix patch (stub)"
"$SCRIPT_DIR/apply_sqlite_fix.sh" || true

step "rebuild SQLite case-study with patch (idempotent)"
"$SCRIPT_DIR/build_sqlite_case_study.sh" || true

step "before/after timing comparison"
"$SCRIPT_DIR/run_sqlite_before_after_edlab.sh" || true

step "analyze"
python3 "$SCRIPT_DIR/analyze_coz_sqlite.py" || true

step "verify"
python3 "$SCRIPT_DIR/verify_edlab_outputs.py" || true

printf '\nAll Paper 1 outputs are under %s/data/coz and %s/plots/coz\n' "$ROOT" "$ROOT"
