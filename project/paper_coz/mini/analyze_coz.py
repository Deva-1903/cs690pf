#!/usr/bin/env python3
"""Analyze Paper 1 (Coz) mini causal-profiler outputs.

Reads:
    data/coz/critical_path_runs.csv
    data/coz/pipeline_runs.csv
    data/coz/contention_runs.csv
    data/coz/sqlite_like_runs.csv

Writes summary CSVs, a plain-text findings file, and PNG plots.
Uses pandas + matplotlib (no seaborn).
"""

from __future__ import annotations

import math
import re
import sys
from pathlib import Path
from typing import Optional

import pandas as pd
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt


REPO_ROOT = Path(__file__).resolve().parent.parent.parent
DATA_DIR = REPO_ROOT / "data" / "coz" / "mini"
PLOT_DIR = REPO_ROOT / "plots" / "coz" / "mini"
DATA_DIR.mkdir(parents=True, exist_ok=True)
PLOT_DIR.mkdir(parents=True, exist_ok=True)

FINDINGS_PATH = DATA_DIR / "mini_coz_findings.txt"


def _load(path: Path) -> Optional[pd.DataFrame]:
    if not path.exists() or path.stat().st_size == 0:
        return None
    try:
        df = pd.read_csv(path)
    except pd.errors.EmptyDataError:
        return None
    if df.empty:
        return None
    return df


EDLAB_HOST_PATTERN = re.compile(r"^elnux\d+(\.cs\.umass\.edu)?$|.*\.cs\.umass\.edu$")


def _row_is_edlab(row) -> bool:
    """A row is EdLab-provenance if is_edlab=='true' (new schema) or, lacking
    that column, host matches the EdLab hostname pattern."""
    is_edlab = str(row.get("is_edlab", "")).strip().lower()
    if is_edlab == "true":
        return True
    if is_edlab == "false":
        return False
    host = str(row.get("host", "")).strip()
    if host and EDLAB_HOST_PATTERN.match(host):
        return True
    return False


def _provenance(df: pd.DataFrame) -> dict:
    """Summarize EdLab provenance for a DataFrame."""
    if df is None or df.empty:
        return {"status": "missing", "n_rows": 0}
    edlab_mask = df.apply(_row_is_edlab, axis=1) if len(df) > 0 else pd.Series([], dtype=bool)
    n_total = len(df)
    n_edlab = int(edlab_mask.sum())
    has_is_edlab_col = "is_edlab" in df.columns
    return {
        "n_rows": n_total,
        "n_edlab_rows": n_edlab,
        "has_is_edlab_col": has_is_edlab_col,
        "all_edlab": n_edlab == n_total,
        "any_edlab": n_edlab > 0,
        "status": "FINAL_EDLAB" if (n_edlab == n_total and has_is_edlab_col)
                 else ("LEGACY_EDLAB" if n_edlab == n_total
                       else ("MIXED" if n_edlab > 0 else "PRELIMINARY")),
    }


def _linear_slope(xs: list[float], ys: list[float]) -> tuple[float, float]:
    """Return (slope, intercept) of a least-squares line. NaN if undefined."""
    if len(xs) < 2:
        return float("nan"), float("nan")
    n = len(xs)
    mx = sum(xs) / n
    my = sum(ys) / n
    num = sum((xs[i] - mx) * (ys[i] - my) for i in range(n))
    den = sum((xs[i] - mx) ** 2 for i in range(n))
    if den == 0:
        return float("nan"), float("nan")
    slope = num / den
    intercept = my - slope * mx
    return slope, intercept


def _group_summary(df: pd.DataFrame, group_cols: list[str], rate_col: str) -> pd.DataFrame:
    g = df.groupby(group_cols, dropna=False)[rate_col]
    out = g.agg(["count", "mean", "median", "std", "min", "max"]).reset_index()
    out.rename(columns={"count": "n",
                        "mean": "rate_mean",
                        "median": "rate_median",
                        "std": "rate_std",
                        "min": "rate_min",
                        "max": "rate_max"}, inplace=True)
    out["rate_cov"] = out["rate_std"] / out["rate_mean"]
    return out


