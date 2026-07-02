#!/usr/bin/env python3
"""Analyze the fixed-flags SQLite Mytkowicz layout experiment.

Adds robustness diagnostics on top of the standard mean-based summary:
  - per-padding median, IQR, p25/p75, trimmed mean, 1.5*IQR outlier count
  - mean-based vs median-based best/worst comparison
  - warning when the mean-based effect appears outlier-driven
  - boxplot across paddings
"""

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
DATA = ROOT / "data" / "mytkowicz_sqlite"
PLOTS = ROOT / "plots" / "mytkowicz"
RUNS_CSV = DATA / "sqlite_layout_runs.csv"
SUMMARY_CSV = DATA / "sqlite_layout_summary.csv"
ROBUSTNESS_CSV = DATA / "sqlite_layout_robustness.csv"
OUTLIER_REPORT = DATA / "sqlite_layout_outlier_report.txt"
FINDINGS = DATA / "sqlite_layout_findings.txt"
PLOT = PLOTS / "sqlite_layout_padding_runtime.png"
BOXPLOT = PLOTS / "sqlite_layout_padding_boxplot.png"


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


def compiler_version() -> str:
    for cc in ("gcc", "clang"):
        path = shutil.which(cc)
        if path:
            try:
                return subprocess.check_output(
                    [path, "--version"], text=True, stderr=subprocess.STDOUT
                ).splitlines()[0]
            except Exception:
                return path
    return "unknown"


def print_metadata() -> None:
    print("=== sqlite fixed-flags layout analysis metadata ===")
    print(f"hostname: {platform.node() or 'unknown'}")
    print(f"date: {dt.datetime.now().astimezone().isoformat()}")
    print(f"git_commit: {git_commit()}")
    print(f"cpu_model: {cpu_model()}")
    print(f"core_count: {os.cpu_count() or 'unknown'}")
    print(f"kernel: {platform.platform()}")
    print(f"compiler: {compiler_version()}")
    print(f"command_line: {' '.join(sys.argv)}")
    print(f"repo_root: {ROOT}")
    print()


def read_runs() -> dict[int, list[dict[str, str]]]:
    if not RUNS_CSV.exists():
        raise FileNotFoundError(f"missing timing CSV: {RUNS_CSV}")
    groups: dict[int, list[dict[str, str]]] = defaultdict(list)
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
            row["_elapsed_float"] = str(elapsed)
            groups[padding].append(row)
    return groups


def percentile(sorted_values: list[float], q: float) -> float:
    """Linear-interpolated percentile on a pre-sorted list. q in [0, 100]."""
    if not sorted_values:
        return float("nan")
    if len(sorted_values) == 1:
        return sorted_values[0]
    pos = (q / 100.0) * (len(sorted_values) - 1)
    lo = int(math.floor(pos))
    hi = int(math.ceil(pos))
    if lo == hi:
        return sorted_values[lo]
    frac = pos - lo
    return sorted_values[lo] * (1 - frac) + sorted_values[hi] * frac


def trimmed_mean(values: list[float], frac: float = 0.10) -> float:
    if not values:
        return float("nan")
    n = len(values)
    k = int(math.floor(frac * n))
    if 2 * k >= n:
        return statistics.median(values)
    s = sorted(values)
    trimmed = s[k:n - k]
    return sum(trimmed) / len(trimmed)


def outlier_indices(values: list[float]) -> tuple[list[int], float, float, float, float]:
    """Return (indices_of_outliers, q25, q75, low_fence, high_fence) using Tukey 1.5*IQR."""
    if len(values) < 4:
        return [], float("nan"), float("nan"), float("nan"), float("nan")
    s = sorted(values)
    q25 = percentile(s, 25)
    q75 = percentile(s, 75)
    iqr = q75 - q25
    low_fence = q25 - 1.5 * iqr
    high_fence = q75 + 1.5 * iqr
    idx = [i for i, v in enumerate(values) if v < low_fence or v > high_fence]
    return idx, q25, q75, low_fence, high_fence


