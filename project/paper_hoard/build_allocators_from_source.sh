#!/usr/bin/env bash
# Wrapper: build Hoard, jemalloc, mimalloc from source without sudo.
# Delegates to paper_hoard/setup_allocators.sh, which is the existing
# implementation. The wrapper exists so the new EdLab driver naming
# (build_allocators_from_source.sh) is consistent with paper_coz.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# This is build/setup only (no timing experiments). Safe to run anywhere.
exec "$SCRIPT_DIR/setup_allocators.sh" "$@"
