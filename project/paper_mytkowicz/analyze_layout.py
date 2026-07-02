#!/usr/bin/env python3
"""Analyze Mytkowicz layout-padding timing data with stdlib fallbacks."""

from __future__ import annotations

import csv
import datetime as dt
import math
import os
import platform
import shutil
import statistics
import subprocess
import sys
from collections import defaultdict
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "data" / "mytkowicz"
PLOTS = ROOT / "plots" / "mytkowicz"
RUNS_CSV = DATA / "layout_runs.csv"
SUMMARY_CSV = DATA / "layout_summary.csv"
FINDINGS = DATA / "layout_findings.txt"
NOTES = DATA / "layout_analysis_notes.md"
PLOT = PLOTS / "layout_padding_runtime.png"


def git_commit() -> str:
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


def cpu_model() -> str:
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
    compiler = "not used"
    for cc in ("gcc", "clang"):
        path = shutil.which(cc)
        if path:
            try:
                compiler = subprocess.check_output(
                    [path, "--version"], text=True, stderr=subprocess.STDOUT
                ).splitlines()[0]
                break
            except Exception:
                compiler = path
                break
    print("=== mytkowicz layout analysis metadata ===")
    print(f"hostname: {platform.node() or 'unknown'}")
    print(f"date: {dt.datetime.now().astimezone().isoformat()}")
    print(f"git_commit: {git_commit()}")
    print(f"cpu_model: {cpu_model()}")
    print(f"core_count: {os.cpu_count() or 'unknown'}")
    print(f"kernel: {platform.platform()}")
    print(f"compiler: {compiler}")
    print(f"command_line: {' '.join(sys.argv)}")
    print(f"repo_root: {ROOT}")
    print()


def read_runs() -> dict[int, list[dict[str, str]]]:
    groups: dict[int, list[dict[str, str]]] = defaultdict(list)
    if not RUNS_CSV.exists():
        raise FileNotFoundError(f"missing timing CSV: {RUNS_CSV}")
    with RUNS_CSV.open(newline="") as f:
        reader = csv.DictReader(f)
        for row in reader:
            try:
                padding = int(row["padding_bytes"])
                elapsed = float(row["elapsed_seconds"])
                exit_code = int(row.get("exit_code", "0"))
            except (KeyError, TypeError, ValueError):
                continue
            if exit_code != 0 or not math.isfinite(elapsed) or elapsed <= 0:
                continue
            row["_elapsed_float"] = elapsed
            groups[padding].append(row)
    return groups


def summarize(groups: dict[int, list[dict[str, str]]]) -> list[dict[str, float | int | str]]:
    summaries: list[dict[str, float | int | str]] = []
    baseline_mean = None
    if 0 in groups and groups[0]:
        baseline_mean = statistics.mean(float(r["_elapsed_float"]) for r in groups[0])

    for padding in sorted(groups):
        values = [float(r["_elapsed_float"]) for r in groups[padding]]
        n = len(values)
        mean = statistics.mean(values)
        median = statistics.median(values)
        std = statistics.stdev(values) if n > 1 else 0.0
        stderr = std / math.sqrt(n) if n else float("nan")
        ci95 = 1.96 * stderr if n else float("nan")
        min_v = min(values)
        max_v = max(values)
        pct_vs_baseline = ""
        speedup_vs_baseline = ""
        if baseline_mean and mean > 0:
            pct_vs_baseline = 100.0 * (mean - baseline_mean) / baseline_mean
            speedup_vs_baseline = baseline_mean / mean
        summaries.append(
            {
                "padding_bytes": padding,
                "n": n,
                "mean_seconds": mean,
                "median_seconds": median,
                "std_seconds": std,
                "stderr_seconds": stderr,
                "ci95_seconds": ci95,
                "min_seconds": min_v,
                "max_seconds": max_v,
                "pct_runtime_change_vs_padding_0": pct_vs_baseline,
                "speedup_vs_padding_0": speedup_vs_baseline,
            }
        )
    return summaries


def write_summary(rows: list[dict[str, float | int | str]]) -> None:
    DATA.mkdir(parents=True, exist_ok=True)
    fieldnames = [
        "padding_bytes",
        "n",
        "mean_seconds",
        "median_seconds",
        "std_seconds",
        "stderr_seconds",
        "ci95_seconds",
        "min_seconds",
        "max_seconds",
        "pct_runtime_change_vs_padding_0",
        "speedup_vs_padding_0",
    ]
    with SUMMARY_CSV.open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=fieldnames)
        writer.writeheader()
        for row in rows:
            writer.writerow(row)


