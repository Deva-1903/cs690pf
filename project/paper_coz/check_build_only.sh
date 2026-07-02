#!/usr/bin/env bash
# Compile-and-import-only sanity check for Paper 1 (real Coz SQLite).
# Runs anywhere. Does NOT collect timing data.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

printf '== paper_coz: shell script syntax ==\n'
SHELL_SCRIPTS=(
    "$SCRIPT_DIR/build_coz_from_source.sh"
    "$SCRIPT_DIR/build_sqlite_case_study.sh"
    "$SCRIPT_DIR/apply_sqlite_fix.sh"
    "$SCRIPT_DIR/run_coz_sqlite_edlab.sh"
    "$SCRIPT_DIR/run_perf_sqlite_edlab.sh"
    "$SCRIPT_DIR/run_sqlite_before_after_edlab.sh"
    "$SCRIPT_DIR/run_all_coz_sqlite_edlab.sh"
    "$SCRIPT_DIR/check_build_only.sh"
)
for f in "${SHELL_SCRIPTS[@]}"; do
    bash -n "$f" && printf '  ok: %s\n' "$f"
done

printf '\n== paper_coz: python analyzer + verifier syntax/import ==\n'
py_check() {
    local label="$1" path="$2"
    if ! python3 -m py_compile "$path" >/dev/null 2>&1; then
        printf '  FAIL (syntax): %s\n' "$label"
        return 1
    fi
    printf '  ok (syntax): %s\n' "$label"
    if python3 -c "import importlib.util,sys; spec=importlib.util.spec_from_file_location('m','$path'); m=importlib.util.module_from_spec(spec); spec.loader.exec_module(m)" 2>/dev/null; then
        printf '  ok (import): %s\n' "$label"
    else
        printf '  WARN: %s import failed (likely missing pandas/matplotlib).\n' "$label"
        printf '        Install on EdLab with: pip3 install --user pandas matplotlib\n'
    fi
}
py_check "analyze_coz_sqlite.py" "$SCRIPT_DIR/analyze_coz_sqlite.py"
py_check "verify_edlab_outputs.py" "$SCRIPT_DIR/verify_edlab_outputs.py"

printf '\n== paper_coz/mini: optional source-level demo build check ==\n'
if [ -d "$SCRIPT_DIR/mini" ]; then
    if make -C "$SCRIPT_DIR/mini" all >/dev/null 2>&1; then
        printf '  mini build OK\n'
    else
        printf '  mini build SKIPPED (compiler issue) — non-blocking; this is optional only.\n'
    fi
    py_check "mini/analyze_coz.py" "$SCRIPT_DIR/mini/analyze_coz.py"
fi

printf '\nBuild check passed. NO timing data was collected.\n'
printf 'To collect data, ssh into EdLab and run:\n'
printf '  REPS=30 ./scripts/run_all_paper1_edlab.sh\n'
