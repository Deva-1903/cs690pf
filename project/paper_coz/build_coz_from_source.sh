#!/usr/bin/env bash
# Build real Coz from source, no sudo.
#
# Sources:    third_party/src/coz
# Build dir:  third_party/src/coz/build
# Install:    third_party/install/coz/{bin,include,lib*}
# Logs:       data/coz/coz_build_log.txt
#
# Coz upstream: https://github.com/plasma-umass/coz
# We pin to whatever the default branch is; record the commit in the log.
#
# This is build/setup only; no timing data is produced. May run anywhere.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

COZ_REPO="${COZ_REPO:-https://github.com/plasma-umass/coz.git}"
COZ_REF="${COZ_REF:-master}"
SRC_DIR="$ROOT/third_party/src/coz"
INSTALL_PREFIX="$ROOT/third_party/install/coz"
LOG_DIR="$ROOT/data/coz"
LOG="$LOG_DIR/coz_build_log.txt"

mkdir -p "$ROOT/third_party/src" "$INSTALL_PREFIX" "$LOG_DIR"

{
    printf '=== build_coz_from_source.sh ===\n'
    printf 'started_at=%s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z' 2>/dev/null || date)"
    printf 'host=%s\n' "$(hostname 2>/dev/null || echo unknown)"
    printf 'repo=%s\n' "$COZ_REPO"
    printf 'ref=%s\n' "$COZ_REF"
    printf 'install_prefix=%s\n' "$INSTALL_PREFIX"
    printf '\n'
} > "$LOG"

require() {
    local cmd="$1"
    if ! command -v "$cmd" >/dev/null 2>&1; then
        printf 'MISSING_DEPENDENCY: %s\n' "$cmd" | tee -a "$LOG"
        return 1
    fi
}

missing=0
for cmd in git cmake make python3; do
    require "$cmd" || missing=1
done
if ! command -v g++ >/dev/null 2>&1 && ! command -v clang++ >/dev/null 2>&1; then
    printf 'MISSING_DEPENDENCY: g++ or clang++\n' | tee -a "$LOG"
    missing=1
fi
if [ "$missing" -eq 1 ]; then
    printf 'BUILD_FAILED: missing dependencies. See %s\n' "$LOG"
    exit 1
fi

# Coz needs libelfin or libdwarf (depending on version). It bundles libelfin
# as a submodule. We rely on git submodule update to fetch it.

if [ ! -d "$SRC_DIR/.git" ]; then
    printf '== cloning %s ==\n' "$COZ_REPO" | tee -a "$LOG"
    git clone "$COZ_REPO" "$SRC_DIR" >>"$LOG" 2>&1 || {
        printf 'BUILD_FAILED: git clone failed (network blocked?). See %s\n' "$LOG"
        exit 2
    }
fi
git -C "$SRC_DIR" fetch --all --tags >>"$LOG" 2>&1 || true
git -C "$SRC_DIR" checkout "$COZ_REF" >>"$LOG" 2>&1 || true
git -C "$SRC_DIR" submodule update --init --recursive >>"$LOG" 2>&1 || true
printf 'commit=%s\n' "$(git -C "$SRC_DIR" rev-parse HEAD 2>/dev/null || echo unknown)" | tee -a "$LOG"

cd "$SRC_DIR"
mkdir -p build
cd build
printf '== cmake ==\n' | tee -a "$LOG"
if ! cmake .. -DCMAKE_INSTALL_PREFIX="$INSTALL_PREFIX" -DCMAKE_BUILD_TYPE=Release >>"$LOG" 2>&1; then
    printf 'BUILD_FAILED: cmake configure failed. See %s\n' "$LOG"
    exit 3
fi
printf '== make -j ==\n' | tee -a "$LOG"
if ! make -j"$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)" >>"$LOG" 2>&1; then
    printf 'BUILD_FAILED: make failed. See %s\n' "$LOG"
    exit 4
fi
printf '== make install ==\n' | tee -a "$LOG"
if ! make install >>"$LOG" 2>&1; then
    printf 'BUILD_FAILED: install failed. See %s\n' "$LOG"
    exit 5
fi

# Sanity: locate coz binary and header.
COZ_BIN="$INSTALL_PREFIX/bin/coz"
COZ_HEADER="$(find "$INSTALL_PREFIX" -name coz.h 2>/dev/null | head -n1)"
{
    printf '\n=== install summary ===\n'
    printf 'coz_bin=%s\n' "${COZ_BIN}"
    printf 'coz_header=%s\n' "${COZ_HEADER:-MISSING}"
    [ -x "$COZ_BIN" ] && "$COZ_BIN" --help 2>&1 | head -5 || printf 'coz --help failed\n'
} | tee -a "$LOG"

if [ ! -x "$COZ_BIN" ] || [ -z "$COZ_HEADER" ]; then
    printf 'BUILD_FAILED: coz binary or coz.h not found after install. See %s\n' "$LOG"
    exit 6
fi

printf 'BUILD_OK: %s\n' "$INSTALL_PREFIX" | tee -a "$LOG"
printf 'export PATH="%s/bin:$PATH"\n' "$INSTALL_PREFIX"
printf 'export LD_LIBRARY_PATH="%s/lib:%s/lib64:${LD_LIBRARY_PATH:-}"\n' "$INSTALL_PREFIX" "$INSTALL_PREFIX"
exit 0