def write_plot(rows: list[dict[str, float | int | str]]) -> str:
    PLOTS.mkdir(parents=True, exist_ok=True)
    try:
        import matplotlib

        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
    except Exception as exc:
        fallback = PLOTS / "layout_padding_runtime_plot_unavailable.txt"
        fallback.write_text(
            f"matplotlib unavailable, could not generate PNG plot.\nError: {exc}\n",
            encoding="utf-8",
        )
        return str(fallback)

    xs = [int(r["padding_bytes"]) for r in rows]
    means = [float(r["mean_seconds"]) for r in rows]
    cis = [float(r["ci95_seconds"]) for r in rows]

    fig, ax = plt.subplots(figsize=(9, 5))
    ax.errorbar(xs, means, yerr=cis, marker="o", linewidth=1.8, capsize=4)
    ax.set_xscale("symlog", linthresh=64)
    ax.set_xlabel("PAD environment bytes")
    ax.set_ylabel("Mean runtime (seconds)")
    ax.set_title("Layout sensitivity from environment padding")
    ax.grid(True, which="both", alpha=0.25)
    fig.tight_layout()
    fig.savefig(PLOT, dpi=160)
    plt.close(fig)
    return str(PLOT)


def write_findings(rows: list[dict[str, float | int | str]], plot_path: str) -> None:
    if not rows:
        FINDINGS.write_text("No successful timing rows were available.\n", encoding="utf-8")
        return

    best = min(rows, key=lambda r: float(r["mean_seconds"]))
    worst = max(rows, key=lambda r: float(r["mean_seconds"]))
    best_mean = float(best["mean_seconds"])
    worst_mean = float(worst["mean_seconds"])
    pct = 100.0 * (worst_mean - best_mean) / best_mean if best_mean > 0 else float("nan")

    aslr_modes = set()
    cpu_modes = set()
    hostnames = set()
    with RUNS_CSV.open(newline="") as f:
        reader = csv.DictReader(f)
        for row in reader:
            if row.get("exit_code") == "0" and row.get("elapsed_seconds"):
                aslr_modes.add(row.get("aslr_mode", "unknown"))
                cpu_modes.add(row.get("cpu_pin", "unknown"))
                hostnames.add(row.get("hostname", "unknown"))

    text = [
        "Mytkowicz layout-padding analysis",
        f"Generated: {dt.datetime.now().astimezone().isoformat()}",
        f"Input CSV: {RUNS_CSV}",
        f"Summary CSV: {SUMMARY_CSV}",
        f"Plot: {plot_path}",
        "",
        f"Best padding: {best['padding_bytes']} bytes, mean {best_mean:.9f}s, n={best['n']}",
        f"Worst padding: {worst['padding_bytes']} bytes, mean {worst_mean:.9f}s, n={worst['n']}",
        f"Worst-vs-best runtime difference: {pct:.2f}%",
        f"ASLR modes observed: {', '.join(sorted(aslr_modes)) or 'unknown'}",
        f"CPU pin modes observed: {', '.join(sorted(cpu_modes)) or 'unknown'}",
        f"Hostnames observed: {', '.join(sorted(hostnames)) or 'unknown'}",
    ]
    FINDINGS.write_text("\n".join(text) + "\n", encoding="utf-8")

    notes = [
        "# Generated Mytkowicz Analysis Notes",
        "",
        f"- Best padding was `{best['padding_bytes']}` bytes with mean `{best_mean:.9f}` seconds.",
        f"- Worst padding was `{worst['padding_bytes']}` bytes with mean `{worst_mean:.9f}` seconds.",
        f"- Worst-vs-best effect size was `{pct:.2f}%` using all successful rows in `{RUNS_CSV}`.",
        f"- ASLR modes observed: `{', '.join(sorted(aslr_modes)) or 'unknown'}`.",
        f"- CPU pin modes observed: `{', '.join(sorted(cpu_modes)) or 'unknown'}`.",
        "- Treat this as reportable only for the machine listed in the CSV; rerun on EdLab before final claims.",
    ]
    NOTES.write_text("\n".join(notes) + "\n", encoding="utf-8")


def main() -> int:
    print_metadata()
    try:
        groups = read_runs()
    except FileNotFoundError as exc:
        print(exc)
        print("Next command: ./paper_mytkowicz/run_layout_padding.sh")
        return 1

    rows = summarize(groups)
    if not rows:
        print("No successful rows found in timing CSV.")
        return 1

    write_summary(rows)
    plot_path = write_plot(rows)
    write_findings(rows, plot_path)

    best = min(rows, key=lambda r: float(r["mean_seconds"]))
    worst = max(rows, key=lambda r: float(r["mean_seconds"]))
    pct = 100.0 * (
        float(worst["mean_seconds"]) - float(best["mean_seconds"])
    ) / float(best["mean_seconds"])
    print(f"Summary CSV: {SUMMARY_CSV}")
    print(f"Plot/output: {plot_path}")
    print(f"Findings: {FINDINGS}")
    print(
        f"Best padding {best['padding_bytes']} vs worst padding {worst['padding_bytes']}: {pct:.2f}% runtime difference"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
