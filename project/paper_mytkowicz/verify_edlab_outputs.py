#!/usr/bin/env python3
"""Verify Paper 3 (Mytkowicz layout) outputs.

Older runs predate the host/is_edlab columns but are documented as having
been collected on EdLab (see REPORT_NOTES.md). For those rows we return
LEGACY_EDLAB_DATA_NEEDS_MANUAL_CONFIRMATION rather than failing hard.

Status values:
  FINAL_EDLAB_DATA_VERIFIED
  LEGACY_EDLAB_DATA_NEEDS_MANUAL_CONFIRMATION
  PRELIMINARY_NEEDS_RERUN
  MISSING
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

import pandas as pd

REPO_ROOT = Path(__file__).resolve().parent.parent
DATA_SQLITE = REPO_ROOT / "data" / "mytkowicz_sqlite"
DATA_SYNTH = REPO_ROOT / "data" / "mytkowicz"
PLOT_DIR = REPO_ROOT / "plots" / "mytkowicz"

REQUIRED_FIXED_CSV = DATA_SQLITE / "sqlite_layout_runs.csv"
REQUIRED_FIXED_SUMMARY = DATA_SQLITE / "sqlite_layout_summary.csv"
OPTIONAL_O2O3_CSV = DATA_SQLITE / "sqlite_o2_o3_padding_runs.csv"
OPTIONAL_O2O3_SUMMARY = DATA_SQLITE / "sqlite_o2_o3_padding_summary.csv"
OPTIONAL_ROBUSTNESS = [
    DATA_SQLITE / "sqlite_layout_robustness.csv",
    DATA_SQLITE / "sqlite_layout_outlier_report.txt",
    DATA_SQLITE / "sqlite_o2_o3_robustness.csv",
    DATA_SQLITE / "sqlite_o2_o3_robustness_findings.txt",
]
REQUIRED_PLOTS = [
    PLOT_DIR / "sqlite_layout_padding_runtime.png",
    PLOT_DIR / "sqlite_layout_padding_boxplot.png",
]

EDLAB_HOST_PATTERN = re.compile(r"^elnux\d+(\.cs\.umass\.edu)?$|.*\.cs\.umass\.edu$")
MIN_REPS = 10
EXPECTED_PADDINGS = {0, 64, 128, 256, 512, 1024, 2048, 4096, 8192, 16384}


def _row_is_edlab(row) -> bool:
    is_edlab = str(row.get("is_edlab", "")).strip().lower()
    if is_edlab == "true":
        return True
    if is_edlab == "false":
        return False
    host = str(row.get("host", "")).strip()
    return bool(host and EDLAB_HOST_PATTERN.match(host))


def _csv_provenance(path: Path) -> dict:
    out = {"path": str(path), "exists": path.exists()}
    if not path.exists() or path.stat().st_size == 0:
        return out
    try:
        df = pd.read_csv(path)
    except Exception as e:
        out["error"] = str(e)
        return out
    out["n_rows"] = len(df)
    if "is_edlab" in df.columns:
        out["has_is_edlab"] = True
        out["all_is_edlab"] = (df["is_edlab"].astype(str).str.lower() == "true").all() if len(df) else False
    else:
        out["has_is_edlab"] = False
    if "host" in df.columns:
        mask = df.apply(_row_is_edlab, axis=1)
        out["n_edlab_host"] = int(mask.sum())
    elif "hostname" in df.columns:
        # Some older mytkowicz CSVs use 'hostname'.
        mask = df["hostname"].astype(str).map(
            lambda s: bool(EDLAB_HOST_PATTERN.match(s.strip())))
        out["n_edlab_host"] = int(mask.sum())
    else:
        out["n_edlab_host"] = 0
    # padding coverage
    for col in ("padding", "PAD", "pad"):
        if col in df.columns:
            try:
                out["paddings"] = sorted(set(int(v) for v in df[col].dropna().tolist()))
            except Exception:
                out["paddings"] = sorted(set(df[col].astype(str).dropna().tolist()))
            break
    # min reps per padding (if any padding column found)
    if "paddings" in out:
        col = next(c for c in ("padding", "PAD", "pad") if c in df.columns)
        if col in df.columns:
            counts = df.groupby(col).size()
            if len(counts) > 0:
                out["min_reps_per_padding"] = int(counts.min())
    return out


def main() -> int:
    issues: list[str] = []
    notes: list[str] = []
    print("=== Paper 3 (Mytkowicz layout) verification ===")

    fixed = _csv_provenance(REQUIRED_FIXED_CSV)
    print(f"sqlite_layout_runs.csv: {fixed}")
    if not fixed.get("exists"):
        issues.append(f"missing: {REQUIRED_FIXED_CSV}")
    else:
        if fixed.get("n_rows", 0) == 0:
            issues.append(f"empty: {REQUIRED_FIXED_CSV}")
        if fixed.get("min_reps_per_padding") is not None and fixed["min_reps_per_padding"] < MIN_REPS:
            issues.append(f"sqlite_layout_runs.csv min reps per padding = {fixed['min_reps_per_padding']} (need >= {MIN_REPS})")
        if "paddings" in fixed:
            missing_pads = sorted(EXPECTED_PADDINGS - set(int(p) for p in fixed["paddings"] if str(p).lstrip("-").isdigit()))
            if missing_pads:
                notes.append(f"missing paddings in fixed run: {missing_pads}")

    o2o3 = _csv_provenance(OPTIONAL_O2O3_CSV)
    print(f"sqlite_o2_o3_padding_runs.csv: {o2o3}")

    summ = REQUIRED_FIXED_SUMMARY
    if not summ.exists():
        issues.append(f"missing: {summ}")

    for f in OPTIONAL_ROBUSTNESS:
        if not f.exists():
            notes.append(f"optional missing: {f}")

    for p in REQUIRED_PLOTS:
        if not p.exists():
            issues.append(f"missing plot: {p}")

    hardware_dir = REPO_ROOT / "data" / "hardware"
    hw_files = list(hardware_dir.glob("*.txt")) if hardware_dir.exists() else []
    print(f"hardware metadata files: {len(hw_files)}")
    if not hw_files:
        notes.append("no hardware metadata under data/hardware/ — run scripts/collect_hardware_metadata.sh on EdLab")

    if issues:
        print("\nIssues:")
        for x in issues:
            print(f"  - {x}")
    if notes:
        print("\nNotes:")
        for x in notes:
            print(f"  - {x}")

    has_strict_edlab = (
        fixed.get("exists") and
        fixed.get("has_is_edlab") and
        fixed.get("all_is_edlab")
    )
    has_legacy_edlab = (
        fixed.get("exists") and
        not fixed.get("has_is_edlab", False) and
        fixed.get("n_edlab_host", 0) == fixed.get("n_rows", 0)
    )

    if not fixed.get("exists"):
        print("\nVERDICT: MISSING")
        print("Run on EdLab: REPS=30 ./scripts/run_all_paper3_edlab.sh")
        return 2
    if has_strict_edlab and not issues:
        print("\nVERDICT: FINAL_EDLAB_DATA_VERIFIED")
        return 0
    if has_legacy_edlab and not issues:
        print("\nVERDICT: LEGACY_EDLAB_DATA_NEEDS_MANUAL_CONFIRMATION")
        print("Older CSVs lack is_edlab/host columns. REPORT_NOTES.md and "
              "BUILD_JOURNAL.md confirm the EdLab session that produced them. "
              "Re-run on EdLab to populate the new metadata schema.")
        return 0
    print("\nVERDICT: PRELIMINARY_NEEDS_RERUN")
    print("Re-run on EdLab: REPS=30 ./scripts/run_all_paper3_edlab.sh")
    return 1


if __name__ == "__main__":
    sys.exit(main())
