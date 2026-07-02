#!/usr/bin/env bash
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/setup_paths.sh"

ROOT="$PERF_REPRO_ROOT"
OUT_DIR="$ROOT/data/hardware"
mkdir -p "$OUT_DIR"

HOST="$(hostname 2>/dev/null || printf unknown)"
STAMP="$(date '+%Y%m%d_%H%M%S')"
OUT_CSV="$OUT_DIR/tool_check_${HOST}_${STAMP}.csv"

print_run_metadata "tool check" "$@"

printf 'tool,status,path,version\n' > "$OUT_CSV"
printf '%-12s %-10s %-45s %s\n' "tool" "status" "path" "version"
printf '%-12s %-10s %-45s %s\n' "----" "------" "----" "-------"

check_one() {
  local tool="$1"
  local lookup="$tool"
  if [ "$tool" = "pip" ] && ! command -v pip >/dev/null 2>&1 && command -v pip3 >/dev/null 2>&1; then
    lookup="pip3"
  fi

  local path=""
  local status="missing"
  local version="not found"
  if command -v "$lookup" >/dev/null 2>&1; then
    path="$(command -v "$lookup")"
    status="found"
    case "$tool" in
      gcc|clang|make|cmake|git|python3|pip|valgrind|numactl|hyperfine)
        version="$("$lookup" --version 2>&1 | head -n 1)"
        ;;
      perf)
        version="$("$lookup" --version 2>&1 | head -n 1)"
        ;;
      lscpu)
        version="$("$lookup" --version 2>&1 | head -n 1)"
        ;;
      taskset|setarch)
        version="$("$lookup" --help 2>&1 | head -n 1)"
        ;;
      *)
        version="found"
        ;;
    esac
  fi

  printf '%-12s %-10s %-45s %s\n' "$tool" "$status" "$path" "$version"
  {
    csv_escape "$tool"
    printf ','
    csv_escape "$status"
    printf ','
    csv_escape "$path"
    printf ','
    csv_escape "$version"
    printf '\n'
  } >> "$OUT_CSV"
}

for tool in gcc clang make cmake git python3 pip perf valgrind numactl lscpu taskset setarch hyperfine; do
  check_one "$tool"
done

printf '\nSaved tool check CSV: %s\n' "$OUT_CSV"
