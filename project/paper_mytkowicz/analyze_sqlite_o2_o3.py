#!/usr/bin/env python3
"""Analyze SQLite O2/O3 speedup-by-padding data with robustness diagnostics."""

from __future__ import annotations

import csv
import datetime as dt
import math
import statistics
from collections import defaultdict
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "data" / "mytkowicz_sqlite"
PLOTS = ROOT / "plots" / "mytkowicz"
RUNS_CSV = DATA / "sqlite_o2_o3_padding_runs.csv"
SUMMARY_CSV = DATA / "sqlite_o2_o3_padding_summary.csv"
ROBUSTNESS_CSV = DATA / "sqlite_o2_o3_robustness.csv"
ROBUSTNESS_FINDINGS = DATA / "sqlite_o2_o3_robustness_findings.txt"
FINDINGS = DATA / "sqlite_o2_o3_padding_findings.txt"
PLOT = PLOTS / "sqlite_o2_o3_speedup_by_padding.png"


def percentile(sorted_values: list[float], q: float) -> float:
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
    return sum(s[k:n - k]) / (n - 2 * k)


def outlier_count(values: list[float]) -> int:
    if len(values) < 4:
        return 0
    s = sorted(values)
    q25 = percentile(s, 25)
    q75 = percentile(s, 75)
    iqr = q75 - q25
    lo = q25 - 1.5 * iqr
    hi = q75 + 1.5 * iqr
    return sum(1 for v in values if v < lo or v > hi)


def read_rows() -> dict[tuple[str, int], list[float]]:
    groups: dict[tuple[str, int], list[float]] = defaultdict(list)
    if not RUNS_CSV.exists():
        raise FileNotFoundError(f"missing O2/O3 CSV: {RUNS_CSV}")
    with RUNS_CSV.open(newline="") as f:
        for row in csv.DictReader(f):
            try:
                if int(row.get("exit_code", "1")) != 0:
                    continue
                opt = row["opt_level"]
                padding = int(row["padding_bytes"])
                elapsed = float(row["elapsed_seconds"])
            except (KeyError, TypeError, ValueError):
                continue
            if math.isfinite(elapsed) and elapsed > 0:
                groups[(opt, padding)].append(elapsed)
    return groups


def stat(values: list[float]) -> dict[str, float | int]:
    n = len(values)
    mean = statistics.mean(values)
    std = statistics.stdev(values) if n > 1 else 0.0
    stderr = std / math.sqrt(n) if n else float("nan")
    return {
        "n": n,
        "mean_seconds": mean,
        "median_seconds": statistics.median(values),
        "std_seconds": std,
        "stderr_seconds": stderr,
        "ci95_seconds": 1.96 * stderr if n else float("nan"),
        "min_seconds": min(values),
        "max_seconds": max(values),
    }


def summarize(groups: dict[tuple[str, int], list[float]]) -> list[dict[str, float | int | str]]:
    by_padding: dict[int, dict[str, dict[str, float | int]]] = defaultdict(dict)
    for (opt, padding), values in groups.items():
        by_padding[padding][opt] = stat(values)

    rows: list[dict[str, float | int | str]] = []
    for padding in sorted(by_padding):
        o2 = by_padding[padding].get("O2")
        o3 = by_padding[padding].get("O3")
        for opt in sorted(by_padding[padding]):
            s = by_padding[padding][opt]
            rows.append({"row_type": "runtime", "padding_bytes": padding, "opt_level": opt, **s})
        if o2 and o3 and float(o3["mean_seconds"]) > 0:
            ratio = float(o2["mean_seconds"]) / float(o3["mean_seconds"])
            rows.append(
                {
                    "row_type": "ratio",
                    "padding_bytes": padding,
                    "opt_level": "O2_over_O3",
                    "n": min(int(o2["n"]), int(o3["n"])),
                    "mean_seconds": "",
                    "median_seconds": "",
                    "std_seconds": "",
                    "stderr_seconds": "",
                    "ci95_seconds": "",
                    "min_seconds": "",
                    "max_seconds": "",
                    "runtime_o2_over_o3": ratio,
                    "o3_speedup_percent_vs_o2": (ratio - 1.0) * 100.0,
                    "mean_o2_seconds": o2["mean_seconds"],
                    "mean_o3_seconds": o3["mean_seconds"],
                }
            )
    return rows


