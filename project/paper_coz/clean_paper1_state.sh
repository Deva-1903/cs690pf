#!/usr/bin/env bash
# Wipe Paper 1 build artifacts and intermediate state so the next run starts
# completely clean. Does NOT delete data/coz/ (which contains hardware
# metadata logs you may want to keep) and does NOT remove the patch notes
# file. Run this on EdLab if a previous Paper 1 run left things in a bad
# state.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

printf '== cleaning Paper 1 build artifacts ==\n'

# SQLite source/build/install trees (these are auto-recreated by
# build_sqlite_case_study.sh, but stale state can confuse make install).
rm -rf \
    "$ROOT/third_party/src/sqlite/before" \
    "$ROOT/third_party/src/sqlite/after" \
    "$ROOT/third_party/install/sqlite_before" \
    "$ROOT/third_party/install/sqlite_after"
printf '  removed third_party/src/sqlite/{before,after}\n'
printf '  removed third_party/install/sqlite_{before,after}\n'

# Bench binaries (rebuilt by build_sqlite_case_study.sh).
rm -f \
    "$SCRIPT_DIR/sqlite_case_study/sqlite_threadtest_coz_before" \
    "$SCRIPT_DIR/sqlite_case_study/sqlite_threadtest_coz_after"
make -C "$SCRIPT_DIR/sqlite_case_study" clean >/dev/null 2>&1 || true
printf '  removed bench binaries\n'

# Coz outputs from previous runs. Keep build logs and hardware metadata.
rm -f \
    "$ROOT/data/coz/profile.coz" \
    "$ROOT/data/coz/coz_sqlite_raw.txt" \
    "$ROOT/data/coz/coz_sqlite_parsed.csv" \
    "$ROOT/data/coz/coz_prediction_vs_actual.csv" \
    "$ROOT/data/coz/sqlite_before_after_runs.csv" \
    "$ROOT/data/coz/sqlite_before_after_summary.csv" \
    "$ROOT/data/coz/coz_findings.txt" \
    "$ROOT/data/coz/perf_sqlite_before.data" \
    "$ROOT/data/coz/perf_sqlite_before_report.txt" \
    "$ROOT/data/coz/perf_sqlite_before_summary.txt" \
    "$ROOT/data/coz/perf_sqlite_blocked_reason.txt"
rm -f \
    "$ROOT/plots/coz/sqlite_coz_causal_profile.png" \
    "$ROOT/plots/coz/sqlite_prediction_vs_actual.png" \
    "$ROOT/plots/coz/sqlite_before_after_speedup.png" \
    "$ROOT/plots/coz/sqlite_perf_vs_coz_comparison.png"
printf '  removed Paper 1 data + plot outputs (kept build logs and hardware metadata)\n'

# Defensive: if any auto-generated stub patch from an old version of
# apply_sqlite_fix.sh is sitting in patches/, remove it. The notes file
# stays.
if [ -f "$SCRIPT_DIR/patches/sqlite_indirect_to_direct.patch" ]; then
    if grep -q 'COZ_DIRECT_CALLS_STUB_PRESENT' \
        "$SCRIPT_DIR/patches/sqlite_indirect_to_direct.patch" 2>/dev/null; then
        rm -f "$SCRIPT_DIR/patches/sqlite_indirect_to_direct.patch"
        printf '  removed stale auto-generated stub patch\n'
    else
        printf '  keeping existing finalized patch in patches/\n'
    fi
fi

printf '\nClean done. Re-run with:\n'
printf '  REPS=30 ./scripts/run_all_paper1_edlab.sh\n'
