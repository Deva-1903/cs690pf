#!/usr/bin/env bash
# Dump full hardware metadata for an EdLab session into data/hardware/.
# Run this once at the start of every EdLab benchmarking session before
# kicking off ./paper_*/run_all_*_edlab.sh.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

OUT_DIR="$ROOT/data/hardware"
mkdir -p "$OUT_DIR"

HOST="$(hostname 2>/dev/null || echo unknown)"
DATE="$(date '+%Y%m%dT%H%M%S')"
OUT="$OUT_DIR/hardware_${HOST}_${DATE}.txt"

{
    printf '=== hardware metadata ===\n'
    printf 'collected_at: %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z' 2>/dev/null || date)"
    printf 'host: %s\n' "$HOST"
    printf 'pwd: %s\n' "$(pwd)"
    printf '\n--- uname -a ---\n'
    uname -a 2>/dev/null || echo "uname unavailable"

    printf '\n--- lscpu ---\n'
    lscpu 2>/dev/null || echo "lscpu unavailable"

    printf '\n--- nproc ---\n'
    if command -v nproc >/dev/null 2>&1; then
        nproc 2>/dev/null
    else
        echo "nproc unavailable"
    fi

    printf '\n--- numactl --hardware ---\n'
    if command -v numactl >/dev/null 2>&1; then
        numactl --hardware 2>/dev/null || echo "numactl --hardware failed"
    else
        echo "numactl unavailable"
    fi

    printf '\n--- free -h ---\n'
    if command -v free >/dev/null 2>&1; then
        free -h 2>/dev/null || echo "free failed"
    else
        echo "free unavailable"
    fi

    printf '\n--- gcc --version ---\n'
    if command -v gcc >/dev/null 2>&1; then gcc --version 2>/dev/null; else echo "gcc unavailable"; fi

    printf '\n--- g++ --version ---\n'
    if command -v g++ >/dev/null 2>&1; then g++ --version 2>/dev/null; else echo "g++ unavailable"; fi

    printf '\n--- clang --version ---\n'
    if command -v clang >/dev/null 2>&1; then clang --version 2>/dev/null; else echo "clang unavailable"; fi

    printf '\n--- python3 --version ---\n'
    if command -v python3 >/dev/null 2>&1; then python3 --version 2>/dev/null; else echo "python3 unavailable"; fi

    printf '\n--- ulimit -a ---\n'
    ulimit -a 2>/dev/null || echo "ulimit unavailable"

    printf '\n--- /proc/cpuinfo (first 40 lines) ---\n'
    if [ -r /proc/cpuinfo ]; then
        head -n 40 /proc/cpuinfo
    else
        echo "/proc/cpuinfo unavailable"
    fi

    printf '\n--- /proc/meminfo (first 10 lines) ---\n'
    if [ -r /proc/meminfo ]; then
        head -n 10 /proc/meminfo
    else
        echo "/proc/meminfo unavailable"
    fi

    printf '\n--- git commit ---\n'
    if command -v git >/dev/null 2>&1 && git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        printf 'commit=%s\n' "$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)"
        printf 'short_commit=%s\n' "$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null)"
        printf 'branch=%s\n' "$(git -C "$ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null)"
        printf 'status_short:\n'
        git -C "$ROOT" status --short 2>/dev/null
    else
        echo "git unavailable"
    fi
} > "$OUT"

printf 'Hardware metadata written to: %s\n' "$OUT"
