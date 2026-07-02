#!/usr/bin/env bash
# Paper 2 (Hoard) -- EdLab driver: build, collect hardware metadata, run all
# four benchmarks, analyze, verify.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
EDLAB_REPO_ROOT="$ROOT"
# shellcheck disable=SC1091
source "$ROOT/scripts/edlab_guard.sh"
edlab_require_or_exit "paper2_all"
edlab_check_python_deps

printf '== collecting hardware metadata ==\n'
"$ROOT/scripts/collect_hardware_metadata.sh" || true

printf '\n== building Hoard / jemalloc / mimalloc from source (idempotent) ==\n'
"$SCRIPT_DIR/build_allocators_from_source.sh" || \
    printf 'WARN: allocator build had errors; comparison will fall back to system allocator only.\n'

printf '\n== building paper_hoard benchmark binaries ==\n'
make -C "$SCRIPT_DIR" all

printf '\n== false_sharing ==\n'
"$SCRIPT_DIR/run_false_sharing_edlab.sh"

printf '\n== allocator_scalability ==\n'
"$SCRIPT_DIR/run_allocator_scalability_edlab.sh"

printf '\n== producer_consumer_blowup ==\n'
"$SCRIPT_DIR/run_producer_consumer_blowup_edlab.sh"

printf '\n== mini_hoard_sim ==\n'
"$SCRIPT_DIR/run_mini_hoard_sim_edlab.sh"

printf '\n== analyze ==\n'
python3 "$SCRIPT_DIR/analyze_hoard.py" || \
    printf 'WARN: analyzer failed (likely missing pandas/matplotlib). Install with: pip3 install --user pandas matplotlib numpy\n'

printf '\n== verify ==\n'
python3 "$SCRIPT_DIR/verify_edlab_outputs.py" || \
    printf 'WARN: verifier failed (likely missing pandas). Raw CSVs are still under data/hoard/.\n'

printf '\nAll Paper 2 outputs are under %s/data/hoard and %s/plots/hoard\n' "$ROOT" "$ROOT"
