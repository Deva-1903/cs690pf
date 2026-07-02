#!/usr/bin/env bash
# Paper 1 driver -- run the real Coz SQLite reproduction end-to-end.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
EDLAB_REPO_ROOT="$ROOT"
# shellcheck disable=SC1091
source "$ROOT/scripts/edlab_guard.sh"
edlab_require_or_exit "paper1_top_level"

LOG_DIR="$ROOT/data/logs"
mkdir -p "$LOG_DIR"
LOG_FILE="$LOG_DIR/paper1_$(date '+%Y%m%dT%H%M%S').log"

printf 'Paper 1 EdLab driver. Streaming output to %s\n' "$LOG_FILE"
"$ROOT/scripts/collect_hardware_metadata.sh" || true

"$ROOT/paper_coz/run_all_coz_sqlite_edlab.sh" 2>&1 | tee "$LOG_FILE"

printf '\n=== Paper 1 verifier ===\n'
python3 "$ROOT/paper_coz/verify_edlab_outputs.py" || true
