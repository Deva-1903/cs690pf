#!/usr/bin/env bash
# Paper 3 driver -- Mytkowicz layout reproduction.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
EDLAB_REPO_ROOT="$ROOT"
# shellcheck disable=SC1091
source "$ROOT/scripts/edlab_guard.sh"
edlab_require_or_exit "paper3_top_level"

LOG_DIR="$ROOT/data/logs"
mkdir -p "$LOG_DIR"
LOG_FILE="$LOG_DIR/paper3_$(date '+%Y%m%dT%H%M%S').log"

printf 'Paper 3 EdLab driver. Streaming output to %s\n' "$LOG_FILE"
"$ROOT/paper_mytkowicz/run_all_mytkowicz_edlab.sh" 2>&1 | tee "$LOG_FILE"

printf '\n=== Paper 3 verifier ===\n'
python3 "$ROOT/paper_mytkowicz/verify_edlab_outputs.py" || true