def robustness(groups: dict[tuple[str, int], list[float]]) -> list[dict[str, float | int | str]]:
    """One row per padding with mean/median ratios and per-arm tails."""
    paddings = sorted({p for (_, p) in groups})
    rows: list[dict[str, float | int | str]] = []
    for padding in paddings:
        o2 = groups.get(("O2", padding), [])
        o3 = groups.get(("O3", padding), [])
        if not o2 or not o3:
            continue
        o2_n = len(o2)
        o3_n = len(o3)
        o2_mean = statistics.mean(o2)
        o3_mean = statistics.mean(o3)
        o2_med = statistics.median(o2)
        o3_med = statistics.median(o3)
        o2_tmean = trimmed_mean(o2)
        o3_tmean = trimmed_mean(o3)
        o2_outliers = outlier_count(o2)
        o3_outliers = outlier_count(o3)

        mean_ratio = o2_mean / o3_mean if o3_mean > 0 else float("nan")
        median_ratio = o2_med / o3_med if o3_med > 0 else float("nan")
        tmean_ratio = o2_tmean / o3_tmean if o3_tmean > 0 else float("nan")

        mean_pct = (mean_ratio - 1.0) * 100.0
        median_pct = (median_ratio - 1.0) * 100.0
        tmean_pct = (tmean_ratio - 1.0) * 100.0

        rows.append(
            {
                "padding_bytes": padding,
                "n_o2": o2_n,
                "n_o3": o3_n,
                "mean_o2_seconds": o2_mean,
                "median_o2_seconds": o2_med,
                "trimmed_mean_o2_seconds": o2_tmean,
                "mean_o3_seconds": o3_mean,
                "median_o3_seconds": o3_med,
                "trimmed_mean_o3_seconds": o3_tmean,
                "mean_ratio_o2_over_o3": mean_ratio,
                "median_ratio_o2_over_o3": median_ratio,
                "trimmed_mean_ratio_o2_over_o3": tmean_ratio,
                "o3_speedup_pct_mean": mean_pct,
                "o3_speedup_pct_median": median_pct,
                "o3_speedup_pct_trimmed10": tmean_pct,
                "o3_faster_by_mean": mean_ratio > 1.0,
                "o3_faster_by_median": median_ratio > 1.0,
                "o3_faster_by_trimmed10": tmean_ratio > 1.0,
                "outliers_o2_1p5_iqr": o2_outliers,
                "outliers_o3_1p5_iqr": o3_outliers,
            }
        )
    return rows


def ratio_rows(rows: list[dict[str, float | int | str]]) -> list[dict[str, float | int | str]]:
    return [r for r in rows if r.get("row_type") == "ratio"]


def write_csv(rows: list[dict[str, float | int | str]], path: Path) -> None:
    if not rows:
        return
    keys: list[str] = []
    for row in rows:
        for key in row:
            if key not in keys:
                keys.append(key)
    with path.open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=keys)
        writer.writeheader()
        writer.writerows(rows)


def write_plot(ratios: list[dict[str, float | int | str]],
               robust: list[dict[str, float | int | str]]) -> str:
    PLOTS.mkdir(parents=True, exist_ok=True)
    try:
        import matplotlib

        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
    except Exception as exc:
        fallback = PLOTS / "sqlite_o2_o3_speedup_by_padding_unavailable.txt"
        fallback.write_text(f"matplotlib unavailable: {exc}\n", encoding="utf-8")
        return str(fallback)
    ratios = sorted(ratios, key=lambda r: int(r["padding_bytes"]))
    robust = sorted(robust, key=lambda r: int(r["padding_bytes"]))
    xs = [int(r["padding_bytes"]) for r in ratios]
    ys_mean = [float(r["runtime_o2_over_o3"]) for r in ratios]
    ys_median = [float(r["median_ratio_o2_over_o3"]) for r in robust]
    ys_tmean = [float(r["trimmed_mean_ratio_o2_over_o3"]) for r in robust]
    fig, ax = plt.subplots(figsize=(9, 5))
    ax.plot(xs, ys_mean, marker="o", linewidth=1.8, label="mean ratio")
    ax.plot(xs, ys_median, marker="s", linewidth=1.4, linestyle="--", label="median ratio")
    ax.plot(xs, ys_tmean, marker="^", linewidth=1.4, linestyle=":", label="10% trimmed-mean ratio")
    ax.axhline(1.0, color="black", linestyle="--", linewidth=1)
    ax.set_xscale("symlog", linthresh=64)
    ax.set_xlabel("PAD environment bytes")
    ax.set_ylabel("runtime_O2 / runtime_O3")
    ax.set_title("SQLite O2/O3 ratio by layout padding (mean vs median vs trimmed)")
    ax.grid(True, which="both", alpha=0.25)
    ax.legend()
    fig.tight_layout()
    fig.savefig(PLOT, dpi=160)
    plt.close(fig)
    return str(PLOT)


