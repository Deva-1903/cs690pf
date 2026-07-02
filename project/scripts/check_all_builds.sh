#!/usr/bin/env bash
# Local build/syntax check across all three papers. NO timing data is
# generated. Safe to run anywhere, including off EdLab.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

printf '\n##### Paper 1 (Coz SQLite real reproduction) #####\n'
"$ROOT/paper_coz/check_build_only.sh" || {
    printf 'paper_coz check_build_only.sh FAILED\n'; exit 1; }

printf '\n##### Paper 2 (Hoard) #####\n'
"$ROOT/paper_hoard/check_build_only.sh" || {
    printf 'paper_hoard check_build_only.sh FAILED\n'; exit 1; }

printf '\n##### Paper 3 (Mytkowicz layout) #####\n'
"$ROOT/paper_mytkowicz/check_build_only.sh" || {
    printf 'paper_mytkowicz check_build_only.sh FAILED\n'; exit 1; }

printf '\n##### Top-level shell scripts (syntax only) #####\n'
for f in "$SCRIPT_DIR"/run_all_paper1_edlab.sh \
         "$SCRIPT_DIR"/run_all_paper2_edlab.sh \
         "$SCRIPT_DIR"/run_all_paper3_edlab.sh \
         "$SCRIPT_DIR"/run_all_final_edlab.sh \
         "$SCRIPT_DIR"/edlab_guard.sh \
         "$SCRIPT_DIR"/collect_hardware_metadata.sh; do
    if [ -f "$f" ]; then
        bash -n "$f" && printf '  ok: %s\n' "$f"
    fi
done

printf '\nAll build/syntax checks passed. NO timing data was generated.\n'
printf 'To collect data, ssh into EdLab and run one of:\n'
printf '  REPS=30 ./scripts/run_all_paper1_edlab.sh   # Paper 1 only\n'
printf '  REPS=30 ./scripts/run_all_paper2_edlab.sh   # Paper 2 only\n'
printf '  RUN_PAPER1=1 RUN_PAPER2=1 RUN_PAPER3=0 REPS=30 ./scripts/run_all_final_edlab.sh\n'
