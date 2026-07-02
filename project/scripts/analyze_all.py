#!/usr/bin/env python3
"""Run all available analyses without assuming pandas is installed."""

from __future__ import annotations

import datetime as _dt
import os
import platform
import shutil
import subprocess
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def _git_commit() -> str:
    git = shutil.which("git")
    if not git:
        return "unknown"
    try:
        return subprocess.check_output(
            [git, "-C", str(ROOT), "rev-parse", "--short", "HEAD"],
            text=True,
            stderr=subprocess.DEVNULL,
        ).strip()
    except Exception:
        return "unknown"


def _cpu_model() -> str:
    lscpu = shutil.which("lscpu")
    if lscpu:
        try:
            out = subprocess.check_output([lscpu], text=True, stderr=subprocess.DEVNULL)
            for line in out.splitlines():
                if line.startswith("Model name:"):
                    return line.split(":", 1)[1].strip()
        except Exception:
            pass
    if platform.system() == "Darwin":
        try:
            return subprocess.check_output(
                ["sysctl", "-n", "machdep.cpu.brand_string"],
                text=True,
                stderr=subprocess.DEVNULL,
            ).strip()
        except Exception:
            pass
    return platform.processor() or "unknown"


def print_metadata() -> None:
    print("=== analysis runner metadata ===")
    print(f"hostname: {platform.node() or 'unknown'}")
    print(f"date: {_dt.datetime.now().astimezone().isoformat()}")
    print(f"git_commit: {_git_commit()}")
    print(f"cpu_model: {_cpu_model()}")
    print(f"core_count: {os.cpu_count() or 'unknown'}")
    print(f"kernel: {platform.platform()}")
    print(f"compiler: not used")
    print(f"command_line: {' '.join(sys.argv)}")
    print(f"repo_root: {ROOT}")
    print()


def run(script: Path) -> int:
    if not script.exists():
        print(f"Skipping missing analysis: {script}")
        return 0
    print(f"Running analysis: {script}")
    return subprocess.call([str(script)], cwd=str(ROOT))


def has_data_rows(path: Path) -> bool:
    if not path.exists():
        return False
    try:
        with path.open() as f:
            next(f, None)
            return next(f, None) is not None
    except OSError:
        return False


def main() -> int:
    print_metadata()
    status = 0
    status |= run(ROOT / "paper_mytkowicz" / "analyze_layout.py")
    sqlite_csv = ROOT / "data" / "mytkowicz_sqlite" / "sqlite_layout_runs.csv"
    if has_data_rows(sqlite_csv):
        status |= run(ROOT / "paper_mytkowicz" / "analyze_sqlite_layout.py")
    else:
        print("Skipping SQLite Mytkowicz analysis until data/mytkowicz_sqlite/sqlite_layout_runs.csv has timing rows.")
    sqlite_o2_o3_csv = ROOT / "data" / "mytkowicz_sqlite" / "sqlite_o2_o3_padding_runs.csv"
    if has_data_rows(sqlite_o2_o3_csv):
        status |= run(ROOT / "paper_mytkowicz" / "analyze_sqlite_o2_o3.py")
    else:
        print("Skipping SQLite O2/O3 analysis until data/mytkowicz_sqlite/sqlite_o2_o3_padding_runs.csv has timing rows.")
    status |= run(ROOT / "paper_hoard" / "analyze_hoard.py")
    print("Coz analysis is intentionally deferred until Phase 3 data exists.")
    return status


if __name__ == "__main__":
    raise SystemExit(main())
