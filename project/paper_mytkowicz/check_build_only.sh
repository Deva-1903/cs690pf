#!/usr/bin/env bash
# Compile-and-syntax-only sanity check for Paper 3 (Mytkowicz layout).
# Runs anywhere. Does NOT collect timing data.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

printf '== paper_mytkowicz: shell script syntax ==\n'
for f in "$SCRIPT_DIR"/*.sh; do
    [ -f "$f" ] || continue
    bash -n "$f" && printf '  ok: %s\n' "$f"
done

printf '\n== paper_mytkowicz: python analyzers syntax/import ==\n'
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
for py in analyze_layout.py analyze_sqlite_layout.py analyze_sqlite_o2_o3.py verify_edlab_outputs.py; do
    [ -f "$SCRIPT_DIR/$py" ] || continue
    py_check "$py" "$SCRIPT_DIR/$py"
done

printf '\nBuild check passed. NO timing data was collected.\n'
printf 'To collect data, ssh into EdLab and run:\n'
printf '  REPS=30 ./scripts/run_all_paper3_edlab.sh\n'
