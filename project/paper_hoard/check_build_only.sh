#!/usr/bin/env bash
# Compile-and-import-only sanity check for Paper 2 (Hoard).
# May be run anywhere. Does NOT collect timing data.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

printf '== paper_hoard: build check ==\n'
make -C "$SCRIPT_DIR" all

printf '\n== paper_hoard: shell script syntax ==\n'
for f in "$SCRIPT_DIR"/run_*_edlab.sh "$SCRIPT_DIR/check_build_only.sh"; do
    bash -n "$f" && printf '  ok: %s\n' "$f"
done

printf '\n== paper_hoard: python analyzer + verifier syntax/import ==\n'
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
py_check "analyze_hoard.py" "$SCRIPT_DIR/analyze_hoard.py"
py_check "verify_edlab_outputs.py" "$SCRIPT_DIR/verify_edlab_outputs.py"

printf '\nBuild check passed. NO timing data was collected.\n'
printf 'To collect data, ssh into EdLab and run:\n'
printf '  REPS=30 THREADS_LIST="1 2 4 8 16" OBJECT_SIZES="64 256 1024" %s/run_all_hoard_edlab.sh\n' "$SCRIPT_DIR"