def write_findings(ratios: list[dict[str, float | int | str]], plot_path: str) -> None:
    if not ratios:
        FINDINGS.write_text("No O2/O3 ratio rows available.\n", encoding="utf-8")
        return
    values = [float(r["runtime_o2_over_o3"]) for r in ratios]
    min_row = min(ratios, key=lambda r: float(r["runtime_o2_over_o3"]))
    max_row = max(ratios, key=lambda r: float(r["runtime_o2_over_o3"]))
    if all(v > 1.0 for v in values):
        conclusion = "O3 is faster than O2 for every measured padding; layout changes magnitude, not conclusion."
    elif all(v < 1.0 for v in values):
        conclusion = "O3 is slower than O2 for every measured padding; layout changes magnitude, not conclusion."
    else:
        conclusion = "The O2/O3 conclusion changes across paddings because runtime_O2/runtime_O3 crosses 1.0."
    lines = [
        "SQLite O2/O3 layout comparison",
        f"Input CSV: {RUNS_CSV}",
        f"Summary CSV: {SUMMARY_CSV}",
        f"Plot: {plot_path}",
        "",
        conclusion,
        f"Minimum runtime_O2/runtime_O3: {float(min_row['runtime_o2_over_o3']):.4f} at padding {min_row['padding_bytes']}.",
        f"Maximum runtime_O2/runtime_O3: {float(max_row['runtime_o2_over_o3']):.4f} at padding {max_row['padding_bytes']}.",
    ]
    FINDINGS.write_text("\n".join(lines) + "\n", encoding="utf-8")