def _causal_rows(summary: pd.DataFrame) -> pd.DataFrame:
    """Add program_speedup_percent column relative to speedup_percent==0 within
    matching auxiliary group columns (target, threads, etc.)."""
    out = summary.copy()
    if "speedup_percent" not in out.columns:
        return out
    keys_excl = [c for c in out.columns
                 if c not in {"speedup_percent", "n", "rate_mean", "rate_median",
                              "rate_std", "rate_min", "rate_max", "rate_cov"}]
    baseline = out[out["speedup_percent"] == 0].copy()
    baseline = baseline.rename(columns={"rate_mean": "baseline_rate"})
    baseline = baseline[keys_excl + ["baseline_rate"]]
    out = out.merge(baseline, on=keys_excl, how="left")
    out["program_speedup_percent"] = (out["rate_mean"] / out["baseline_rate"] - 1.0) * 100.0
    return out


# -----------------------------------------------------------------------------
# Critical-path analysis
# -----------------------------------------------------------------------------

def analyze_critical_path() -> dict:
    findings: dict = {"section": "critical_path"}
    runs = _load(DATA_DIR / "critical_path_runs.csv")
    if runs is None:
        findings["status"] = "missing"
        return findings
    findings["provenance"] = _provenance(runs)

    causal = runs[runs["mode"] == "causal"].copy()
    summary = _group_summary(causal, ["benchmark", "mode", "target", "speedup_percent"],
                             "progress_per_second")
    summary = _causal_rows(summary)
    summary.to_csv(DATA_DIR / "critical_path_summary.csv", index=False)

    slopes: dict = {}
    for target in sorted(summary["target"].dropna().unique()):
        rows = summary[(summary["target"] == target) & summary["program_speedup_percent"].notna()]
        rows = rows.sort_values("speedup_percent")
        slope, _ = _linear_slope(rows["speedup_percent"].tolist(),
                                 rows["program_speedup_percent"].tolist())
        slopes[target] = slope

    fig, ax = plt.subplots(figsize=(7, 4.5))
    for target in sorted(summary["target"].dropna().unique()):
        rows = summary[(summary["target"] == target) & summary["program_speedup_percent"].notna()]
        rows = rows.sort_values("speedup_percent")
        ax.plot(rows["speedup_percent"], rows["program_speedup_percent"],
                marker="o", label=f"{target} (slope={slopes.get(target, float('nan')):.3f})")
    ax.set_xlabel("Virtual line/region speedup (%)")
    ax.set_ylabel("Program speedup (%)")
    ax.set_title("Critical-path causal profile")
    ax.axhline(0, color="gray", lw=0.5)
    ax.legend()
    fig.tight_layout()
    fig.savefig(PLOT_DIR / "critical_path_causal_profile.png", dpi=130)
    plt.close(fig)

    conv = runs[runs["mode"].isin(["baseline", "conventional"])]
    region_a_share = float("nan")
    region_b_share = float("nan")
    if not conv.empty and {"region_a_seconds", "region_b_seconds"}.issubset(conv.columns):
        ra = conv["region_a_seconds"].mean()
        rb = conv["region_b_seconds"].mean()
        total = ra + rb
        if total > 0:
            region_a_share = ra / total * 100.0
            region_b_share = rb / total * 100.0

    fig, ax = plt.subplots(figsize=(6.5, 4))
    targets = sorted(summary["target"].dropna().unique())
    width = 0.35
    x = list(range(len(targets)))
    conv_shares = []
    for t in targets:
        if t == "region_a":
            conv_shares.append(region_a_share)
        elif t == "region_b":
            conv_shares.append(region_b_share)
        else:
            conv_shares.append(float("nan"))
    causal_slopes_pct = [slopes.get(t, float("nan")) * 100.0 for t in targets]
    ax.bar([i - width / 2 for i in x], conv_shares, width=width,
           label="Conventional time share (%)")
    ax.bar([i + width / 2 for i in x], causal_slopes_pct, width=width,
           label="Causal slope x100")
    ax.set_xticks(x)
    ax.set_xticklabels(targets)
    ax.set_ylabel("value")
    ax.set_title("Conventional time share vs causal impact")
    ax.axhline(0, color="gray", lw=0.5)
    ax.legend(fontsize=8)
    fig.tight_layout()
    fig.savefig(PLOT_DIR / "critical_path_conventional_vs_causal.png", dpi=130)
    plt.close(fig)

    actual = runs[runs["mode"] == "actual"]
    pred_actual = []
    if not actual.empty:
        for target in sorted(actual["target"].dropna().unique()):
            for sp in sorted(actual[actual["target"] == target]["speedup_percent"].unique()):
                actual_rows = actual[(actual["target"] == target) &
                                     (actual["speedup_percent"] == sp)]
                actual_rate = actual_rows["progress_per_second"].mean()
                base = summary[(summary["target"] == target) &
                               (summary["speedup_percent"] == 0)]
                if base.empty:
                    continue
                base_rate = base["rate_mean"].iloc[0]
                actual_speedup_pct = (actual_rate / base_rate - 1) * 100 if base_rate > 0 else float("nan")
                pred_row = summary[(summary["target"] == target) &
                                   (summary["speedup_percent"] == sp)]
                pred_pct = pred_row["program_speedup_percent"].iloc[0] if not pred_row.empty else float("nan")
                pred_actual.append({
                    "target": target,
                    "speedup_percent": sp,
                    "predicted_program_speedup_percent": pred_pct,
                    "actual_program_speedup_percent": actual_speedup_pct,
                })

    findings.update({
        "status": "ok",
        "slopes": slopes,
        "conv_share_a": region_a_share,
        "conv_share_b": region_b_share,
        "pred_actual": pred_actual,
    })
    return findings