def summarize(groups: dict[int, list[dict[str, str]]]) -> list[dict[str, float | int | str]]:
    """Original mean-centric summary, kept stable for downstream scripts."""
    rows: list[dict[str, float | int | str]] = []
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
        pct_vs_baseline: float | str = ""
        speedup_vs_baseline: float | str = ""
        if baseline_mean and mean > 0:
            pct_vs_baseline = 100.0 * (mean - baseline_mean) / baseline_mean
            speedup_vs_baseline = baseline_mean / mean
        rows.append(
            {
                "padding_bytes": padding,
                "n": n,
                "mean_seconds": mean,
                "median_seconds": median,
                "std_seconds": std,
                "stderr_seconds": stderr,
                "ci95_seconds": 1.96 * stderr if n else float("nan"),
                "min_seconds": min(values),
                "max_seconds": max(values),
                "pct_runtime_change_vs_padding_0": pct_vs_baseline,
                "speedup_vs_padding_0": speedup_vs_baseline,
            }
        )
    return rows


def robustness(groups: dict[int, list[dict[str, str]]]) -> list[dict[str, float | int | str]]:
    rows: list[dict[str, float | int | str]] = []
    for padding in sorted(groups):
        values = [float(r["_elapsed_float"]) for r in groups[padding]]
        n = len(values)
        s = sorted(values)
        mean = statistics.mean(values)
        median = statistics.median(values)
        std = statistics.stdev(values) if n > 1 else 0.0
        stderr = std / math.sqrt(n) if n else float("nan")
        ci95 = 1.96 * stderr if n else float("nan")
        p25 = percentile(s, 25)
        p75 = percentile(s, 75)
        iqr = p75 - p25
        idx, _, _, low_fence, high_fence = outlier_indices(values)
        n_outliers = len(idx)
        outlier_max = max((values[i] for i in idx), default=float("nan"))
        outlier_min = min((values[i] for i in idx), default=float("nan"))
        tmean = trimmed_mean(values, 0.10)
        rows.append(
            {
                "padding_bytes": padding,
                "n": n,
                "mean_seconds": mean,
                "median_seconds": median,
                "trimmed_mean_10pct_seconds": tmean,
                "std_seconds": std,
                "stderr_seconds": stderr,
                "ci95_seconds": ci95,
                "min_seconds": min(values),
                "max_seconds": max(values),
                "p25_seconds": p25,
                "p75_seconds": p75,
                "iqr_seconds": iqr,
                "low_fence_seconds": low_fence,
                "high_fence_seconds": high_fence,
                "outlier_count_1p5_iqr": n_outliers,
                "outlier_min_seconds": outlier_min if n_outliers else "",
                "outlier_max_seconds": outlier_max if n_outliers else "",
                "mean_minus_median_seconds": mean - median,
                "mean_over_median": mean / median if median > 0 else float("nan"),
            }
        )
    return rows


def write_summary(rows: list[dict[str, float | int | str]]) -> None:
    if not rows:
        return
    DATA.mkdir(parents=True, exist_ok=True)
    with SUMMARY_CSV.open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)


def write_robustness_csv(rows: list[dict[str, float | int | str]]) -> None:
    if not rows:
        return
    DATA.mkdir(parents=True, exist_ok=True)
    with ROBUSTNESS_CSV.open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)


def write_plot(rows: list[dict[str, float | int | str]]) -> str:
    PLOTS.mkdir(parents=True, exist_ok=True)
    try:
        import matplotlib

        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
    except Exception as exc:
        fallback = PLOTS / "sqlite_layout_padding_runtime_plot_unavailable.txt"
        fallback.write_text(f"matplotlib unavailable: {exc}\n", encoding="utf-8")
        return str(fallback)

    xs = [int(r["padding_bytes"]) for r in rows]
    means = [float(r["mean_seconds"]) for r in rows]
    medians = [float(r["median_seconds"]) for r in rows]
    cis = [float(r["ci95_seconds"]) for r in rows]
    fig, ax = plt.subplots(figsize=(9, 5))
    ax.errorbar(xs, means, yerr=cis, marker="o", linewidth=1.8, capsize=4, label="mean ± 95% CI")
    ax.plot(xs, medians, marker="s", linewidth=1.4, linestyle="--", label="median")
    ax.set_xscale("symlog", linthresh=64)
    ax.set_xlabel("PAD environment bytes")
    ax.set_ylabel("SQLite workload runtime (seconds)")
    ax.set_title("SQLite fixed-flags layout sensitivity (mean vs median)")
    ax.grid(True, which="both", alpha=0.25)
    ax.legend()
    fig.tight_layout()
    fig.savefig(PLOT, dpi=160)
    plt.close(fig)
    return str(PLOT)


