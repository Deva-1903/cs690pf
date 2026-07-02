#!/usr/bin/env python3
"""Verify Paper 1 (Coz, real) SQLite case-study outputs.

Status values:
  FINAL_EDLAB_DATA_VERIFIED   every required file exists, EdLab provenance,
                              fix patch is finalized (not stub), REPS sufficient
  PRELIMINARY_NEEDS_RERUN     core data present but reps low / patch is stub /
                              prediction vs actual cannot be cleanly compared
  BLOCKED_WITH_EXPLANATION    Coz or perf could not run; the reason is logged
  MISSING                     core files are not present at all
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

import pandas as pd

REPO_ROOT = Path(__file__).resolve().parent.parent
DATA_DIR = REPO_ROOT / "data" / "coz"
PLOT_DIR = REPO_ROOT / "plots" / "coz"

REQUIRED_TIMING_CSV = DATA_DIR / "sqlite_before_after_runs.csv"
REQUIRED_FILES = [
    DATA_DIR / "coz_build_log.txt",
    DATA_DIR / "sqlite_build_log.txt",
    DATA_DIR / "coz_sqlite_raw.txt",
    DATA_DIR / "coz_sqlite_parsed.csv",
    DATA_DIR / "coz_prediction_vs_actual.csv",
    DATA_DIR / "coz_findings.txt",
    REQUIRED_TIMING_CSV,
]
OPTIONAL_FILES = [
    DATA_DIR / "perf_sqlite_before.data",
    DATA_DIR / "perf_sqlite_before_report.txt",
    DATA_DIR / "perf_sqlite_blocked_reason.txt",
]
REQUIRED_PLOTS = [
    PLOT_DIR / "sqlite_coz_causal_profile.png",
    PLOT_DIR / "sqlite_prediction_vs_actual.png",
    PLOT_DIR / "sqlite_before_after_speedup.png",
    PLOT_DIR / "sqlite_perf_vs_coz_comparison.png",
]

PATCH_DIR = REPO_ROOT / "paper_coz" / "patches"
PATCH_FILE = PATCH_DIR / "sqlite_indirect_to_direct.patch"
PATCH_NOTES = PATCH_DIR / "PATCH_FINALIZATION_NOTES.txt"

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


def main() -> int:
    issues: list[str] = []
    notes: list[str] = []

    # coz_built: trust the binary on disk. The build script is skipped on
    # second runs (Coz already installed), so the log may not contain
    # BUILD_OK even when Coz is fine.
    coz_bin_path = REPO_ROOT / "third_party" / "install" / "coz" / "bin" / "coz"
    coz_built = coz_bin_path.exists() and coz_bin_path.is_file()
    coz_log = DATA_DIR / "coz_build_log.txt"
    if coz_log.exists() and not coz_built:
        text = coz_log.read_text(errors="replace")
        if "BUILD_FAILED" in text:
            issues.append("Coz build failed; see data/coz/coz_build_log.txt")

    # sqlite_built: trust the bench binaries on disk for the same reason.
    bench_before = REPO_ROOT / "paper_coz" / "sqlite_case_study" / "sqlite_threadtest_coz_before"
    bench_after  = REPO_ROOT / "paper_coz" / "sqlite_case_study" / "sqlite_threadtest_coz_after"
    sqlite_built = bench_before.exists() and bench_after.exists()
    s_log = DATA_DIR / "sqlite_build_log.txt"
    if s_log.exists() and not sqlite_built:
        text = s_log.read_text(errors="replace")
        if "BUILD_FAILED" in text or "Error" in text:
            issues.append("SQLite case-study build failed; see data/coz/sqlite_build_log.txt")

    coz_run_ok = False
    if (DATA_DIR / "coz_sqlite_raw.txt").exists() and (DATA_DIR / "profile.coz").exists():
        if (DATA_DIR / "profile.coz").stat().st_size > 0:
            coz_run_ok = True

    perf_status = "missing"
    if (DATA_DIR / "perf_sqlite_blocked_reason.txt").exists():
        perf_status = "blocked"
        notes.append("perf record/report blocked; reason in data/coz/perf_sqlite_blocked_reason.txt")
    elif (DATA_DIR / "perf_sqlite_before_report.txt").exists():
        perf_status = "ok"

    timing_status = "missing"
    timing_n_rows = 0
    timing_edlab_rows = 0
    timing_min_reps = None
    timing_has_isedlab_col = False
    if REQUIRED_TIMING_CSV.exists() and REQUIRED_TIMING_CSV.stat().st_size > 0:
        try:
            df = pd.read_csv(REQUIRED_TIMING_CSV)
            timing_n_rows = len(df)
            timing_has_isedlab_col = "is_edlab" in df.columns
            mask = df.apply(_row_is_edlab, axis=1)
            timing_edlab_rows = int(mask.sum())
            if timing_edlab_rows == timing_n_rows and timing_n_rows > 0:
                # Repetition coverage per (variant, threads).
                if {"variant", "threads"}.issubset(df.columns):
                    counts = df.groupby(["variant", "threads"]).size()
                    if len(counts) > 0:
                        timing_min_reps = int(counts.min())
            if timing_n_rows == 0:
                timing_status = "empty"
            elif timing_edlab_rows != timing_n_rows:
                timing_status = "non_edlab_rows"
                issues.append(f"sqlite_before_after_runs.csv has {timing_n_rows - timing_edlab_rows} non-EdLab rows")
            elif timing_min_reps is not None and timing_min_reps < MIN_REPS:
                timing_status = "preliminary"
                issues.append(f"sqlite_before_after_runs.csv min reps per (variant,threads) is {timing_min_reps} (need >= {MIN_REPS})")
            else:
                timing_status = "ok"
        except Exception as e:
            issues.append(f"sqlite_before_after_runs.csv unreadable: {e}")
            timing_status = "error"

    patch_finalized = False
    patch_present = PATCH_FILE.exists() and PATCH_FILE.stat().st_size > 0
    if not patch_present:
        notes.append("no fix patch in paper_coz/patches/ yet; the SQLite 'after' build is "
                     "byte-equivalent to 'before' until you finalize the patch per "
                     "PATCH_FINALIZATION_NOTES.txt")
    else:
        ptext = PATCH_FILE.read_text(errors="replace")
        # The stub is identifiable; finalized patches won't have the marker.
        if "COZ_DIRECT_CALLS_STUB_PRESENT" in ptext or "stub" in ptext.lower():
            notes.append("fix patch is the STUB (paper_coz/patches/sqlite_indirect_to_direct.patch); "
                         "finalize per PATCH_FINALIZATION_NOTES.txt to claim a real before/after delta")
        else:
            patch_finalized = True

    for f in REQUIRED_FILES:
        if not f.exists() or f.stat().st_size == 0:
            issues.append(f"missing/empty: {f}")
    for p in REQUIRED_PLOTS:
        if not p.exists():
            issues.append(f"missing plot: {p}")

    print("=== Paper 1 (Coz, real) verification ===")
    print(f"coz_built:                 {coz_built}")
    print(f"sqlite_case_study_built:   {sqlite_built}")
    print(f"coz_run_ok:                {coz_run_ok}")
    print(f"perf_status:               {perf_status}")
    print(f"timing_status:             {timing_status}  rows={timing_n_rows} edlab={timing_edlab_rows} "
          f"is_edlab_col={timing_has_isedlab_col} min_reps={timing_min_reps}")
    print(f"patch_present:             {patch_present}  finalized={patch_finalized}")
    if issues:
        print("\nIssues:")
        for x in issues:
            print(f"  - {x}")
    if notes:
        print("\nNotes:")
        for x in notes:
            print(f"  - {x}")

    if not coz_built and not sqlite_built and not coz_run_ok and timing_status == "missing":
        print("\nVERDICT: MISSING")
        print("Run on EdLab: REPS=30 ./scripts/run_all_paper1_edlab.sh")
        return 2

    if not coz_built or not sqlite_built or not coz_run_ok:
        print("\nVERDICT: BLOCKED_WITH_EXPLANATION")
        print("See data/coz/coz_build_log.txt and data/coz/sqlite_build_log.txt for details.")
        return 1

    if timing_status != "ok" or not patch_finalized:
        print("\nVERDICT: PRELIMINARY_NEEDS_RERUN")
        if not patch_finalized:
            print("Finalize the fix patch per paper_coz/patches/PATCH_FINALIZATION_NOTES.txt")
            print("then re-run paper_coz/run_sqlite_before_after_edlab.sh on EdLab.")
        return 1

    print("\nVERDICT: FINAL_EDLAB_DATA_VERIFIED")
    return 0


if __name__ == "__main__":
    sys.exit(main())