# -----------------------------------------------------------------------------
# Pipeline analysis
# -----------------------------------------------------------------------------

def analyze_pipeline() -> dict:
    findings: dict = {"section": "pipeline"}
    runs = _load(DATA_DIR / "pipeline_runs.csv")
    if runs is None:
        findings["status"] = "missing"
        return findings
    findings["provenance"] = _provenance(runs)

    causal = runs[runs["mode"] == "causal"].copy()
    summary = _group_summary(causal, ["benchmark", "mode", "target", "speedup_percent"],
                             "progress_per_second")
    summary = _causal_rows(summary)
    summary.to_csv(DATA_DIR / "pipeline_summary.csv", index=False)

    slopes: dict = {}
    for target in sorted(summary["target"].dropna().unique()):
        rows = summary[(summary["target"] == target) & summary["program_speedup_percent"].notna()]
        rows = rows.sort_values("speedup_percent")
        slope, _ = _linear_slope(rows["speedup_percent"].tolist(),
                                 rows["program_speedup_percent"].tolist())
        slopes[target] = slope

    fig, ax = plt.subplots(figsize=(7, 4.5))
    for target in sorted(summary["target"].dropna().unique()):
        rows = summary[(summary["target"] == target) & summary["program_speedup_percent"].notna()]
        rows = rows.sort_values("speedup_percent")
        ax.plot(rows["speedup_percent"], rows["program_speedup_percent"],
                marker="o", label=f"{target} (slope={slopes.get(target, float('nan')):.3f})")
    ax.set_xlabel("Virtual stage speedup (%)")
    ax.set_ylabel("Program speedup (%)")
    ax.set_title("Pipeline causal profile")
    ax.axhline(0, color="gray", lw=0.5)
    ax.legend()
    fig.tight_layout()
    fig.savefig(PLOT_DIR / "pipeline_causal_profile.png", dpi=130)
    plt.close(fig)

    base = runs[runs["mode"] == "baseline"]["progress_per_second"].mean()
    rebal = runs[runs["mode"] == "actual_rebalance"]["progress_per_second"].mean()
    rebalance_speedup = (rebal / base - 1) * 100 if base and base > 0 else float("nan")

    findings.update({
        "status": "ok",
        "slopes": slopes,
        "baseline_rate": base,
        "rebalance_rate": rebal,
        "rebalance_speedup_percent": rebalance_speedup,
    })
    return findings


