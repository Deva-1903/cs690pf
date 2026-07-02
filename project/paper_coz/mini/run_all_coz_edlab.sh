#!/usr/bin/env bash
# Paper 1 (Coz) -- EdLab driver: build, collect hardware metadata, run all
# four mini causal-profiler experiments, analyze, and verify.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
EDLAB_REPO_ROOT="$ROOT"
# shellcheck disable=SC1091
source "$ROOT/scripts/edlab_guard.sh"
edlab_require_or_exit "paper1_all"

printf '== building paper_coz binaries ==\n'
make -C "$SCRIPT_DIR" all

printf '\n== collecting hardware metadata ==\n'
"$ROOT/scripts/collect_hardware_metadata.sh"

printf '\n== critical_path ==\n'
"$SCRIPT_DIR/run_critical_path_edlab.sh"

printf '\n== pipeline ==\n'
"$SCRIPT_DIR/run_pipeline_edlab.sh"

printf '\n== contention ==\n'
"$SCRIPT_DIR/run_contention_edlab.sh"

printf '\n== sqlite_like ==\n'
"$SCRIPT_DIR/run_sqlite_like_edlab.sh"

printf '\n== analyze ==\n'
python3 "$SCRIPT_DIR/analyze_coz.py"

printf '\n== verify ==\n'
python3 "$SCRIPT_DIR/verify_edlab_outputs.py"

printf '\nAll Paper 1 outputs are under %s/data/coz and %s/plots/coz\n' "$ROOT" "$ROOT"
