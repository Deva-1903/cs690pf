#!/usr/bin/env bash
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT/env/setup_paths.sh"

print_run_metadata "minimal all runner" "$@"

printf 'Running tool check...\n'
"$ROOT/env/check_tools.sh"

printf '\nRunning hardware collection...\n'
"$ROOT/env/collect_hardware.sh"

printf '\nRunning Mytkowicz layout-padding experiment...\n'
"$ROOT/paper_mytkowicz/run_layout_padding.sh"

printf '\nAnalyzing Mytkowicz layout-padding results...\n'
"$ROOT/paper_mytkowicz/analyze_layout.py"

printf '\nSkipping Hoard and Coz for this phase. Their scaffolds are present, but Phase 1 must produce a reportable Mytkowicz result before source-build work begins.\n'
