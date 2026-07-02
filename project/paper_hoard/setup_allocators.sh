#!/usr/bin/env bash
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
source "$ROOT/env/setup_paths.sh"

print_run_metadata "hoard allocator setup" "$@"

SRC_DIR="$ROOT/third_party/src"
BUILD_DIR="$ROOT/third_party/build"
INSTALL_DIR="$ROOT/third_party/install"
OUT_DIR="$ROOT/data/hoard"
mkdir -p "$SRC_DIR" "$BUILD_DIR" "$INSTALL_DIR" "$OUT_DIR"

STAMP="$(date '+%Y%m%d_%H%M%S')"
LOG="$OUT_DIR/setup_allocators_${STAMP}.log"
STATUS="$OUT_DIR/allocator_build_status_${STAMP}.csv"
JOBS="${JOBS:-$(core_count_string)}"
case "$JOBS" in
  ''|unknown|*[!0-9]*) JOBS=2 ;;
esac

JEMALLOC_VERSION="${JEMALLOC_VERSION:-5.3.0}"
MIMALLOC_VERSION="${MIMALLOC_VERSION:-v2.1.7}"
HOARD_REPO="${HOARD_REPO:-https://github.com/emeryberger/Hoard.git}"

printf 'allocator,status,prefix,library,notes\n' > "$STATUS"

log() {
  printf '%s\n' "$*" | tee -a "$LOG"
}

status_row() {
  local allocator="$1"
  local status="$2"
  local prefix="$3"
  local library="$4"
  local notes="$5"
  {
    csv_escape "$allocator"
    printf ','
    csv_escape "$status"
    printf ','
    csv_escape "$prefix"
    printf ','
    csv_escape "$library"
    printf ','
    csv_escape "$notes"
    printf '\n'
  } >> "$STATUS"
}

run_logged() {
  log "RUN: $*"
  "$@" >> "$LOG" 2>&1
  local rc="$?"
  if [ "$rc" -ne 0 ]; then
    log "FAILED($rc): $*"
  fi
  return "$rc"
}

fetch_url() {
  local url="$1"
  local dest="$2"
  if [ -f "$dest" ]; then
    log "Using existing download: $dest"
    return 0
  fi
  if command -v curl >/dev/null 2>&1; then
    run_logged curl -L --fail -o "$dest" "$url"
  elif command -v wget >/dev/null 2>&1; then
    run_logged wget -O "$dest" "$url"
  else
    log "No curl or wget available to fetch $url"
    return 1
  fi
}

clone_repo() {
  local url="$1"
  local dest="$2"
  local ref="${3:-}"
  if [ -d "$dest/.git" ]; then
    log "Using existing clone: $dest"
    return 0
  fi
  if ! command -v git >/dev/null 2>&1; then
    log "git is not available; cannot clone $url"
    return 1
  fi
  if [ -n "$ref" ]; then
    run_logged git clone --depth 1 --branch "$ref" "$url" "$dest"
  else
    run_logged git clone --depth 1 "$url" "$dest"
  fi
}

find_allocator_lib() {
  local prefix="$1"
  local pattern="$2"
  find -L "$prefix" -type f \( -name "$pattern.so" -o -name "$pattern.so.*" -o -name "$pattern.dylib" \) 2>/dev/null | sort | head -n 1
}

install_jemalloc() {
  local prefix="$INSTALL_DIR/jemalloc"
  local lib
  lib="$(find_allocator_lib "$prefix" "libjemalloc")"
  if [ -n "$lib" ] && [ "${FORCE_REBUILD:-0}" != "1" ]; then
    log "jemalloc already installed: $lib"
    status_row "jemalloc" "found" "$prefix" "$lib" "existing install"
    return 0
  fi

  local tarball="$SRC_DIR/jemalloc-${JEMALLOC_VERSION}.tar.bz2"
  local src="$SRC_DIR/jemalloc-${JEMALLOC_VERSION}"
  local url="https://github.com/jemalloc/jemalloc/releases/download/${JEMALLOC_VERSION}/jemalloc-${JEMALLOC_VERSION}.tar.bz2"

  if [ ! -d "$src" ]; then
    if fetch_url "$url" "$tarball"; then
      run_logged tar -xjf "$tarball" -C "$SRC_DIR" || {
        status_row "jemalloc" "failed" "$prefix" "" "tar extraction failed; see $LOG"
        return 1
      }
    else
      status_row "jemalloc" "failed" "$prefix" "" "download failed; see $LOG"
      return 1
    fi
  fi

  if [ ! -x "$src/configure" ]; then
    run_logged chmod +x "$src/configure"
  fi

  (
    cd "$src" &&
      ./configure --prefix="$prefix" --enable-shared --disable-static &&
      make -j "$JOBS" &&
      make install
  ) >> "$LOG" 2>&1
  local rc="$?"
  if [ "$rc" -ne 0 ]; then
    log "jemalloc build failed with exit $rc"
    status_row "jemalloc" "failed" "$prefix" "" "build failed; see $LOG"
    return 1
  fi

  lib="$(find_allocator_lib "$prefix" "libjemalloc")"
  if [ -n "$lib" ]; then
    status_row "jemalloc" "built" "$prefix" "$lib" "version $JEMALLOC_VERSION"
    log "jemalloc built: $lib"
    return 0
  fi
  status_row "jemalloc" "failed" "$prefix" "" "build finished but library not found"
  return 1
}