def write_boxplot(groups: dict[int, list[dict[str, str]]]) -> str:
    PLOTS.mkdir(parents=True, exist_ok=True)
    try:
        import matplotlib

        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
    except Exception as exc:
        fallback = PLOTS / "sqlite_layout_padding_boxplot_unavailable.txt"
        fallback.write_text(f"matplotlib unavailable: {exc}\n", encoding="utf-8")
        return str(fallback)
    paddings = sorted(groups)
    data = [[float(r["_elapsed_float"]) for r in groups[p]] for p in paddings]
    fig, ax = plt.subplots(figsize=(10, 5))
    bp_kwargs = dict(showfliers=True, whis=1.5)
    try:
        ax.boxplot(data, tick_labels=[str(p) for p in paddings], **bp_kwargs)
    except TypeError:
        ax.boxplot(data, labels=[str(p) for p in paddings], **bp_kwargs)
    ax.set_xlabel("PAD environment bytes")
    ax.set_ylabel("SQLite workload runtime (seconds)")
    ax.set_title("SQLite fixed-flags runtime distribution by padding (Tukey 1.5×IQR fences)")
    ax.grid(True, axis="y", alpha=0.25)
    fig.tight_layout()
    fig.savefig(BOXPLOT, dpi=160)
    plt.close(fig)
    return str(BOXPLOT)


def write_outlier_report(robust_rows: list[dict[str, float | int | str]],
                         groups: dict[int, list[dict[str, str]]]) -> None:
    lines = [
        "SQLite fixed-flags layout outlier report",
        f"Generated: {dt.datetime.now().astimezone().isoformat()}",
        f"Input CSV: {RUNS_CSV}",
        f"Robustness CSV: {ROBUSTNESS_CSV}",
        "Outlier rule: Tukey 1.5*IQR fences (low = p25 - 1.5*IQR, high = p75 + 1.5*IQR).",
        "",
    ]
    for r in robust_rows:
        padding = int(r["padding_bytes"])
        n_out = int(r["outlier_count_1p5_iqr"])
        n = int(r["n"])
        line = (
            f"padding={padding:>6} n={n:>3} "
            f"mean={float(r['mean_seconds']):.6f}s "
            f"median={float(r['median_seconds']):.6f}s "
            f"trimmed10={float(r['trimmed_mean_10pct_seconds']):.6f}s "
            f"iqr={float(r['iqr_seconds']):.6f}s "
            f"max={float(r['max_seconds']):.6f}s "
            f"outliers={n_out}"
        )
        lines.append(line)
        if n_out:
            values = [float(rr["_elapsed_float"]) for rr in groups[padding]]
            idx, q25, q75, lo, hi = outlier_indices(values)
            lines.append(
                f"    fences: low={lo:.6f}s high={hi:.6f}s "
                f"q25={q25:.6f}s q75={q75:.6f}s"
            )
            extreme = sorted(values, reverse=True)[: max(5, n_out)]
            lines.append("    most-extreme values: " + ", ".join(f"{v:.6f}" for v in extreme[:5]))
    OUTLIER_REPORT.write_text("\n".join(lines) + "\n", encoding="utf-8")