# -----------------------------------------------------------------------------
# Contention analysis
# -----------------------------------------------------------------------------

def analyze_contention() -> dict:
    findings: dict = {"section": "contention"}
    runs = _load(DATA_DIR / "contention_runs.csv")
    if runs is None:
        findings["status"] = "missing"
        return findings
    findings["provenance"] = _provenance(runs)

    causal = runs[runs["mode"] == "causal"].copy()
    summary = _group_summary(causal,
                             ["benchmark", "mode", "target", "threads", "speedup_percent"],
                             "progress_per_second")
    summary = _causal_rows(summary)
    summary.to_csv(DATA_DIR / "contention_summary.csv", index=False)

    threads_list = sorted(summary["threads"].dropna().unique())
    chosen_threads = max(threads_list) if threads_list else None

    slopes: dict = {}
    if chosen_threads is not None:
        for target in sorted(summary["target"].dropna().unique()):
            rows = summary[(summary["target"] == target) &
                           (summary["threads"] == chosen_threads) &
                           summary["program_speedup_percent"].notna()]
            rows = rows.sort_values("speedup_percent")
            slope, _ = _linear_slope(rows["speedup_percent"].tolist(),
                                     rows["program_speedup_percent"].tolist())
            slopes[target] = slope

    fig, ax = plt.subplots(figsize=(7, 4.5))
    if chosen_threads is not None:
        for target in sorted(summary["target"].dropna().unique()):
            rows = summary[(summary["target"] == target) &
                           (summary["threads"] == chosen_threads) &
                           summary["program_speedup_percent"].notna()]
            rows = rows.sort_values("speedup_percent")
            ax.plot(rows["speedup_percent"], rows["program_speedup_percent"],
                    marker="o", label=f"{target} (slope={slopes.get(target, float('nan')):.3f})")
    ax.set_xlabel("Virtual region speedup (%)")
    ax.set_ylabel("Program speedup (%)")
    ax.set_title(f"Contention causal profile (threads={chosen_threads})")
    ax.axhline(0, color="gray", lw=0.5)
    ax.legend()
    fig.tight_layout()
    fig.savefig(PLOT_DIR / "contention_causal_profile.png", dpi=130)
    plt.close(fig)

    fix_pairs = []
    for t in threads_list:
        base = runs[(runs["mode"] == "baseline") & (runs["threads"] == t)]["progress_per_second"].mean()
        fix = runs[(runs["mode"] == "actual_fix") & (runs["threads"] == t)]["progress_per_second"].mean()
        if base and base > 0 and not pd.isna(fix):
            fix_pairs.append({"threads": int(t), "baseline_rate": base, "fix_rate": fix,
                              "fix_speedup_percent": (fix / base - 1) * 100})

    findings.update({
        "status": "ok",
        "slopes": slopes,
        "chosen_threads": chosen_threads,
        "actual_fix_pairs": fix_pairs,
    })
    return findings


# -----------------------------------------------------------------------------
# SQLite-like analysis
# -----------------------------------------------------------------------------

