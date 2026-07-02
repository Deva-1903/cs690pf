#!/usr/bin/env bash
# Build the SQLite case-study benchmark for Coz.
#
# Builds two SQLite copies under third_party/install/sqlite_{before,after}:
#   - "before" is the unmodified SQLite autoconf source tree.
#   - "after"  is the same source with the patches in paper_coz/patches/ applied.
# Then builds two benchmark binaries:
#   paper_coz/sqlite_case_study/sqlite_threadtest_coz_before
#   paper_coz/sqlite_case_study/sqlite_threadtest_coz_after
#
# If patches/ is empty (no fix yet), the "after" build mirrors "before" so
# scripts continue to work. apply_sqlite_fix.sh creates the patch.
#
# Build/setup only; produces no timing data. May run anywhere.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

LOG_DIR="$ROOT/data/coz"
LOG="$LOG_DIR/sqlite_build_log.txt"
mkdir -p "$LOG_DIR"

SQLITE_TARBALL_URL="${SQLITE_TARBALL_URL:-https://www.sqlite.org/2024/sqlite-autoconf-3460000.tar.gz}"
SQLITE_TARBALL_NAME="${SQLITE_TARBALL_URL##*/}"
SQLITE_TOPDIR="$ROOT/third_party/src/sqlite"
SRC_BEFORE="$SQLITE_TOPDIR/before"
SRC_AFTER="$SQLITE_TOPDIR/after"
INSTALL_BEFORE="$ROOT/third_party/install/sqlite_before"
INSTALL_AFTER="$ROOT/third_party/install/sqlite_after"
PATCH_DIR="$SCRIPT_DIR/patches"

mkdir -p "$SQLITE_TOPDIR" "$INSTALL_BEFORE" "$INSTALL_AFTER" "$LOG_DIR" "$PATCH_DIR"

{
    printf '=== build_sqlite_case_study.sh ===\n'
    printf 'started_at=%s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z' 2>/dev/null || date)"
    printf 'host=%s\n' "$(hostname 2>/dev/null || echo unknown)"
    printf 'tarball=%s\n' "$SQLITE_TARBALL_URL"
    printf 'install_before=%s\n' "$INSTALL_BEFORE"
    printf 'install_after=%s\n' "$INSTALL_AFTER"
    printf '\n'
} > "$LOG"

# 1. Acquire the SQLite source if not already present. We try, in order:
#    a) existing tree under third_party/src/sqlite/source
#    b) sibling repo at $ROOT/third_party/src/sqlite-autoconf-* (used by paper_mytkowicz)
#    c) curl/wget the tarball.
SOURCE_TARBALL=""
if [ -d "$SQLITE_TOPDIR/source" ]; then
    printf 'reusing existing %s/source\n' "$SQLITE_TOPDIR" >> "$LOG"
else
    EXISTING="$(ls -d "$ROOT"/third_party/src/sqlite-autoconf-* 2>/dev/null | head -n1 || true)"
    if [ -n "$EXISTING" ]; then
        printf 'reusing %s as source tree\n' "$EXISTING" >> "$LOG"
        cp -R "$EXISTING" "$SQLITE_TOPDIR/source"
    fi
fi
if [ ! -d "$SQLITE_TOPDIR/source" ]; then
    SOURCE_TARBALL="$SQLITE_TOPDIR/$SQLITE_TARBALL_NAME"
    if [ ! -f "$SOURCE_TARBALL" ]; then
        if command -v curl >/dev/null 2>&1; then
            curl -fL --retry 3 -o "$SOURCE_TARBALL" "$SQLITE_TARBALL_URL" >>"$LOG" 2>&1 || {
                printf 'BUILD_FAILED: tarball download failed. See %s\n' "$LOG"; exit 1
            }
        elif command -v wget >/dev/null 2>&1; then
            wget -O "$SOURCE_TARBALL" "$SQLITE_TARBALL_URL" >>"$LOG" 2>&1 || {
                printf 'BUILD_FAILED: tarball download failed. See %s\n' "$LOG"; exit 1
            }
        else
            printf 'BUILD_FAILED: neither curl nor wget available, and no source tree present.\n' | tee -a "$LOG"
            exit 1
        fi
    fi
    mkdir -p "$SQLITE_TOPDIR/extract"
    (cd "$SQLITE_TOPDIR/extract" && tar xzf "$SOURCE_TARBALL") >>"$LOG" 2>&1 || {
        printf 'BUILD_FAILED: tar extract failed.\n' | tee -a "$LOG"; exit 1
    }
    EXTRACTED="$(ls -d "$SQLITE_TOPDIR/extract"/* 2>/dev/null | head -n1)"
    if [ -z "$EXTRACTED" ]; then
        printf 'BUILD_FAILED: extracted tree not found.\n' | tee -a "$LOG"; exit 1
    fi
    mv "$EXTRACTED" "$SQLITE_TOPDIR/source"
fi

