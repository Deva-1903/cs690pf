#!/usr/bin/env bash
# Shared EdLab-first guard. Source this from data-collection scripts.
#
# After sourcing:
#   $EDLAB_HOST                fully qualified or short hostname
#   $EDLAB_IS_EDLAB            "true" or "false"
#   $EDLAB_RUN_DATE            ISO 8601 timestamp captured at source time
#   $EDLAB_KERNEL              kernel string (uname -srv)
#   $EDLAB_CPU_MODEL           CPU brand string
#   $EDLAB_NUM_CPUS            online logical CPU count
#   $EDLAB_COMPILER_NAME       e.g. g++ or clang++
#   $EDLAB_COMPILER_VERSION    first --version line
#   $EDLAB_GIT_COMMIT          short HEAD or "unknown"
#
# Then call edlab_require_or_exit "<bench-label>" to enforce the policy.
# Override only with ALLOW_NON_EDLAB=1.

edlab__hostname() {
    if [ -n "${HOSTNAME:-}" ]; then
        printf '%s' "$HOSTNAME"
    else
        hostname 2>/dev/null || printf 'unknown'
    fi
}

edlab__detect_is_edlab() {
    # Always exits 0 regardless of detection result, so callers using
    # `set -e` aren't killed by a "false" answer. The boolean answer is
    # the value printed on stdout: "true" or "false".
    local h="${1:-}"
    case "$h" in
        elnux*|elnux*.cs.umass.edu|elnux*.umass.edu)
            echo "true" ;;
        *.cs.umass.edu)
            echo "true" ;;
        *)
            if [ "${EDLAB_FORCE:-0}" = "1" ]; then
                echo "true"
            else
                echo "false"
            fi
            ;;
    esac
    return 0
}

edlab__cpu_model() {
    if command -v lscpu >/dev/null 2>&1; then
        lscpu 2>/dev/null | awk -F: '/^Model name/ {gsub(/^ +| +$/, "", $2); print $2; exit}'
        return
    fi
    if [ "$(uname -s)" = "Darwin" ]; then
        sysctl -n machdep.cpu.brand_string 2>/dev/null && return
    fi
    if [ -r /proc/cpuinfo ]; then
        awk -F: '/model name/ {gsub(/^[ \t]+/, "", $2); print $2; exit}' /proc/cpuinfo
        return
    fi
    printf 'unknown'
}

edlab__num_cpus() {
    if command -v nproc >/dev/null 2>&1; then
        nproc 2>/dev/null && return 0
    fi
    if command -v getconf >/dev/null 2>&1; then
        getconf _NPROCESSORS_ONLN 2>/dev/null && return 0
    fi
    if [ "$(uname -s)" = "Darwin" ] && command -v sysctl >/dev/null 2>&1; then
        sysctl -n hw.ncpu 2>/dev/null && return 0
    fi
    printf '0'
}

edlab__compiler_name() {
    if command -v g++ >/dev/null 2>&1; then printf 'g++'; return; fi
    if command -v clang++ >/dev/null 2>&1; then printf 'clang++'; return; fi
    printf 'unknown'
}

edlab__compiler_version() {
    if command -v g++ >/dev/null 2>&1; then
        g++ --version 2>/dev/null | head -n1; return
    fi
    if command -v clang++ >/dev/null 2>&1; then
        clang++ --version 2>/dev/null | head -n1; return
    fi
    printf 'unknown'
}

edlab__git_commit() {
    local repo="${1:-}"
    if command -v git >/dev/null 2>&1 && [ -n "$repo" ] && git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        git -C "$repo" rev-parse --short HEAD 2>/dev/null || printf 'unknown'
    else
        printf 'unknown'
    fi
}

edlab__kernel() {
    uname -srv 2>/dev/null || printf 'unknown'
}

edlab__iso_date() {
    if date '+%Y-%m-%dT%H:%M:%S%z' >/dev/null 2>&1; then
        date '+%Y-%m-%dT%H:%M:%S%z'
    else
        date '+%Y-%m-%dT%H:%M:%S'
    fi
}

EDLAB_HOST="$(edlab__hostname)"
EDLAB_IS_EDLAB="$(edlab__detect_is_edlab "$EDLAB_HOST")"
EDLAB_RUN_DATE="$(edlab__iso_date)"
EDLAB_KERNEL="$(edlab__kernel)"
EDLAB_CPU_MODEL="$(edlab__cpu_model)"
EDLAB_NUM_CPUS="$(edlab__num_cpus)"
EDLAB_COMPILER_NAME="$(edlab__compiler_name)"
EDLAB_COMPILER_VERSION="$(edlab__compiler_version)"
EDLAB_GIT_COMMIT="$(edlab__git_commit "${EDLAB_REPO_ROOT:-${ROOT:-}}")"

# Cap THREADS_LIST to the number of online logical CPUs so we don't run
# 16-thread experiments on a 2-core EdLab session.
edlab_cap_threads_list() {
    local raw="$1"
    local cap="${EDLAB_NUM_CPUS:-0}"
    [ -z "$cap" ] && cap=0
    if [ "$cap" -le 0 ]; then
        printf '%s' "$raw"
        return 0
    fi
    local out=()
    local t
    for t in $raw; do
        if [ "$t" -le "$cap" ]; then
            out+=("$t")
        fi
    done
    if [ "${#out[@]}" -eq 0 ]; then
        out=("$cap")
    fi
    printf '%s' "${out[*]}"
}