def analyze_sqlite_like() -> dict:
    findings: dict = {"section": "sqlite_like"}
    runs = _load(DATA_DIR / "sqlite_like_runs.csv")
    if runs is None:
        findings["status"] = "missing"
        return findings
    findings["provenance"] = _provenance(runs)

    causal = runs[runs["mode"] == "causal"].copy()
    summary = _group_summary(causal,
                             ["benchmark", "mode", "target", "threads", "speedup_percent"],
                             "progress_per_second")
    summary = _causal_rows(summary)
    summary.to_csv(DATA_DIR / "sqlite_like_summary.csv", index=False)

    threads_list = sorted(summary["threads"].dropna().unique())
    chosen_threads = max(threads_list) if threads_list else None

    slopes: dict = {}
    if chosen_threads is not None:
        for target in sorted(summary["target"].dropna().unique()):
            rows = summary[(summary["target"] == target) &
                           (summary["threads"] == chosen_threads) &
                           summary["program_speedup_percent"].notna()]
            rows = rows.sort_values("speedup_percent")
            slope, _ = _linear_slope(rows["speedup_percent"].tolist(),
                                     rows["program_speedup_percent"].tolist())
            slopes[target] = slope

    fig, ax = plt.subplots(figsize=(7, 4.5))
    if chosen_threads is not None:
        for target in sorted(summary["target"].dropna().unique()):
            rows = summary[(summary["target"] == target) &
                           (summary["threads"] == chosen_threads) &
                           summary["program_speedup_percent"].notna()]
            rows = rows.sort_values("speedup_percent")
            ax.plot(rows["speedup_percent"], rows["program_speedup_percent"],
                    marker="o", label=f"causal {target}")

    actual_pairs = []
    if chosen_threads is not None:
        base = runs[(runs["mode"] == "baseline_indirect") &
                    (runs["threads"] == chosen_threads)]["progress_per_second"].mean()
        direct = runs[(runs["mode"] == "actual_direct") &
                      (runs["threads"] == chosen_threads)]["progress_per_second"].mean()
        if base and base > 0 and not pd.isna(direct):
            direct_speedup = (direct / base - 1) * 100
            actual_pairs.append({"threads": int(chosen_threads),
                                 "baseline_indirect_rate": base,
                                 "actual_direct_rate": direct,
                                 "direct_speedup_percent": direct_speedup})
            ax.axhline(direct_speedup, color="red", lw=1.0, linestyle="--",
                       label=f"actual direct call speedup={direct_speedup:.2f}%")

    ax.set_xlabel("Virtual indirect-call region speedup (%)")
    ax.set_ylabel("Program speedup (%)")
    ax.set_title(f"SQLite-like indirect-call: prediction vs actual (threads={chosen_threads})")
    ax.axhline(0, color="gray", lw=0.5)
    ax.legend(fontsize=8)
    fig.tight_layout()
    fig.savefig(PLOT_DIR / "sqlite_like_prediction_vs_actual.png", dpi=130)
    plt.close(fig)

    findings.update({
        "status": "ok",
        "slopes": slopes,
        "chosen_threads": chosen_threads,
        "actual_pairs": actual_pairs,
    })
    return findings


# -----------------------------------------------------------------------------
# Findings
# -----------------------------------------------------------------------------

