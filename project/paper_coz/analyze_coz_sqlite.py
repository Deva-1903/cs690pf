#!/usr/bin/env python3
"""Analyze the real-Coz SQLite case study.

Inputs:
  data/coz/coz_sqlite_raw.txt              raw stdout from `coz run`
  data/coz/profile.coz                     binary Coz profile (text-ish stream)
  data/coz/sqlite_before_after_runs.csv    before/after timing rows
  data/coz/perf_sqlite_before_report.txt   optional perf report
  data/coz/perf_sqlite_blocked_reason.txt  optional perf-blocked reason

Outputs:
  data/coz/coz_sqlite_parsed.csv
  data/coz/coz_prediction_vs_actual.csv
  data/coz/sqlite_before_after_summary.csv
  data/coz/coz_findings.txt
  plots/coz/sqlite_coz_causal_profile.png
  plots/coz/sqlite_prediction_vs_actual.png
  plots/coz/sqlite_before_after_speedup.png
  plots/coz/sqlite_perf_vs_coz_comparison.png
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


REPO_ROOT = Path(__file__).resolve().parent.parent
DATA_DIR = REPO_ROOT / "data" / "coz"
PLOT_DIR = REPO_ROOT / "plots" / "coz"
DATA_DIR.mkdir(parents=True, exist_ok=True)
PLOT_DIR.mkdir(parents=True, exist_ok=True)

RAW = DATA_DIR / "coz_sqlite_raw.txt"
PROFILE = DATA_DIR / "profile.coz"
PARSED = DATA_DIR / "coz_sqlite_parsed.csv"
BEFORE_AFTER = DATA_DIR / "sqlite_before_after_runs.csv"
BEFORE_AFTER_SUM = DATA_DIR / "sqlite_before_after_summary.csv"
PRED_ACTUAL = DATA_DIR / "coz_prediction_vs_actual.csv"
PERF_REPORT = DATA_DIR / "perf_sqlite_before_report.txt"
PERF_SUMMARY = DATA_DIR / "perf_sqlite_before_summary.txt"
PERF_BLOCKED = DATA_DIR / "perf_sqlite_blocked_reason.txt"
FINDINGS = DATA_DIR / "coz_findings.txt"

EDLAB_HOST_PATTERN = re.compile(r"^elnux\d+(\.cs\.umass\.edu)?$|.*\.cs\.umass\.edu$")


def _row_is_edlab(row) -> bool:
    is_edlab = str(row.get("is_edlab", "")).strip().lower()
    if is_edlab == "true":
        return True
    if is_edlab == "false":
        return False
    host = str(row.get("host", "")).strip()
    return bool(host and EDLAB_HOST_PATTERN.match(host))


def parse_coz_profile(path: Path) -> pd.DataFrame:
    """Parse a profile.coz file. Coz profile.coz is a line-oriented format
    where each line is one of:
        startup    time=NS
        runtime    time=NS
        throughput-point  name=NAME
        latency-point     name=NAME
        experiment        selector=NAME speedup=F duration=NS
        throughput-point  name=NAME delta=NS
        ...
    The format has been stable across recent Coz versions. We extract the
    rows we need to build a causal profile.
    """
    rows: list[dict] = []
    if not path.exists() or path.stat().st_size == 0:
        return pd.DataFrame(rows)
    cur_exp: dict | None = None
    cur_progress: dict[str, int] = {}
    cur_progress_baseline: dict[str, int] = {}
    cur_baseline_runtime = 0
    with path.open("r", errors="replace") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            parts = line.split()
            kind = parts[0]
            kv = {}
            for p in parts[1:]:
                if "=" in p:
                    k, v = p.split("=", 1)
                    kv[k] = v
            if kind == "experiment":
                if cur_exp is not None:
                    rows.append(_finalize_experiment(cur_exp, cur_progress,
                                                     cur_baseline_runtime))
                cur_exp = {
                    "selector": kv.get("selector", ""),
                    "speedup": float(kv.get("speedup", "0") or 0),
                    "duration_ns": int(kv.get("duration", "0") or 0),
                }
                cur_progress = {}
                cur_baseline_runtime = 0
            elif kind == "throughput-point" and cur_exp is not None:
                name = kv.get("name", "")
                delta = int(kv.get("delta", "0") or 0)
                cur_progress[name] = cur_progress.get(name, 0) + delta
            elif kind == "runtime":
                cur_baseline_runtime = int(kv.get("time", "0") or 0)
    if cur_exp is not None:
        rows.append(_finalize_experiment(cur_exp, cur_progress,
                                         cur_baseline_runtime))
    return pd.DataFrame(rows)


def _finalize_experiment(exp: dict, progress: dict[str, int],
                         baseline_runtime: int) -> dict:
    total_progress = sum(progress.values())
    duration_ns = exp["duration_ns"]
    rate = (total_progress / (duration_ns / 1e9)) if duration_ns > 0 else float("nan")
    return {
        "selector": exp["selector"],
        "speedup_percent": exp["speedup"] * 100.0,
        "duration_seconds": duration_ns / 1e9,
        "progress_count": total_progress,
        "progress_per_second": rate,
        "baseline_runtime_seconds": baseline_runtime / 1e9 if baseline_runtime else float("nan"),
    }


def compute_program_speedup(df: pd.DataFrame) -> pd.DataFrame:
    """Add program_speedup_percent relative to the speedup_percent==0 baseline
    per selector."""
    if df.empty:
        return df
    out_rows: list[dict] = []
    for selector, sub in df.groupby("selector"):
        baseline_rate = sub.loc[sub["speedup_percent"] == 0, "progress_per_second"].mean()
        for _, r in sub.iterrows():
            r2 = dict(r)
            if baseline_rate and baseline_rate > 0 and not math.isnan(baseline_rate):
                r2["program_speedup_percent"] = (r2["progress_per_second"] / baseline_rate - 1.0) * 100.0
            else:
                r2["program_speedup_percent"] = float("nan")
            r2["baseline_rate"] = baseline_rate
            out_rows.append(r2)
    return pd.DataFrame(out_rows)


def linear_slope(xs: list[float], ys: list[float]) -> float:
    if len(xs) < 2:
        return float("nan")
    n = len(xs)
    mx = sum(xs) / n
    my = sum(ys) / n
    den = sum((xs[i] - mx) ** 2 for i in range(n))
    if den == 0:
        return float("nan")
    return sum((xs[i] - mx) * (ys[i] - my) for i in range(n)) / den


def plot_causal_profile(parsed: pd.DataFrame, top_n: int = 6) -> None:
    if parsed.empty:
        fig, ax = plt.subplots(figsize=(7, 4))
        ax.text(0.5, 0.5, "no Coz profile data", ha="center", va="center",
                transform=ax.transAxes)
        fig.savefig(PLOT_DIR / "sqlite_coz_causal_profile.png", dpi=130)
        plt.close(fig)
        return
    slopes = []
    for sel, sub in parsed.groupby("selector"):
        sub = sub.sort_values("speedup_percent")
        s = linear_slope(sub["speedup_percent"].tolist(),
                         sub["program_speedup_percent"].tolist())
        slopes.append((sel, s, sub))
    slopes.sort(key=lambda kv: -(kv[1] if not math.isnan(kv[1]) else -1e9))
    fig, ax = plt.subplots(figsize=(8, 5))
    for sel, s, sub in slopes[:top_n]:
        ax.plot(sub["speedup_percent"], sub["program_speedup_percent"],
                marker="o", label=f"{sel} (slope={s:+.3f})")
    ax.axhline(0, color="gray", lw=0.5)
    ax.set_xlabel("Virtual line speedup (%)")
    ax.set_ylabel("Program speedup (%)")
    ax.set_title(f"SQLite causal profile (top {min(top_n, len(slopes))} selectors by slope)")
    ax.legend(fontsize=8, loc="best")
    fig.tight_layout()
    fig.savefig(PLOT_DIR / "sqlite_coz_causal_profile.png", dpi=130)
    plt.close(fig)


def summarize_before_after(df: pd.DataFrame) -> pd.DataFrame:
    g = df.groupby(["variant", "threads"])["seconds"]
    out = g.agg(["count", "mean", "median", "std", "min", "max"]).reset_index()
    out.columns = ["variant", "threads", "n", "seconds_mean", "seconds_median",
                   "seconds_std", "seconds_min", "seconds_max"]
    pivot = out.pivot(index="threads", columns="variant", values="seconds_mean")
    if "before" in pivot.columns and "after" in pivot.columns:
        pivot["actual_speedup_percent"] = (pivot["before"] / pivot["after"] - 1.0) * 100.0
        pivot = pivot.reset_index()
    else:
        pivot = pivot.reset_index()
        pivot["actual_speedup_percent"] = float("nan")
    return pivot


def plot_before_after(summary_pivot: pd.DataFrame) -> None:
    fig, ax = plt.subplots(figsize=(7, 4.5))
    if summary_pivot.empty or "actual_speedup_percent" not in summary_pivot.columns:
        ax.text(0.5, 0.5, "no before/after data", ha="center", va="center",
                transform=ax.transAxes)
    else:
        ax.bar(summary_pivot["threads"].astype(str),
               summary_pivot["actual_speedup_percent"],
               color="steelblue")
        ax.axhline(0, color="gray", lw=0.5)
        ax.set_xlabel("threads")
        ax.set_ylabel("Actual speedup after applying patch (%)")
        ax.set_title("SQLite before/after speedup")
    fig.tight_layout()
    fig.savefig(PLOT_DIR / "sqlite_before_after_speedup.png", dpi=130)
    plt.close(fig)


def plot_pred_vs_actual(parsed: pd.DataFrame, ba: pd.DataFrame) -> pd.DataFrame:
    """Compare Coz-predicted speedup to the measured before/after speedup.

    Coz predictions are per (selector, virtual speedup %); we don't know the
    exact 'percent' to compare against the patched build. We report:
      - the maximum predicted program speedup any selector reaches (informal
        upper bound)
      - the predicted program speedup at virtual=100% (best case for that
        selector)
      - the actual measured speedup at the highest thread count present
    """
    rows: list[dict] = []
    if not parsed.empty:
        for sel, sub in parsed.groupby("selector"):
            sub = sub.sort_values("speedup_percent")
            max_pred = sub["program_speedup_percent"].max()
            pred_at_100 = sub.loc[sub["speedup_percent"] >= 99.0,
                                  "program_speedup_percent"].max() \
                if (sub["speedup_percent"] >= 99.0).any() else float("nan")
            rows.append({
                "selector": sel,
                "max_predicted_program_speedup_percent": max_pred,
                "predicted_at_100_percent": pred_at_100,
            })
    pred_df = pd.DataFrame(rows)

    actual_df = pd.DataFrame()
    if not ba.empty and {"variant", "threads", "seconds"}.issubset(ba.columns):
        # Restrict to EdLab rows.
        edlab_mask = ba.apply(_row_is_edlab, axis=1)
        ba_e = ba[edlab_mask]
        if not ba_e.empty:
            actual_df = summarize_before_after(ba_e)

    fig, ax = plt.subplots(figsize=(8, 5))
    if pred_df.empty and actual_df.empty:
        ax.text(0.5, 0.5, "no Coz or before/after data",
                ha="center", va="center", transform=ax.transAxes)
    else:
        if not pred_df.empty:
            top = pred_df.dropna(subset=["max_predicted_program_speedup_percent"]) \
                          .sort_values("max_predicted_program_speedup_percent",
                                       ascending=False).head(8)
            ax.barh(top["selector"], top["max_predicted_program_speedup_percent"],
                    label="Coz max predicted speedup (%)", color="lightcoral")
        if not actual_df.empty and "actual_speedup_percent" in actual_df.columns:
            best_row = actual_df.dropna(subset=["actual_speedup_percent"])
            if not best_row.empty:
                best = best_row.iloc[best_row["actual_speedup_percent"].argmax()]
                ax.axvline(best["actual_speedup_percent"], color="black",
                           linestyle="--",
                           label=f"actual speedup at threads={best['threads']}: "
                                 f"{best['actual_speedup_percent']:.2f}%")
        ax.set_xlabel("Program speedup (%)")
        ax.set_title("SQLite: Coz predicted speedup vs measured after-fix speedup")
        ax.legend(fontsize=8, loc="best")
    fig.tight_layout()
    fig.savefig(PLOT_DIR / "sqlite_prediction_vs_actual.png", dpi=130)
    plt.close(fig)
    return pred_df


def parse_perf_top(report_path: Path, n: int = 15) -> list[tuple[str, float]]:
    """Return the top-N (symbol, percent) pairs from a perf-report --stdio file."""
    out: list[tuple[str, float]] = []
    if not report_path.exists():
        return out
    pat = re.compile(r"^\s*(\d+\.\d+)%\s+\S+\s+\S+\s+\[\.\]\s+(\S.*)$")
    with report_path.open("r", errors="replace") as f:
        for line in f:
            m = pat.match(line)
            if m:
                pct = float(m.group(1))
                sym = m.group(2).strip()
                out.append((sym, pct))
                if len(out) >= n:
                    break
    return out


def plot_perf_vs_coz(perf_top: list[tuple[str, float]],
                      pred_df: pd.DataFrame) -> None:
    fig, ax = plt.subplots(figsize=(9, 5))
    if not perf_top and (pred_df is None or pred_df.empty):
        ax.text(0.5, 0.5, "no perf report and no Coz selectors",
                ha="center", va="center", transform=ax.transAxes)
    else:
        labels: list[str] = []
        perf_values: list[float] = []
        coz_values: list[float] = []
        if perf_top:
            for sym, pct in perf_top[:8]:
                labels.append(f"perf: {sym}")
                perf_values.append(pct)
                coz_values.append(0.0)
        if pred_df is not None and not pred_df.empty:
            top = pred_df.dropna(subset=["max_predicted_program_speedup_percent"]) \
                          .sort_values("max_predicted_program_speedup_percent",
                                       ascending=False).head(8)
            for _, r in top.iterrows():
                labels.append(f"coz: {r['selector']}")
                perf_values.append(0.0)
                coz_values.append(r["max_predicted_program_speedup_percent"])
        x = list(range(len(labels)))
        width = 0.4
        ax.barh([i - width / 2 for i in x], perf_values, height=width,
                color="lightblue", label="perf self-time (%)")
        ax.barh([i + width / 2 for i in x], coz_values, height=width,
                color="lightcoral", label="Coz max predicted program speedup (%)")
        ax.set_yticks(x)
        ax.set_yticklabels(labels, fontsize=7)
        ax.invert_yaxis()
        ax.set_xlabel("value")
        ax.set_title("SQLite: perf top symbols vs Coz top selectors")
        ax.legend(fontsize=8, loc="best")
    fig.tight_layout()
    fig.savefig(PLOT_DIR / "sqlite_perf_vs_coz_comparison.png", dpi=130)
    plt.close(fig)


def write_findings(parsed: pd.DataFrame, ba_summary: pd.DataFrame,
                   perf_top: list[tuple[str, float]],
                   pred_df: pd.DataFrame,
                   perf_blocked_reason: Optional[str]) -> None:
    lines: list[str] = []
    lines.append("Paper 1 (Coz, real) SQLite case-study findings")
    lines.append("=" * 60)
    lines.append("")
    if parsed.empty:
        lines.append("Coz profile: NOT_PARSED (file missing or empty).")
    else:
        n_sel = parsed["selector"].nunique()
        n_exp = len(parsed)
        lines.append(f"Coz profile: parsed {n_exp} experiment rows over {n_sel} selectors.")
        slopes = []
        for sel, sub in parsed.groupby("selector"):
            sub = sub.sort_values("speedup_percent")
            s = linear_slope(sub["speedup_percent"].tolist(),
                             sub["program_speedup_percent"].tolist())
            slopes.append((sel, s))
        slopes.sort(key=lambda kv: -(kv[1] if not math.isnan(kv[1]) else -1e9))
        lines.append("Top selectors by slope (program_speedup_percent per virtual %):")
        for sel, s in slopes[:10]:
            lines.append(f"  slope={s:+.4f}  {sel}")
    lines.append("")

    if ba_summary is None or ba_summary.empty:
        lines.append("Before/after timing: NO_DATA.")
    else:
        lines.append("Before/after measured speedup:")
        for _, r in ba_summary.iterrows():
            asp = r.get("actual_speedup_percent", float("nan"))
            lines.append(
                f"  threads={int(r['threads']) if pd.notna(r['threads']) else '?'} "
                f"actual={asp:.2f}%")
    lines.append("")

    if perf_blocked_reason:
        lines.append("perf record/report: UNAVAILABLE")
        lines.append("  reason: " + perf_blocked_reason.strip().splitlines()[0])
    elif perf_top:
        lines.append("perf top self-time symbols (from before-fix run):")
        for sym, pct in perf_top[:10]:
            lines.append(f"  {pct:5.2f}%  {sym}")
    else:
        lines.append("perf record/report: no data parsed.")
    lines.append("")

    if pred_df is not None and not pred_df.empty and not ba_summary.empty:
        lines.append("Prediction-vs-actual comparison:")
        max_pred = pred_df["max_predicted_program_speedup_percent"].max()
        if not pd.isna(max_pred):
            lines.append(f"  Coz max predicted program speedup over all selectors: {max_pred:.2f}%")
        if "actual_speedup_percent" in ba_summary.columns:
            best = ba_summary["actual_speedup_percent"].max()
            if not pd.isna(best):
                lines.append(f"  Best measured before/after speedup: {best:.2f}%")
        lines.append("  (See coz_prediction_vs_actual.csv for per-selector / per-thread detail.)")
    lines.append("")

    lines.append("Provenance / verdict guidance:")
    lines.append("  - The fix patch in paper_coz/patches/ ships as a STUB.")
    lines.append("    Until paper_coz/patches/PATCH_FINALIZATION_NOTES.txt is acted on,")
    lines.append("    the after-build is byte-equivalent to the before-build and the")
    lines.append("    before/after speedup is expected to be ~0%. The verifier returns")
    lines.append("    PRELIMINARY in that case so the report does not over-claim.")
    lines.append("  - All timing numbers above are valid only if collected on EdLab")
    lines.append("    (verifier checks the host column).")
    lines.append("")

    FINDINGS.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main() -> int:
    parsed = parse_coz_profile(PROFILE)
    if not parsed.empty:
        parsed = compute_program_speedup(parsed)
        parsed.to_csv(PARSED, index=False)
        plot_causal_profile(parsed)
    else:
        # Still emit an empty parsed file so downstream tools see it.
        parsed.to_csv(PARSED, index=False)
        plot_causal_profile(parsed)

    ba = pd.DataFrame()
    if BEFORE_AFTER.exists() and BEFORE_AFTER.stat().st_size > 0:
        ba = pd.read_csv(BEFORE_AFTER)
        ba["seconds"] = pd.to_numeric(ba.get("seconds"), errors="coerce")
        ba = ba.dropna(subset=["seconds"])
    ba_summary = summarize_before_after(ba) if not ba.empty else pd.DataFrame()
    if not ba_summary.empty:
        ba_summary.to_csv(BEFORE_AFTER_SUM, index=False)
    plot_before_after(ba_summary)

    pred_df = plot_pred_vs_actual(parsed, ba)
    if not pred_df.empty:
        pred_df.to_csv(PRED_ACTUAL, index=False)
    else:
        pd.DataFrame(columns=["selector",
                              "max_predicted_program_speedup_percent",
                              "predicted_at_100_percent"]).to_csv(PRED_ACTUAL, index=False)

    perf_top = parse_perf_top(PERF_REPORT)
    perf_blocked = None
    if PERF_BLOCKED.exists():
        perf_blocked = PERF_BLOCKED.read_text(errors="replace")
    plot_perf_vs_coz(perf_top, pred_df)

    write_findings(parsed, ba_summary, perf_top, pred_df, perf_blocked)
    print(f"Findings: {FINDINGS}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
