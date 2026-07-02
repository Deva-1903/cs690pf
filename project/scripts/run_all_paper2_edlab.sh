#!/usr/bin/env bash
# Paper 2 driver -- Hoard scalability + false sharing + producer/consumer.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
EDLAB_REPO_ROOT="$ROOT"
# shellcheck disable=SC1091
source "$ROOT/scripts/edlab_guard.sh"
edlab_require_or_exit "paper2_top_level"

LOG_DIR="$ROOT/data/logs"
mkdir -p "$LOG_DIR"
LOG_FILE="$LOG_DIR/paper2_$(date '+%Y%m%dT%H%M%S').log"

printf 'Paper 2 EdLab driver. Streaming output to %s\n' "$LOG_FILE"
"$ROOT/paper_hoard/run_all_hoard_edlab.sh" 2>&1 | tee "$LOG_FILE"

printf '\n=== Paper 2 verifier ===\n'
python3 "$ROOT/paper_hoard/verify_edlab_outputs.py" || true