def write_findings(parts: list[dict]) -> None:
    lines: list[str] = []
    lines.append("Paper 1 (Coz) mini causal-profiler findings")
    lines.append("=" * 60)
    lines.append("")
    lines.append("Source-level mini causal profiler. NOT production COZ.")
    lines.append("")

    smoke_warning = (
        "If repetition counts are low (smoke test), interpret slopes only as "
        "sanity checks on the experimental pipeline. The full-run command "
        "on EdLab is documented in README and BUILD_JOURNAL.")

    overall_final = True
    overall_any = False

    for f in parts:
        section = f.get("section", "?")
        status = f.get("status", "missing")
        prov = f.get("provenance", {}) or {}
        prov_status = prov.get("status", "missing")
        if prov_status not in ("FINAL_EDLAB", "LEGACY_EDLAB"):
            overall_final = False
        if prov_status != "missing":
            overall_any = True
        lines.append(
            f"[{section}] status={status} provenance={prov_status} "
            f"n_rows={prov.get('n_rows', 0)} "
            f"n_edlab_rows={prov.get('n_edlab_rows', 0)} "
            f"has_is_edlab_col={prov.get('has_is_edlab_col', False)}"
        )
        if prov_status == "PRELIMINARY":
            lines.append("  WARNING: no EdLab rows detected. Findings below are NOT "
                         "valid for the final report. Re-run on EdLab.")
        elif prov_status == "MIXED":
            lines.append("  WARNING: CSV mixes EdLab and non-EdLab rows. "
                         "Filter to is_edlab=true before quoting numbers.")
        elif prov_status == "LEGACY_EDLAB":
            lines.append("  Note: legacy schema (no is_edlab column) but host "
                         "matches EdLab pattern. Treat as valid until re-run.")
        if status != "ok":
            lines.append(f"  no rows in data/coz/{section}_runs.csv")
            lines.append("")
            continue
        slopes = f.get("slopes", {}) or {}
        if slopes:
            sorted_targets = sorted(
                slopes.items(),
                key=lambda kv: -(kv[1] if not math.isnan(kv[1]) else -1e9))
            lines.append("  slopes (program_speedup_percent per 1% virtual speedup):")
            for tgt, sl in sorted_targets:
                if math.isnan(sl):
                    tag = "NAN"
                elif sl > 0.05:
                    tag = "POS"
                elif sl < -0.05:
                    tag = "NEG"
                else:
                    tag = "FLAT"
                lines.append(f"    {tgt:30s} slope={sl:+.4f}  [{tag}]")
            best = max(slopes, key=lambda k: slopes[k] if not math.isnan(slopes[k]) else -1e9)
            lines.append(f"  strongest causal target: {best}")

        if section == "critical_path":
            a = f.get("conv_share_a", float("nan"))
            b = f.get("conv_share_b", float("nan"))
            lines.append(f"  conventional time share: region_a={a:.1f}% region_b={b:.1f}%")
            for pa in f.get("pred_actual", []):
                lines.append(
                    f"  prediction-vs-actual target={pa['target']} speedup%={pa['speedup_percent']:.0f} "
                    f"predicted={pa['predicted_program_speedup_percent']:.2f}% "
                    f"actual={pa['actual_program_speedup_percent']:.2f}%")

        if section == "pipeline":
            rs = f.get("rebalance_speedup_percent", float("nan"))
            lines.append(f"  actual_rebalance program speedup vs baseline: {rs:.2f}%")

        if section == "contention":
            for pair in f.get("actual_fix_pairs", []):
                lines.append(
                    f"  actual_fix threads={pair['threads']} speedup={pair['fix_speedup_percent']:.2f}%")

        if section == "sqlite_like":
            for pair in f.get("actual_pairs", []):
                lines.append(
                    f"  actual_direct threads={pair['threads']} speedup={pair['direct_speedup_percent']:.2f}%")

        lines.append("")

    lines.append("Limitations:")
    lines.append("  - Source-level mini profiler. No DWARF source mapping, no LD_PRELOAD,")
    lines.append("    no perf_event sampling, no breakpoint progress points.")
    lines.append("  - Targets are named regions, not exact source lines.")
    lines.append("  - Only one virtual-speedup target is active at a time.")
    lines.append("  - Inserted pauses use std::this_thread::sleep_for; on macOS the")
    lines.append("    minimum sleep granularity may inflate inserted_delay seconds.")
    lines.append("  - Region time accounting is cumulative across threads,")
    lines.append("    not wall-clock.")
    lines.append("")
    if not overall_any:
        lines.append("OVERALL VERDICT: NO_DATA. No CSVs found. Run "
                     "./paper_coz/run_all_coz_edlab.sh on EdLab.")
    elif overall_final:
        lines.append("OVERALL VERDICT: FINAL_EDLAB_DATA (every benchmark's "
                     "rows have valid EdLab provenance).")
    else:
        lines.append("OVERALL VERDICT: PRELIMINARY. Some benchmarks have "
                     "non-EdLab rows or missing data. Do not cite numbers "
                     "from this run in the final report. Re-run on EdLab.")
    lines.append("")
    lines.append(smoke_warning)
    FINDINGS_PATH.write_text("\n".join(lines))


def main() -> int:
    parts = []
    for fn in (analyze_critical_path, analyze_pipeline,
               analyze_contention, analyze_sqlite_like):
        try:
            parts.append(fn())
        except Exception as e:
            parts.append({"section": fn.__name__.replace("analyze_", ""),
                          "status": f"error: {e}"})
    write_findings(parts)
    print(f"Findings written to {FINDINGS_PATH}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