install_mimalloc() {
  local prefix="$INSTALL_DIR/mimalloc"
  local src="$SRC_DIR/mimalloc-${MIMALLOC_VERSION}"
  local build="$BUILD_DIR/mimalloc-${MIMALLOC_VERSION}"
  local lib
  lib="$(find_allocator_lib "$prefix" "libmimalloc")"
  if [ -n "$lib" ] && [ "${FORCE_REBUILD:-0}" != "1" ]; then
    log "mimalloc already installed: $lib"
    status_row "mimalloc" "found" "$prefix" "$lib" "existing install"
    return 0
  fi

  if ! command -v cmake >/dev/null 2>&1; then
    log "cmake is not available; cannot build mimalloc"
    status_row "mimalloc" "failed" "$prefix" "" "cmake unavailable"
    return 1
  fi

  clone_repo "https://github.com/microsoft/mimalloc.git" "$src" "$MIMALLOC_VERSION" || {
    status_row "mimalloc" "failed" "$prefix" "" "git clone failed; see $LOG"
    return 1
  }

  run_logged cmake -S "$src" -B "$build" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$prefix" \
    -DMI_BUILD_TESTS=OFF \
    -DMI_BUILD_SHARED=ON || {
      status_row "mimalloc" "failed" "$prefix" "" "cmake configure failed; see $LOG"
      return 1
    }
  run_logged cmake --build "$build" --parallel "$JOBS" || {
    status_row "mimalloc" "failed" "$prefix" "" "cmake build failed; see $LOG"
    return 1
  }
  run_logged cmake --install "$build" || {
    status_row "mimalloc" "failed" "$prefix" "" "cmake install failed; see $LOG"
    return 1
  }

  lib="$(find_allocator_lib "$prefix" "libmimalloc")"
  if [ -n "$lib" ]; then
    status_row "mimalloc" "built" "$prefix" "$lib" "version $MIMALLOC_VERSION"
    log "mimalloc built: $lib"
    return 0
  fi
  status_row "mimalloc" "failed" "$prefix" "" "install finished but library not found"
  return 1
}

install_hoard() {
  local prefix="$INSTALL_DIR/hoard"
  local src="$SRC_DIR/Hoard"
  local build="$BUILD_DIR/hoard"
  local lib
  lib="$(find_allocator_lib "$prefix" "libhoard")"
  if [ -n "$lib" ] && [ "${FORCE_REBUILD:-0}" != "1" ]; then
    log "Hoard already installed: $lib"
    status_row "hoard" "found" "$prefix" "$lib" "existing install"
    return 0
  fi

  if ! command -v cmake >/dev/null 2>&1; then
    log "cmake is not available; cannot build Hoard"
    status_row "hoard" "failed" "$prefix" "" "cmake unavailable"
    return 1
  fi

  clone_repo "$HOARD_REPO" "$src" "" || {
    status_row "hoard" "failed" "$prefix" "" "git clone failed; see $LOG"
    return 1
  }
  if [ -f "$src/.gitmodules" ]; then
    (
      cd "$src" &&
        git submodule update --init --recursive
    ) >> "$LOG" 2>&1 || log "Hoard submodule update failed; continuing to CMake so the exact build error is captured"
  fi

  run_logged cmake -S "$src" -B "$build" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$prefix" || {
      status_row "hoard" "failed" "$prefix" "" "cmake configure failed; see $LOG"
      return 1
    }
  run_logged cmake --build "$build" --parallel "$JOBS" || {
    status_row "hoard" "failed" "$prefix" "" "cmake build failed; see $LOG"
    return 1
  }

  mkdir -p "$prefix/lib"
  lib="$(find -L "$build" "$src" -type f \( -name 'libhoard.so' -o -name 'libhoard.so.*' -o -name 'libhoard.dylib' \) 2>/dev/null | sort | head -n 1)"
  if [ -n "$lib" ]; then
    run_logged cp "$lib" "$prefix/lib/" || {
      status_row "hoard" "failed" "$prefix" "$lib" "copy to install prefix failed; see $LOG"
      return 1
    }
    local installed
    installed="$(find_allocator_lib "$prefix" "libhoard")"
    status_row "hoard" "built" "$prefix" "$installed" "built from $HOARD_REPO"
    log "Hoard built: $installed"
    return 0
  fi

  status_row "hoard" "failed" "$prefix" "" "build finished but libhoard was not found; see $LOG"
  return 1
}

status_row "glibc" "system" "" "" "default allocator; no LD_PRELOAD"

log "Allocator setup log: $LOG"
install_jemalloc || true
install_mimalloc || true
install_hoard || true

printf '\nAllocator build status: %s\n' "$STATUS"
printf 'Detailed setup log: %s\n' "$LOG"
printf 'Next command: ./paper_hoard/run_allocator_scalability.sh\n'
