#!/usr/bin/env bash
# Shared metadata helpers for Paper 2 (Hoard) run scripts.
# Source this file from each run script:
#   source "$SCRIPT_DIR/metadata.sh"

hoard_iso_date() {
    if date '+%Y-%m-%dT%H:%M:%S%z' >/dev/null 2>&1; then
        date '+%Y-%m-%dT%H:%M:%S%z'
    else
        date '+%Y-%m-%dT%H:%M:%S'
    fi
}

hoard_host() {
    if [ -n "${HOSTNAME:-}" ]; then
        printf '%s' "$HOSTNAME"
    else
        hostname 2>/dev/null || printf 'unknown'
    fi
}

hoard_cpu_model() {
    if command -v lscpu >/dev/null 2>&1; then
        lscpu 2>/dev/null | awk -F: '/^Model name/ {gsub(/^ +| +$/, "", $2); print $2; exit}'
        return
    fi
    if [ "$(uname -s)" = "Darwin" ]; then
        sysctl -n machdep.cpu.brand_string 2>/dev/null && return
    fi
    printf 'unknown'
}

hoard_compiler() {
    if command -v g++ >/dev/null 2>&1; then
        g++ --version 2>/dev/null | head -n1
        return
    fi
    if command -v clang++ >/dev/null 2>&1; then
        clang++ --version 2>/dev/null | head -n1
        return
    fi
    printf 'unknown'
}

hoard_default_threads_list() {
    local cores list out c
    cores="$(getconf _NPROCESSORS_ONLN 2>/dev/null || printf 4)"
    case "$cores" in
        ''|*[!0-9]*) cores=4 ;;
    esac
    list=(1 2 4 8 16 32)
    out=()
    for c in "${list[@]}"; do
        if [ "$c" -le "$cores" ]; then out+=("$c"); fi
    done
    if [ "${#out[@]}" -eq 0 ]; then out=(1); fi
    printf '%s' "${out[*]}"
}

hoard_csv_quote() {
    # Minimal CSV quoting: wrap in double quotes and escape internal quotes.
    local s="${1-}"
    s="${s//\"/\"\"}"
    printf '"%s"' "$s"
}

# Detect optional allocators by checking common library paths and env vars.
# Sets globals HOARD_ALLOC_NAMES and HOARD_ALLOC_LIBS (parallel arrays).
# Always includes "system" with empty preload.
hoard_discover_allocators() {
    HOARD_ALLOC_NAMES=("system")
    HOARD_ALLOC_LIBS=("")
    local root="${1:-$(pwd)}"
    local search

    _add_if_exists() {
        local name="$1" path="$2"
        if [ -n "$path" ] && [ -e "$path" ]; then
            HOARD_ALLOC_NAMES+=("$name")
            HOARD_ALLOC_LIBS+=("$path")
        fi
    }

    _find_lib() {
        local prefix="$1" pattern="$2"
        if [ -d "$prefix" ]; then
            find -L "$prefix" -type f \( -name "${pattern}.so" -o -name "${pattern}.so.*" -o -name "${pattern}.dylib" \) 2>/dev/null | sort | head -n 1
        fi
    }

    if [ -n "${JEMALLOC_LIB:-}" ]; then
        _add_if_exists "jemalloc" "$JEMALLOC_LIB"
    else
        _add_if_exists "jemalloc" "$(_find_lib "$root/third_party/install/jemalloc" libjemalloc)"
    fi

    if [ -n "${TCMALLOC_LIB:-}" ]; then
        _add_if_exists "tcmalloc" "$TCMALLOC_LIB"
    fi

    if [ -n "${MIMALLOC_LIB:-}" ]; then
        _add_if_exists "mimalloc" "$MIMALLOC_LIB"
    else
        _add_if_exists "mimalloc" "$(_find_lib "$root/third_party/install/mimalloc" libmimalloc)"
    fi

    if [ -n "${HOARD_LIB:-}" ]; then
        _add_if_exists "hoard" "$HOARD_LIB"
    else
        _add_if_exists "hoard" "$(_find_lib "$root/third_party/install/hoard" libhoard)"
    fi
}

# Pick a taskset prefix for the requested thread count if possible. Sets
# global HOARD_TASKSET_CMD (array) and HOARD_CPU_PIN (label). Honors
# HOARD_PIN_CORES=0 to disable pinning entirely.
hoard_taskset_for() {
    local threads="$1"
    HOARD_TASKSET_CMD=()
    HOARD_CPU_PIN="none"
    if [ "${HOARD_PIN_CORES:-1}" = "0" ]; then
        return 0
    fi
    if ! command -v taskset >/dev/null 2>&1; then
        HOARD_CPU_PIN="taskset_unavailable"
        return 0
    fi
    local last=$((threads - 1))
    local range="0"
    [ "$last" -gt 0 ] && range="0-$last"
    if taskset -c "$range" true >/dev/null 2>&1; then
        HOARD_TASKSET_CMD=(taskset -c "$range")
        HOARD_CPU_PIN="taskset:$range"
    else
        HOARD_TASKSET_CMD=()
        HOARD_CPU_PIN="taskset_failed:$range"
    fi
}

# Run an inner key=value-emitting binary with optional preload + taskset and
# extract a named field from its stdout. Usage:
#   hoard_run_extract "$CSV_OUT_VAR_NAME" "$preload" "${cmd[@]}" -- key1 key2 ...
# Writes the chosen kv pairs to stdout one per line, plus exit code.
# Run a benchmark binary with optional LD_PRELOAD and capture stdout/exit.
# Sets globals HOARD_RUN_OUTPUT and HOARD_RUN_EXIT.
hoard_run_with_preload() {
    # Disable errexit around the inner run so a failing benchmark (e.g.
    # libhoard.so refusing to load) gets logged via HOARD_RUN_EXIT instead of
    # silently killing the whole runner via `set -e`.
    local preload="$1"; shift
    local output exit_code
    set +e
    if [ -n "$preload" ]; then
        if [ "$(uname -s)" = "Darwin" ]; then
            output="$(env DYLD_INSERT_LIBRARIES="$preload" DYLD_FORCE_FLAT_NAMESPACE=1 "$@" 2>&1)"
        else
            output="$(env LD_PRELOAD="$preload" "$@" 2>&1)"
        fi
    else
        output="$("$@" 2>&1)"
    fi
    exit_code="$?"
    set -e
    HOARD_RUN_OUTPUT="$output"
    HOARD_RUN_EXIT="$exit_code"
}

# Extract the value of a "key=value" line from the captured run output.
hoard_extract_kv() {
    local key="$1"
    printf '%s\n' "$HOARD_RUN_OUTPUT" | awk -F= -v k="$key" '$1 == k {print $2; exit}'
}