def write_findings(rows: list[dict[str, float | int | str]],
                   robust_rows: list[dict[str, float | int | str]],
                   plot_path: str,
                   boxplot_path: str) -> None:
    if not rows:
        FINDINGS.write_text("No successful SQLite fixed-flags timing rows were available.\n", encoding="utf-8")
        return
    best_mean_row = min(rows, key=lambda r: float(r["mean_seconds"]))
    worst_mean_row = max(rows, key=lambda r: float(r["mean_seconds"]))
    best_med_row = min(rows, key=lambda r: float(r["median_seconds"]))
    worst_med_row = max(rows, key=lambda r: float(r["median_seconds"]))
    best_tmean_row = min(robust_rows, key=lambda r: float(r["trimmed_mean_10pct_seconds"]))
    worst_tmean_row = max(robust_rows, key=lambda r: float(r["trimmed_mean_10pct_seconds"]))

    bm = float(best_mean_row["mean_seconds"])
    wm = float(worst_mean_row["mean_seconds"])
    mean_effect = 100.0 * (wm - bm) / bm if bm > 0 else float("nan")

    bmed = float(best_med_row["median_seconds"])
    wmed = float(worst_med_row["median_seconds"])
    median_effect = 100.0 * (wmed - bmed) / bmed if bmed > 0 else float("nan")

    btm = float(best_tmean_row["trimmed_mean_10pct_seconds"])
    wtm = float(worst_tmean_row["trimmed_mean_10pct_seconds"])
    tmean_effect = 100.0 * (wtm - btm) / btm if btm > 0 else float("nan")

    same_best = best_mean_row["padding_bytes"] == best_med_row["padding_bytes"]
    same_worst = worst_mean_row["padding_bytes"] == worst_med_row["padding_bytes"]

    total_outliers = sum(int(r["outlier_count_1p5_iqr"]) for r in robust_rows)
    worst_pad = worst_mean_row["padding_bytes"]
    worst_robust = next(r for r in robust_rows if r["padding_bytes"] == worst_pad)
    worst_outliers = int(worst_robust["outlier_count_1p5_iqr"])
    worst_mean_minus_median = float(worst_robust["mean_minus_median_seconds"])
    worst_mean_over_median = float(worst_robust["mean_over_median"])

    outlier_driven = (
        worst_outliers > 0
        and worst_mean_over_median > 1.05
        and (mean_effect > 2.0 * median_effect if median_effect > 0 else True)
    )

    aslr_modes = set()
    cpu_modes = set()
    hostnames = set()
    sqlite_versions = set()
    build_modes = set()
    opt_levels = set()
    cflags = set()
    with RUNS_CSV.open(newline="") as f:
        reader = csv.DictReader(f)
        for row in reader:
            if row.get("exit_code") == "0" and row.get("elapsed_seconds"):
                aslr_modes.add(row.get("aslr_mode", "unknown"))
                cpu_modes.add(row.get("cpu_pin", "unknown"))
                hostnames.add(row.get("hostname", "unknown"))
                sqlite_versions.add(row.get("sqlite_version", "unknown"))
                build_modes.add(row.get("sqlite_build_mode", "unknown"))
                opt_levels.add(row.get("opt_level", "unknown"))
                cflags.add(row.get("cflags", "unknown"))

    lines = [
        "SQLite fixed-flags Mytkowicz layout-padding analysis",
        f"Generated: {dt.datetime.now().astimezone().isoformat()}",
        f"Input CSV: {RUNS_CSV}",
        f"Summary CSV: {SUMMARY_CSV}",
        f"Robustness CSV: {ROBUSTNESS_CSV}",
        f"Outlier report: {OUTLIER_REPORT}",
        f"Plot: {plot_path}",
        f"Boxplot: {boxplot_path}",
        "",
        "Mean-based:",
        f"  Best padding (mean): {best_mean_row['padding_bytes']} bytes, mean {bm:.9f}s, n={best_mean_row['n']}",
        f"  Worst padding (mean): {worst_mean_row['padding_bytes']} bytes, mean {wm:.9f}s, n={worst_mean_row['n']}",
        f"  Worst-vs-best mean runtime difference: {mean_effect:.2f}%",
        "",
        "Median-based:",
        f"  Best padding (median): {best_med_row['padding_bytes']} bytes, median {bmed:.9f}s",
        f"  Worst padding (median): {worst_med_row['padding_bytes']} bytes, median {wmed:.9f}s",
        f"  Worst-vs-best median runtime difference: {median_effect:.2f}%",
        "",
        "10% trimmed-mean:",
        f"  Best padding (trimmed): {best_tmean_row['padding_bytes']} bytes, trimmed10 {btm:.9f}s",
        f"  Worst padding (trimmed): {worst_tmean_row['padding_bytes']} bytes, trimmed10 {wtm:.9f}s",
        f"  Worst-vs-best trimmed10 runtime difference: {tmean_effect:.2f}%",
        "",
        "Mean vs median agreement:",
        f"  Same best-padding under mean and median? {'yes' if same_best else 'no'}",
        f"  Same worst-padding under mean and median? {'yes' if same_worst else 'no'}",
        f"  Total outliers across all paddings (1.5*IQR rule): {total_outliers}",
        f"  Worst-mean padding outliers: {worst_outliers}",
        f"  Worst-mean padding mean - median: {worst_mean_minus_median:.6f}s (mean/median = {worst_mean_over_median:.4f})",
        "",
    ]

    if outlier_driven:
        lines += [
            "WARNING: the mean-based worst/best gap appears outlier-driven.",
            "The worst-mean padding has a heavy upper tail (mean materially above median),",
            "the median-based effect is much smaller than the mean-based effect, and there are",
            "tail samples beyond the 1.5*IQR fence. Treat the headline mean delta with caution.",
            "Lead the report with median-based and trimmed-mean numbers and disclose the bimodality.",
        ]
    else:
        lines += [
            "The mean-based and median-based conclusions are broadly consistent;",
            "no strong outlier-driven warning is raised.",
        ]

    lines += [
        "",
        f"ASLR modes observed: {', '.join(sorted(aslr_modes)) or 'unknown'}",
        f"CPU pin modes observed: {', '.join(sorted(cpu_modes)) or 'unknown'}",
        f"Optimization levels observed: {', '.join(sorted(opt_levels)) or 'unknown'}",
        f"CFLAGS observed: {', '.join(sorted(cflags)) or 'unknown'}",
        f"SQLite versions observed: {', '.join(sorted(sqlite_versions)) or 'unknown'}",
        f"SQLite build modes observed: {', '.join(sorted(build_modes)) or 'unknown'}",
        f"Hostnames observed: {', '.join(sorted(hostnames)) or 'unknown'}",
        "",
        "Interpretation note: this is the main fixed-flags SQLite layout experiment for Paper 3.",
        "Frame the result as evidence of layout-driven runtime instability, not a clean deterministic",
        "best/worst layout effect. The Mytkowicz-style headline lives in the O2/O3 speedup variation.",
    ]
    FINDINGS.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main() -> int:
    print_metadata()
    try:
        groups = read_runs()
    except FileNotFoundError as exc:
        print(exc)
        print("Next command: ./paper_mytkowicz/run_sqlite_layout_padding.sh")
        return 1
    rows = summarize(groups)
    if not rows:
        print("No successful SQLite fixed-flags layout rows found.")
        return 1
    robust_rows = robustness(groups)
    write_summary(rows)
    write_robustness_csv(robust_rows)
    plot_path = write_plot(rows)
    boxplot_path = write_boxplot(groups)
    write_outlier_report(robust_rows, groups)
    write_findings(rows, robust_rows, plot_path, boxplot_path)

    best = min(rows, key=lambda r: float(r["mean_seconds"]))
    worst = max(rows, key=lambda r: float(r["mean_seconds"]))
    bm = float(best["mean_seconds"])
    wm = float(worst["mean_seconds"])
    effect = 100.0 * (wm - bm) / bm if bm > 0 else float("nan")
    best_med = min(rows, key=lambda r: float(r["median_seconds"]))
    worst_med = max(rows, key=lambda r: float(r["median_seconds"]))
    bmed = float(best_med["median_seconds"])
    wmed = float(worst_med["median_seconds"])
    median_effect = 100.0 * (wmed - bmed) / bmed if bmed > 0 else float("nan")

    print(f"Summary CSV: {SUMMARY_CSV}")
    print(f"Robustness CSV: {ROBUSTNESS_CSV}")
    print(f"Outlier report: {OUTLIER_REPORT}")
    print(f"Findings: {FINDINGS}")
    print(f"Runtime plot: {plot_path}")
    print(f"Boxplot: {boxplot_path}")
    print(f"Mean   best={best['padding_bytes']} worst={worst['padding_bytes']} delta={effect:.2f}%")
    print(f"Median best={best_med['padding_bytes']} worst={worst_med['padding_bytes']} delta={median_effect:.2f}%")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