edlab_require_or_exit() {
    local label="${1:-experiment}"
    if [ "$EDLAB_IS_EDLAB" = "true" ]; then
        return 0
    fi
    if [ "${ALLOW_NON_EDLAB:-0}" = "1" ]; then
        printf '[edlab-guard] WARNING: %s is running off EdLab (host=%s); ALLOW_NON_EDLAB=1 set. Output will be marked is_edlab=false and analyzers will treat it as PRELIMINARY.\n' "$label" "$EDLAB_HOST" >&2
        return 0
    fi
    cat >&2 <<EOF
[edlab-guard] BLOCKED: data-collection script "$label" refuses to run.
  host=$EDLAB_HOST
  is_edlab=$EDLAB_IS_EDLAB
  policy: final timing data must be collected on EdLab
  override (build/dev only): ALLOW_NON_EDLAB=1 ./<script.sh>

To collect real data, ssh into EdLab and run:
  ssh <netid>@elnux1.cs.umass.edu
  cd <repo>
  tmux new -s perf_repro
  ./<script.sh>
EOF
    exit 2
}

edlab_run_metadata_block() {
    cat <<EOF
host=$EDLAB_HOST
is_edlab=$EDLAB_IS_EDLAB
run_date=$EDLAB_RUN_DATE
kernel=$EDLAB_KERNEL
cpu_model=$EDLAB_CPU_MODEL
num_cpus=$EDLAB_NUM_CPUS
compiler=$EDLAB_COMPILER_NAME
compiler_version=$EDLAB_COMPILER_VERSION
git_commit=$EDLAB_GIT_COMMIT
EOF
}

# CSV-quote a single value: wrap in double-quotes, escape internal quotes.
edlab_csv_quote() {
    local s="${1-}"
    s="${s//\"/\"\"}"
    printf '"%s"' "$s"
}

# Append the EdLab metadata fields to the end of an already-built CSV row
# fragment. The first argument is the existing fragment (may end with a
# field but NOT a trailing comma); subsequent named env vars supply
# run_mode, pinning, cflags, and notes which are owned by the caller.
edlab_append_metadata_to_row() {
    local existing="$1" run_mode="$2" pinning="$3" cflags="$4" notes="$5"
    printf '%s,' "$existing"
    edlab_csv_quote "$EDLAB_HOST"; printf ','
    edlab_csv_quote "$EDLAB_IS_EDLAB"; printf ','
    edlab_csv_quote "$EDLAB_RUN_DATE"; printf ','
    edlab_csv_quote "$EDLAB_KERNEL"; printf ','
    edlab_csv_quote "$EDLAB_CPU_MODEL"; printf ','
    edlab_csv_quote "$EDLAB_NUM_CPUS"; printf ','
    edlab_csv_quote "$EDLAB_COMPILER_NAME"; printf ','
    edlab_csv_quote "$EDLAB_COMPILER_VERSION"; printf ','
    edlab_csv_quote "$cflags"; printf ','
    edlab_csv_quote "$EDLAB_GIT_COMMIT"; printf ','
    edlab_csv_quote "$run_mode"; printf ','
    edlab_csv_quote "$pinning"; printf ','
    edlab_csv_quote "$notes"; printf '\n'
}

# Standard suffix added to every CSV header.
EDLAB_CSV_HEADER_SUFFIX='host,is_edlab,run_date,kernel,cpu_model,num_cpus,compiler,compiler_version,cflags,git_commit,run_mode,pinning,notes'

# Pre-flight: warn if Python deps the analyzers need are missing. Returns 0
# either way (advisory, not blocking). Run this near the top of any driver
# that invokes pandas/matplotlib analyzers so the user sees the install hint
# before benchmarks burn through their tmux session.
edlab_check_python_deps() {
    if ! command -v python3 >/dev/null 2>&1; then
        printf '[edlab-guard] WARN: python3 not found in PATH.\n' >&2
        return 0
    fi
    local missing
    missing="$(python3 - <<'PY'
import importlib, sys
need = ("pandas", "matplotlib", "numpy")
miss = [m for m in need if importlib.util.find_spec(m) is None]
print(" ".join(miss))
PY
)"
    if [ -n "$missing" ]; then
        printf '[edlab-guard] WARN: missing Python modules: %s\n' "$missing" >&2
        printf '            Install with: pip3 install --user pandas matplotlib numpy\n' >&2
        printf '            (or: %s/scripts/install_python_deps.sh)\n' \
            "${EDLAB_REPO_ROOT:-${ROOT:-.}}" >&2
        printf '            Analyzers/verifiers will be skipped with a clear note,\n' >&2
        printf '            but raw CSVs are still produced.\n' >&2
        return 0
    fi
    return 0
}

# Pick a taskset prefix for the requested thread count. Sets
#   EDLAB_TASKSET_CMD (array)
#   EDLAB_PINNING (label, "none" if no pinning)
edlab_taskset_for() {
    local threads="$1"
    EDLAB_TASKSET_CMD=()
    EDLAB_PINNING="none"
    if [ "${EDLAB_PIN_CORES:-1}" = "0" ]; then
        return 0
    fi
    if ! command -v taskset >/dev/null 2>&1; then
        EDLAB_PINNING="taskset_unavailable"
        return 0
    fi
    local last=$((threads - 1))
    local range="0"
    [ "$last" -gt 0 ] && range="0-$last"
    if taskset -c "$range" true >/dev/null 2>&1; then
        EDLAB_TASKSET_CMD=(taskset -c "$range")
        EDLAB_PINNING="taskset:$range"
    else
        EDLAB_TASKSET_CMD=()
        EDLAB_PINNING="taskset_failed:$range"
    fi
}