# 2. Materialize before/ and after/ trees.
# Also wipe any stale install prefixes from previous failed runs so
# `make install` does not collide with leftover headers/libs.
rm -rf "$SRC_BEFORE" "$SRC_AFTER" "$INSTALL_BEFORE" "$INSTALL_AFTER"
mkdir -p "$INSTALL_BEFORE" "$INSTALL_AFTER"
cp -R "$SQLITE_TOPDIR/source" "$SRC_BEFORE"
cp -R "$SQLITE_TOPDIR/source" "$SRC_AFTER"
printf 'src_before=%s src_after=%s install_before=%s install_after=%s\n' \
    "$SRC_BEFORE" "$SRC_AFTER" "$INSTALL_BEFORE" "$INSTALL_AFTER" | tee -a "$LOG"

# 3. Apply patches into after/ if any *.patch files exist.
APPLIED=0
for p in "$PATCH_DIR"/*.patch; do
    [ -f "$p" ] || continue
    printf '== applying %s ==\n' "$p" | tee -a "$LOG"
    if ( cd "$SRC_AFTER" && patch -p1 < "$p" ) >>"$LOG" 2>&1; then
        APPLIED=$((APPLIED + 1))
    else
        printf 'BUILD_FAILED: patch %s did not apply cleanly. See %s\n' "$p" "$LOG"
        exit 2
    fi
done
printf 'patches_applied=%d\n' "$APPLIED" | tee -a "$LOG"

# 4. Build both flavors with -O3 -g -fno-omit-frame-pointer (Coz-recommended).
build_one() {
    local src="$1" prefix="$2" tag="$3"
    cd "$src"
    printf '== configuring sqlite (%s) ==\n' "$tag" | tee -a "$LOG"
    ./configure --prefix="$prefix" --disable-static-shell \
        CFLAGS="-O3 -g -fno-omit-frame-pointer" >>"$LOG" 2>&1 || {
            printf 'BUILD_FAILED: configure (%s)\n' "$tag"; return 1; }
    make -j"$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)" >>"$LOG" 2>&1 || {
        printf 'BUILD_FAILED: make (%s)\n' "$tag"; return 1; }
    make install >>"$LOG" 2>&1 || {
        printf 'BUILD_FAILED: install (%s)\n' "$tag"; return 1; }
    return 0
}

build_one "$SRC_BEFORE" "$INSTALL_BEFORE" "before" || exit 3
build_one "$SRC_AFTER"  "$INSTALL_AFTER"  "after"  || exit 4

cd "$ROOT"

# 5. Build the two benchmark binaries against the two SQLite copies.
COZ_INCLUDE="${COZ_INCLUDE:-$ROOT/third_party/install/coz/include}"
[ -f "$COZ_INCLUDE/coz.h" ] || COZ_INCLUDE=""

BENCH_DIR="$SCRIPT_DIR/sqlite_case_study"

build_bench() {
    local prefix="$1" out="$2"
    local libdir
    if [ -d "$prefix/lib64" ]; then libdir="$prefix/lib64"; else libdir="$prefix/lib"; fi
    # Note: do NOT `make clean` here. The Makefile's `clean` target removes
    # BOTH bench binaries, so cleaning between the before- and after-build
    # would wipe the just-built _before binary. We clean once before the
    # first build_bench call (above), and rely on make's own dependency
    # tracking to rebuild the requested target if its sources changed.
    SQLITE_INC="$prefix/include" SQLITE_LIB="$libdir" \
        SQLITE_RPATH="-Wl,-rpath,$libdir" \
        COZ_INCLUDE="$COZ_INCLUDE" \
        make -C "$BENCH_DIR" "$out" >>"$LOG" 2>&1 || {
            printf 'BUILD_FAILED: bench %s\n' "$out"; return 1; }
    return 0
}

# Wipe both bench binaries once, before either build_bench call, so we
# always start from a known clean state.
make -C "$BENCH_DIR" clean >>"$LOG" 2>&1 || true

build_bench "$INSTALL_BEFORE" "sqlite_threadtest_coz_before" || exit 5
build_bench "$INSTALL_AFTER"  "sqlite_threadtest_coz_after"  || exit 6

{
    printf '\n=== build summary ===\n'
    printf 'sqlite_before_install=%s\n' "$INSTALL_BEFORE"
    printf 'sqlite_after_install=%s\n'  "$INSTALL_AFTER"
    printf 'bench_before=%s\n' "$BENCH_DIR/sqlite_threadtest_coz_before"
    printf 'bench_after=%s\n'  "$BENCH_DIR/sqlite_threadtest_coz_after"
    printf 'coz_include=%s\n'  "${COZ_INCLUDE:-NOT_FOUND_BUILT_WITHOUT_COZ_PROGRESS}"
    printf 'patches_applied=%d\n' "$APPLIED"
} | tee -a "$LOG"

printf 'BUILD_OK\n' | tee -a "$LOG"
exit 0
