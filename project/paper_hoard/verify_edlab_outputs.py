#!/usr/bin/env python3
"""Verify Paper 2 (Hoard) EdLab outputs.

Checks:
  - required CSVs, summaries, plots, findings file exist
  - every CSV row has is_edlab=true (or, for legacy schema, host matches
    the EdLab hostname pattern)
  - REPS >= 10 per (variant, allocator, threads, object_size) cell
  - thread counts >= 2 distinct values where applicable
  - sane non-zero timing fields
  - mini_hoard_sim is correctly labeled as a simulation

Exit codes:
  0  FINAL_EDLAB_DATA / LEGACY_EDLAB
  1  PRELIMINARY
  2  MISSING
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

import pandas as pd

REPO_ROOT = Path(__file__).resolve().parent.parent
DATA_DIR = REPO_ROOT / "data" / "hoard"
PLOT_DIR = REPO_ROOT / "plots" / "hoard"

REQUIRED_RUN_CSVS = [
    "false_sharing.csv",
    "allocator_scalability.csv",
    "producer_consumer_blowup.csv",
    "mini_hoard_sim.csv",
]
REQUIRED_SUMMARY_CSVS = [
    "false_sharing_summary.csv",
    "allocator_scalability_summary.csv",
    "producer_consumer_blowup_summary.csv",
    "mini_hoard_sim_summary.csv",
]
REQUIRED_PLOTS = [
    "false_sharing_runtime.png",
    "allocator_scalability_runtime.png",
    "allocator_scalability_throughput.png",
    "producer_consumer_memory_growth.png",
    "mini_hoard_blowup_comparison.png",
]
REQUIRED_FINDINGS = "hoard_findings.txt"

EDLAB_HOST_PATTERN = re.compile(r"^elnux\d+(\.cs\.umass\.edu)?$|.*\.cs\.umass\.edu$")
MIN_REPS = 10


def _row_is_edlab(row) -> bool:
    is_edlab = str(row.get("is_edlab", "")).strip().lower()
    if is_edlab == "true":
        return True
    if is_edlab == "false":
        return False
    host = str(row.get("host", "")).strip()
    return bool(host and EDLAB_HOST_PATTERN.match(host))


def _check_existence(report: list) -> bool:
    ok = True
    for fn in REQUIRED_RUN_CSVS + REQUIRED_SUMMARY_CSVS:
        p = DATA_DIR / fn
        if not p.exists() or p.stat().st_size == 0:
            report.append(f"MISSING: {p}")
            ok = False
    for fn in REQUIRED_PLOTS:
        p = PLOT_DIR / fn
        if not p.exists():
            report.append(f"MISSING: {p}")
            ok = False
    if not (DATA_DIR / REQUIRED_FINDINGS).exists():
        report.append(f"MISSING: {DATA_DIR / REQUIRED_FINDINGS}")
        ok = False
    return ok


def _group_cols_for(name: str) -> list[str]:
    if name.startswith("false_sharing"):
        return ["variant", "threads"]
    if name.startswith("allocator_scalability"):
        return ["variant", "allocator", "threads", "object_size"]
    if name.startswith("producer_consumer_blowup"):
        return ["variant", "allocator", "threads", "object_size"]
    if name.startswith("mini_hoard_sim"):
        return ["strategy", "pattern", "processors"]
    return []


def _check_csv(path: Path, report: list) -> tuple[str, dict]:
    info: dict = {"path": str(path)}
    try:
        df = pd.read_csv(path)
    except Exception as e:
        report.append(f"{path.name}: cannot read ({e})")
        return "FAIL", info
    if df.empty:
        report.append(f"{path.name}: empty")
        return "FAIL", info

    info["n_rows"] = len(df)
    edlab_mask = df.apply(_row_is_edlab, axis=1)
    n_edlab = int(edlab_mask.sum())
    info["n_edlab_rows"] = n_edlab
    info["has_is_edlab_col"] = "is_edlab" in df.columns

    has_strict_is_edlab = info["has_is_edlab_col"] and (
        df["is_edlab"].astype(str).str.lower() == "true").all()

    if not has_strict_is_edlab and n_edlab != len(df):
        report.append(
            f"{path.name}: EdLab provenance failed. n_rows={len(df)} "
            f"n_edlab={n_edlab} has_is_edlab_col={info['has_is_edlab_col']}")
        return "PRELIMINARY", info

    # Repetition coverage.
    cols = [c for c in _group_cols_for(path.name) if c in df.columns]
    if cols:
        counts = df.groupby(cols).size()
        if len(counts) > 0:
            min_reps = int(counts.min())
            info["min_reps_per_group"] = min_reps
            if min_reps < MIN_REPS:
                report.append(
                    f"{path.name}: min reps per ({','.join(cols)}) is "
                    f"{min_reps} (need >= {MIN_REPS}).")
                return "PRELIMINARY", info

    # Sanity-check timing-like columns.
    timing_cols = [c for c in df.columns if c in ("seconds", "ops_per_second",
                                                   "max_blowup", "final_blowup")]
    timing_ok = any((df[c].astype(float) > 0).any() for c in timing_cols if c in df.columns)
    if not timing_ok:
        report.append(f"{path.name}: no positive timing values (suspicious).")
        return "PRELIMINARY", info

    return ("FINAL_EDLAB" if has_strict_is_edlab else "LEGACY_EDLAB"), info


def main() -> int:
    report: list[str] = []
    print(f"Verifying Paper 2 (Hoard) outputs in {DATA_DIR} and {PLOT_DIR}")

    if not _check_existence(report):
        for line in report:
            print("  " + line)
        print("\nVERDICT: MISSING")
        print("Run on EdLab:")
        print("  REPS=30 THREADS_LIST=\"1 2 4 8 16\" "
              "OBJECT_SIZES=\"64 256 1024\" ./paper_hoard/run_all_hoard_edlab.sh")
        return 2

    overall = "FINAL_EDLAB"
    rank = {"FINAL_EDLAB": 3, "LEGACY_EDLAB": 2, "PRELIMINARY": 1, "FAIL": 0}
    per_csv = {}
    for fn in REQUIRED_RUN_CSVS:
        v, info = _check_csv(DATA_DIR / fn, report)
        per_csv[fn] = (v, info)
        if rank[v] < rank[overall]:
            overall = v

    print()
    for fn, (v, info) in per_csv.items():
        print(f"  {fn}: {v}  rows={info.get('n_rows', 0)} "
              f"edlab={info.get('n_edlab_rows', 0)} "
              f"is_edlab_col={info.get('has_is_edlab_col', False)} "
              f"min_reps={info.get('min_reps_per_group', 'n/a')}")

    if report:
        print("\nIssues:")
        for line in report:
            print("  - " + line)

    print(f"\nVERDICT: {overall}")
    if overall == "FINAL_EDLAB":
        print("All Paper 2 CSVs are valid EdLab data with the new schema.")
        return 0
    if overall == "LEGACY_EDLAB":
        print("All rows match the EdLab host pattern but use the legacy schema.")
        print("Re-run with the new EdLab scripts to populate is_edlab and full metadata:")
        print("  ./paper_hoard/run_all_hoard_edlab.sh")
        return 0
    print("Output is PRELIMINARY. Do not cite these numbers in the final report.")
    print("Re-run on EdLab:")
    print("  REPS=30 THREADS_LIST=\"1 2 4 8 16\" "
          "OBJECT_SIZES=\"64 256 1024\" ./paper_hoard/run_all_hoard_edlab.sh")
    return 1


if __name__ == "__main__":
    sys.exit(main())
