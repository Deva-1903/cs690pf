#!/usr/bin/env bash
# Paper 1 (Coz, real) -- run Coz on the SQLite case-study benchmark.
# EdLab-only.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
EDLAB_REPO_ROOT="$ROOT"
# shellcheck disable=SC1091
source "$ROOT/scripts/edlab_guard.sh"
edlab_require_or_exit "paper1_real_coz_sqlite"

OUT_DIR="$ROOT/data/coz"
mkdir -p "$OUT_DIR"
RAW="$OUT_DIR/coz_sqlite_raw.txt"
LOG="$OUT_DIR/coz_sqlite_run_log.txt"

COZ_PREFIX="${COZ_PREFIX:-$ROOT/third_party/install/coz}"
COZ_BIN="${COZ_BIN:-$COZ_PREFIX/bin/coz}"
BENCH="${BENCH:-$SCRIPT_DIR/sqlite_case_study/sqlite_threadtest_coz_before}"
THREADS="${THREADS:-4}"
INSERTS="${INSERTS:-5000}"
COZ_DURATION="${COZ_DURATION:-60}"        # bench wall-seconds (passed to bench's --duration)
COZ_OUTPUT="${COZ_OUTPUT:-$OUT_DIR/profile.coz}"

# Coz scoping. We want Coz to consider virtual speedups for lines in BOTH
# the bench (where COZ_PROGRESS lives) AND the SQLite library (where the
# paper's three indirect call sites live). Override either via env var to
# narrow or widen scope.
SQLITE_SRC_BEFORE="${SQLITE_SRC_BEFORE:-$ROOT/third_party/src/sqlite/before}"
SQLITE_LIB_BEFORE_DIR="${SQLITE_LIB_BEFORE_DIR:-$ROOT/third_party/install/sqlite_before/lib}"
[ -d "$SQLITE_LIB_BEFORE_DIR" ] || SQLITE_LIB_BEFORE_DIR="$ROOT/third_party/install/sqlite_before/lib64"

{
    printf '=== run_coz_sqlite_edlab.sh ===\n'
    edlab_run_metadata_block
    printf 'coz_bin=%s\n' "$COZ_BIN"
    printf 'bench=%s\n' "$BENCH"
    printf 'threads=%s inserts=%s coz_duration=%s\n' "$THREADS" "$INSERTS" "$COZ_DURATION"
    printf 'coz_output=%s\n' "$COZ_OUTPUT"
} > "$LOG"

if [ ! -x "$COZ_BIN" ]; then
    cat >>"$LOG" <<EOF

BLOCKED: Coz binary not found at $COZ_BIN.
Run paper_coz/build_coz_from_source.sh on EdLab first. The build log is at
data/coz/coz_build_log.txt. If the build failed, the verifier will report
this experiment as BLOCKED_WITH_EXPLANATION.
EOF
    printf 'BLOCKED: Coz not built. See %s\n' "$LOG"
    exit 3
fi
if [ ! -x "$BENCH" ]; then
    cat >>"$LOG" <<EOF

BLOCKED: SQLite benchmark not built at $BENCH.
Run paper_coz/build_sqlite_case_study.sh on EdLab first. The build log is at
data/coz/sqlite_build_log.txt.
EOF
    printf 'BLOCKED: SQLite case-study benchmark missing. See %s\n' "$LOG"
    exit 3
fi

# Current upstream Coz CLI: `coz run [--source-scope GLOB ...] [--binary-scope
# GLOB ...] [--progress NAME] [--output PATH] -- COMMAND ARGS`. There is no
# --end-after-time flag; we instead make the bench itself run for
# COZ_DURATION wall-seconds via its --duration argument, and let Coz observe
# progress points throughout.
edlab_taskset_for "$THREADS"
COZ_CMD=(${EDLAB_TASKSET_CMD[@]+"${EDLAB_TASKSET_CMD[@]}"} \
    "$COZ_BIN" run --output="$COZ_OUTPUT" \
    --source-scope="$SCRIPT_DIR/sqlite_case_study/" \
    --source-scope="$SQLITE_SRC_BEFORE/" \
    --binary-scope="$BENCH" \
    --binary-scope="$SQLITE_LIB_BEFORE_DIR/" \
    --- "$BENCH" --threads "$THREADS" --inserts "$INSERTS" \
                 --duration "$COZ_DURATION")

printf 'Running: %s\n' "${COZ_CMD[*]}" | tee -a "$LOG"

set +e
"${COZ_CMD[@]}" 2>&1 | tee "$RAW"
COZ_EXIT="${PIPESTATUS[0]}"
set -e

{
    printf '\n=== coz exit ===\n'
    printf 'exit_code=%s\n' "$COZ_EXIT"
    printf 'raw_output=%s\n' "$RAW"
    printf 'profile=%s\n' "$COZ_OUTPUT"
    [ -f "$COZ_OUTPUT" ] && printf 'profile_bytes=%s\n' "$(wc -c < "$COZ_OUTPUT")" \
        || printf 'profile_bytes=0 (file missing)\n'
} | tee -a "$LOG"

if [ "$COZ_EXIT" -ne 0 ] || [ ! -s "$COZ_OUTPUT" ]; then
    printf 'COZ_RUN_FAILED: see %s and %s\n' "$RAW" "$LOG"
    exit "$COZ_EXIT"
fi

printf 'CSV: parse with python3 paper_coz/analyze_coz_sqlite.py\n'
printf 'profile.coz: %s\n' "$COZ_OUTPUT"
printf 'raw text: %s\n' "$RAW"
exit 0