def write_robustness_findings(robust: list[dict[str, float | int | str]]) -> None:
    if not robust:
        ROBUSTNESS_FINDINGS.write_text(
            "No O2/O3 robustness rows available.\n", encoding="utf-8"
        )
        return

    mean_ratios = [float(r["mean_ratio_o2_over_o3"]) for r in robust]
    median_ratios = [float(r["median_ratio_o2_over_o3"]) for r in robust]
    tmean_ratios = [float(r["trimmed_mean_ratio_o2_over_o3"]) for r in robust]

    def sign_state(ratios: list[float]) -> str:
        if all(v > 1.0 for v in ratios):
            return "O3 always faster (ratio > 1)"
        if all(v < 1.0 for v in ratios):
            return "O2 always faster (ratio < 1)"
        return "ratio crosses 1 -- conclusion FLIPS across paddings"

    mean_state = sign_state(mean_ratios)
    median_state = sign_state(median_ratios)
    tmean_state = sign_state(tmean_ratios)
    flips = mean_state != median_state or mean_state != tmean_state

    def magnitude_pct(ratios: list[float]) -> tuple[float, float, float]:
        pcts = [(v - 1.0) * 100.0 for v in ratios]
        return min(pcts), max(pcts), max(pcts) - min(pcts)

    mean_min, mean_max, mean_span = magnitude_pct(mean_ratios)
    med_min, med_max, med_span = magnitude_pct(median_ratios)
    tm_min, tm_max, tm_span = magnitude_pct(tmean_ratios)

    mean_min_row = min(robust, key=lambda r: float(r["mean_ratio_o2_over_o3"]))
    mean_max_row = max(robust, key=lambda r: float(r["mean_ratio_o2_over_o3"]))
    med_min_row = min(robust, key=lambda r: float(r["median_ratio_o2_over_o3"]))
    med_max_row = max(robust, key=lambda r: float(r["median_ratio_o2_over_o3"]))

    total_o2_outliers = sum(int(r["outliers_o2_1p5_iqr"]) for r in robust)
    total_o3_outliers = sum(int(r["outliers_o3_1p5_iqr"]) for r in robust)

    lines = [
        "SQLite O2/O3 robustness diagnostics",
        f"Generated: {dt.datetime.now().astimezone().isoformat()}",
        f"Input CSV: {RUNS_CSV}",
        f"Robustness CSV: {ROBUSTNESS_CSV}",
        "",
        "Sign of conclusion across paddings:",
        f"  mean ratios:        {mean_state}",
        f"  median ratios:      {median_state}",
        f"  10% trimmed ratios: {tmean_state}",
        f"  Conclusion sign agrees across mean / median / trimmed? {'no' if flips else 'yes'}",
        "",
        "Magnitude of O3 speedup over O2 (in %, where positive means O3 is faster):",
        f"  mean:        min={mean_min:+.2f}% max={mean_max:+.2f}% span={mean_span:.2f}pp",
        f"  median:      min={med_min:+.2f}% max={med_max:+.2f}% span={med_span:.2f}pp",
        f"  trimmed10:   min={tm_min:+.2f}% max={tm_max:+.2f}% span={tm_span:.2f}pp",
        "",
        f"Mean ratio: smallest at padding {mean_min_row['padding_bytes']} = "
        f"{float(mean_min_row['mean_ratio_o2_over_o3']):.4f}; "
        f"largest at padding {mean_max_row['padding_bytes']} = "
        f"{float(mean_max_row['mean_ratio_o2_over_o3']):.4f}.",
        f"Median ratio: smallest at padding {med_min_row['padding_bytes']} = "
        f"{float(med_min_row['median_ratio_o2_over_o3']):.4f}; "
        f"largest at padding {med_max_row['padding_bytes']} = "
        f"{float(med_max_row['median_ratio_o2_over_o3']):.4f}.",
        "",
        f"Total 1.5*IQR outliers across paddings: O2={total_o2_outliers}, O3={total_o3_outliers}.",
        "",
        "Per-padding ratio breakdown (mean / median / trimmed10):",
    ]
    for r in robust:
        lines.append(
            f"  pad={int(r['padding_bytes']):>6} "
            f"mean={float(r['mean_ratio_o2_over_o3']):.4f} "
            f"median={float(r['median_ratio_o2_over_o3']):.4f} "
            f"tm10={float(r['trimmed_mean_ratio_o2_over_o3']):.4f} "
            f"o2_outliers={int(r['outliers_o2_1p5_iqr'])} "
            f"o3_outliers={int(r['outliers_o3_1p5_iqr'])}"
        )
    lines += [
        "",
        "Interpretation guidance:",
        "  Report the median- and trimmed-mean ratio span as the primary Mytkowicz-style result.",
        "  The conclusion sign (does O3 beat O2?) is robust if all three metrics agree;",
        "  the magnitude span (max - min) across paddings is the layout-sensitivity headline.",
    ]
    if flips:
        lines += [
            "",
            "WARNING: the O3-vs-O2 conclusion sign disagrees across mean / median / trimmed estimators.",
            "Treat the sign as estimator-dependent, not a clean win for either flag.",
        ]
    ROBUSTNESS_FINDINGS.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main() -> int:
    try:
        groups = read_rows()
    except FileNotFoundError as exc:
        print(exc)
        print("Next command: ./paper_mytkowicz/run_sqlite_o2_o3_padding.sh")
        return 1
    rows = summarize(groups)
    ratios = ratio_rows(rows)
    if not rows:
        print("No successful O2/O3 rows found.")
        return 1
    robust = robustness(groups)
    write_csv(rows, SUMMARY_CSV)
    write_csv(robust, ROBUSTNESS_CSV)
    plot_path = write_plot(ratios, robust) if ratios else "not generated"
    write_findings(ratios, plot_path)
    write_robustness_findings(robust)
    print(f"Summary CSV: {SUMMARY_CSV}")
    print(f"Robustness CSV: {ROBUSTNESS_CSV}")
    print(f"Findings: {FINDINGS}")
    print(f"Robustness findings: {ROBUSTNESS_FINDINGS}")
    print(f"Plot/output: {plot_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
