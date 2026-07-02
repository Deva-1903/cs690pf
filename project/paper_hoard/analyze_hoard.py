#!/usr/bin/env python3
"""Paper 2 (Hoard) analysis: summarise all four CSVs and produce plots.

Inputs (any subset may be missing; analyzer skips silently per benchmark):
  data/hoard/false_sharing.csv
  data/hoard/allocator_scalability.csv
  data/hoard/producer_consumer_blowup.csv
  data/hoard/mini_hoard_sim.csv

Outputs:
  data/hoard/<bench>_summary.csv
  plots/hoard/false_sharing_runtime.png
  plots/hoard/allocator_scalability_runtime.png
  plots/hoard/allocator_scalability_throughput.png
  plots/hoard/producer_consumer_memory_growth.png
  plots/hoard/mini_hoard_blowup_comparison.png
  data/hoard/hoard_findings.txt
"""

from __future__ import annotations

import datetime as dt
import re
import sys
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
import pandas as pd


EDLAB_HOST_PATTERN = re.compile(r"^elnux\d+(\.cs\.umass\.edu)?$|.*\.cs\.umass\.edu$")


def _row_is_edlab(row) -> bool:
    is_edlab = str(row.get("is_edlab", "")).strip().lower()
    if is_edlab == "true":
        return True
    if is_edlab == "false":
        return False
    host = str(row.get("host", "")).strip()
    return bool(host and EDLAB_HOST_PATTERN.match(host))


def edlab_provenance(df: pd.DataFrame | None) -> dict:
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


ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "data" / "hoard"
PLOTS = ROOT / "plots" / "hoard"

FS_CSV = DATA / "false_sharing.csv"
SCAL_CSV = DATA / "allocator_scalability.csv"
PCB_CSV = DATA / "producer_consumer_blowup.csv"
SIM_CSV = DATA / "mini_hoard_sim.csv"

FS_SUM = DATA / "false_sharing_summary.csv"
SCAL_SUM = DATA / "allocator_scalability_summary.csv"
PCB_SUM = DATA / "producer_consumer_blowup_summary.csv"
SIM_SUM = DATA / "mini_hoard_sim_summary.csv"

FS_PLOT = PLOTS / "false_sharing_runtime.png"
SCAL_RUN_PLOT = PLOTS / "allocator_scalability_runtime.png"
SCAL_TPUT_PLOT = PLOTS / "allocator_scalability_throughput.png"
PCB_PLOT = PLOTS / "producer_consumer_memory_growth.png"
SIM_PLOT = PLOTS / "mini_hoard_blowup_comparison.png"

FINDINGS = DATA / "hoard_findings.txt"


def load_csv(path: Path) -> pd.DataFrame | None:
    if not path.exists() or path.stat().st_size == 0:
        return None
    try:
        df = pd.read_csv(path)
    except pd.errors.EmptyDataError:
        return None
    if df.empty:
        return None
    return df


def stats_block(group: pd.DataFrame, value_col: str) -> pd.Series:
    s = group[value_col].astype(float)
    n = len(s)
    return pd.Series({
        f"n": n,
        f"{value_col}_mean": s.mean(),
        f"{value_col}_median": s.median(),
        f"{value_col}_std": s.std(ddof=1) if n > 1 else 0.0,
        f"{value_col}_min": s.min(),
        f"{value_col}_max": s.max(),
    })


# False sharing -------------------------------------------------------------

def summarize_false_sharing(df: pd.DataFrame) -> pd.DataFrame:
    keys = ["variant", "threads"]
    runtime = df.groupby(keys).apply(lambda g: stats_block(g, "seconds"), include_groups=False)
    tput = df.groupby(keys).apply(lambda g: stats_block(g, "ops_per_second"), include_groups=False)
    out = runtime.join(tput.drop(columns=["n"]))
    out = out.reset_index()
    # Padded improvement vs false_shared at each thread count.
    if "false_shared" in out["variant"].unique() and "padded" in out["variant"].unique():
        fs = out[out["variant"] == "false_shared"].set_index("threads")["seconds_mean"]
        pd_v = out[out["variant"] == "padded"].set_index("threads")["seconds_mean"]
        speedup = (fs / pd_v).rename("padded_speedup_vs_false_shared")
        out = out.merge(speedup, left_on="threads", right_index=True, how="left")
    return out.sort_values(["variant", "threads"])


def plot_false_sharing(summary: pd.DataFrame) -> None:
    fig, ax = plt.subplots(figsize=(9, 5))
    for variant, sub in summary.groupby("variant"):
        sub = sub.sort_values("threads")
        ax.plot(sub["threads"], sub["seconds_mean"], marker="o", linewidth=1.8, label=variant)
    ax.set_xlabel("Threads")
    ax.set_ylabel("Mean runtime (s)")
    ax.set_title("False-sharing benchmark runtime by variant")
    ax.grid(True, alpha=0.25)
    ax.legend()
    fig.tight_layout()
    fig.savefig(FS_PLOT, dpi=160)
    plt.close(fig)


# Allocator scalability ----------------------------------------------------

def summarize_scalability(df: pd.DataFrame) -> pd.DataFrame:
    keys = ["allocator", "variant", "threads", "object_size"]
    runtime = df.groupby(keys).apply(lambda g: stats_block(g, "seconds"), include_groups=False)
    tput = df.groupby(keys).apply(lambda g: stats_block(g, "ops_per_second"), include_groups=False)
    out = runtime.join(tput.drop(columns=["n"]))
    out = out.reset_index()
    # Scaling speedup vs single thread at the same (allocator, variant, size).
    base = out[out["threads"] == out["threads"].min()][
        ["allocator", "variant", "object_size", "ops_per_second_mean"]
    ].rename(columns={"ops_per_second_mean": "tput_at_min_threads"})
    out = out.merge(base, on=["allocator", "variant", "object_size"], how="left")
    out["throughput_speedup_vs_min_threads"] = (
        out["ops_per_second_mean"] / out["tput_at_min_threads"]
    )
    return out.sort_values(["variant", "allocator", "object_size", "threads"])


def plot_scalability(summary: pd.DataFrame) -> None:
    # Pick one variant + size combination per plot pane to keep things readable.
    if summary.empty:
        return
    variants = sorted(summary["variant"].unique())
    sizes = sorted(summary["object_size"].unique())

    def make_plot(value_col: str, ylabel: str, title: str, path: Path) -> None:
        fig, axes = plt.subplots(
            len(variants), len(sizes),
            figsize=(4.5 * len(sizes), 3.2 * len(variants)),
            squeeze=False,
        )
        for i, v in enumerate(variants):
            for j, sz in enumerate(sizes):
                ax = axes[i][j]
                sub = summary[(summary["variant"] == v) & (summary["object_size"] == sz)]
                for alloc, s2 in sub.groupby("allocator"):
                    s2 = s2.sort_values("threads")
                    ax.plot(s2["threads"], s2[value_col], marker="o", linewidth=1.6, label=alloc)
                ax.set_title(f"{v} obj={sz}")
                ax.grid(True, alpha=0.25)
                if i == len(variants) - 1:
                    ax.set_xlabel("Threads")
                if j == 0:
                    ax.set_ylabel(ylabel)
                if i == 0 and j == len(sizes) - 1:
                    ax.legend(fontsize=8, loc="best")
        fig.suptitle(title)
        fig.tight_layout(rect=[0, 0, 1, 0.96])
        fig.savefig(path, dpi=150)
        plt.close(fig)

    make_plot("seconds_mean", "Mean runtime (s)",
              "Allocator scalability runtime",
              SCAL_RUN_PLOT)
    make_plot("ops_per_second_mean", "Mean ops/sec",
              "Allocator scalability throughput",
              SCAL_TPUT_PLOT)


# Producer-consumer blowup -------------------------------------------------

def summarize_pcb(df: pd.DataFrame) -> pd.DataFrame:
    keys = ["allocator", "variant", "threads", "object_size"]
    rt = df.groupby(keys).apply(lambda g: stats_block(g, "seconds"), include_groups=False)
    tp = df.groupby(keys).apply(lambda g: stats_block(g, "ops_per_second"), include_groups=False)
    rs = df.groupby(keys).apply(lambda g: stats_block(g, "peak_rss_kb"), include_groups=False)
    out = rt.join(tp.drop(columns=["n"])).join(rs.drop(columns=["n"]))
    return out.reset_index().sort_values(keys)


def plot_pcb(summary: pd.DataFrame) -> None:
    if summary.empty:
        return
    variants = sorted(summary["variant"].unique())
    sizes = sorted(summary["object_size"].unique())
    fig, axes = plt.subplots(
        len(variants), len(sizes),
        figsize=(4.5 * len(sizes), 3.2 * len(variants)),
        squeeze=False,
    )
    any_rss = False
    for i, v in enumerate(variants):
        for j, sz in enumerate(sizes):
            ax = axes[i][j]
            sub = summary[(summary["variant"] == v) & (summary["object_size"] == sz)]
            for alloc, s2 in sub.groupby("allocator"):
                s2 = s2.sort_values("threads")
                rss = s2["peak_rss_kb_mean"].astype(float)
                if (rss > 0).any():
                    any_rss = True
                    ax.plot(s2["threads"], rss, marker="o", linewidth=1.6, label=alloc)
            ax.set_title(f"{v} obj={sz}")
            ax.grid(True, alpha=0.25)
            if i == len(variants) - 1:
                ax.set_xlabel("Threads")
            if j == 0:
                ax.set_ylabel("Mean peak RSS (kB)")
            if i == 0 and j == len(sizes) - 1:
                ax.legend(fontsize=8, loc="best")
    if not any_rss:
        # All RSS readings were -1 (non-Linux); annotate so plot is honest.
        fig.suptitle("Producer-consumer peak RSS (no RSS data; non-Linux host?)")
    else:
        fig.suptitle("Producer-consumer peak RSS by allocator and threads")
    fig.tight_layout(rect=[0, 0, 1, 0.96])
    fig.savefig(PCB_PLOT, dpi=150)
    plt.close(fig)


# Mini Hoard simulation ----------------------------------------------------

def summarize_sim(df: pd.DataFrame) -> pd.DataFrame:
    keys = ["strategy", "pattern", "processors"]
    blowup = df.groupby(keys).apply(lambda g: stats_block(g, "max_blowup"), include_groups=False)
    final = df.groupby(keys).apply(lambda g: stats_block(g, "final_blowup"), include_groups=False)
    out = blowup.join(final.drop(columns=["n"]))
    return out.reset_index().sort_values(keys)


def plot_sim(summary: pd.DataFrame) -> None:
    if summary.empty:
        return
    patterns = sorted(summary["pattern"].unique())
    fig, axes = plt.subplots(1, len(patterns),
                             figsize=(5 * len(patterns), 4.5),
                             squeeze=False)
    for j, p in enumerate(patterns):
        ax = axes[0][j]
        sub = summary[summary["pattern"] == p]
        for strategy, s2 in sub.groupby("strategy"):
            s2 = s2.sort_values("processors")
            ax.plot(s2["processors"], s2["max_blowup_mean"],
                    marker="o", linewidth=1.6, label=strategy)
        ax.set_yscale("symlog", linthresh=2)
        ax.set_xscale("symlog", linthresh=1)
        ax.axhline(1.0, color="black", linestyle="--", linewidth=1)
        ax.set_title(f"pattern: {p}")
        ax.set_xlabel("Processors")
        if j == 0:
            ax.set_ylabel("max_blowup (allocated/live, log)")
        ax.grid(True, which="both", alpha=0.25)
        if j == len(patterns) - 1:
            ax.legend(fontsize=8, loc="best")
    fig.suptitle("Mini Hoard simulation: blowup by strategy and pattern")
    fig.tight_layout(rect=[0, 0, 1, 0.93])
    fig.savefig(SIM_PLOT, dpi=150)
    plt.close(fig)


# Findings -----------------------------------------------------------------

def write_findings(parts: dict[str, dict]) -> None:
    lines = [
        "Hoard reproduction (Paper 2) findings",
        f"Generated: {dt.datetime.now().astimezone().isoformat()}",
        f"Inputs: {DATA}",
        "",
    ]
    is_smoke = any(p.get("rows", 0) < 30 for p in parts.values() if p)
    if is_smoke:
        lines.append("NOTE: at least one CSV has < 30 successful rows. Treat results as smoke-test, not full evidence.")
        lines.append("")

    # EdLab provenance summary.
    overall_final = True
    overall_any = False
    lines.append("EdLab provenance:")
    for label in ("false_sharing", "scalability", "pcb", "sim"):
        prov = (parts.get(label) or {}).get("provenance") or {"status": "missing", "n_rows": 0}
        lines.append(
            f"  {label}: status={prov.get('status', 'missing')} "
            f"n_rows={prov.get('n_rows', 0)} "
            f"n_edlab_rows={prov.get('n_edlab_rows', 0)} "
            f"has_is_edlab_col={prov.get('has_is_edlab_col', False)}"
        )
        s = prov.get("status", "missing")
        if s not in ("FINAL_EDLAB", "LEGACY_EDLAB"):
            overall_final = False
        if s != "missing":
            overall_any = True
    if not overall_any:
        lines.append("OVERALL VERDICT: NO_DATA. Run ./paper_hoard/run_all_hoard_edlab.sh on EdLab.")
    elif overall_final:
        lines.append("OVERALL VERDICT: FINAL_EDLAB_DATA.")
    else:
        lines.append("OVERALL VERDICT: PRELIMINARY. Some rows are non-EdLab or missing. Re-run on EdLab.")
    lines.append("")

    fs = parts.get("false_sharing")
    if fs and fs.get("summary") is not None and not fs["summary"].empty:
        s = fs["summary"]
        lines.append("False sharing")
        lines.append(f"  rows: {fs['rows']}")
        for variant in sorted(s["variant"].unique()):
            sub = s[s["variant"] == variant]
            tlist = sub["threads"].tolist()
            mlist = [f"{m:.4f}" for m in sub["seconds_mean"]]
            lines.append(f"  variant={variant}: threads={tlist} mean_seconds={mlist}")
        if "padded_speedup_vs_false_shared" in s.columns:
            spd = (
                s.dropna(subset=["padded_speedup_vs_false_shared"])
                  .drop_duplicates(subset=["threads"])
                  .sort_values("threads")
            )
            for _, row in spd.iterrows():
                lines.append(
                    f"  padded vs false_shared at {int(row['threads'])} threads: "
                    f"{row['padded_speedup_vs_false_shared']:.3f}x runtime improvement"
                )
        lines.append("")
    else:
        lines.append("False sharing: no rows.")
        lines.append("")

    sc = parts.get("scalability")
    if sc and sc.get("summary") is not None and not sc["summary"].empty:
        s = sc["summary"]
        lines.append("Allocator scalability")
        lines.append(f"  rows: {sc['rows']}")
        # Per-variant and size, list best allocator by ops_per_second_mean at max threads.
        per = s.copy()
        per["ops_per_second_mean"] = per["ops_per_second_mean"].astype(float)
        max_threads = int(per["threads"].max())
        best = (per[per["threads"] == max_threads]
                .sort_values("ops_per_second_mean", ascending=False)
                .groupby(["variant", "object_size"])
                .head(1))
        for _, row in best.iterrows():
            lines.append(
                f"  best @ {max_threads}T variant={row['variant']} size={int(row['object_size'])}: "
                f"{row['allocator']} mean_ops_per_sec={row['ops_per_second_mean']:.0f}"
            )
        lines.append("")
    else:
        lines.append("Allocator scalability: no rows.")
        lines.append("")

    pcb = parts.get("pcb")
    if pcb and pcb.get("summary") is not None and not pcb["summary"].empty:
        s = pcb["summary"]
        lines.append("Producer-consumer blowup")
        lines.append(f"  rows: {pcb['rows']}")
        any_rss = (s["peak_rss_kb_mean"].astype(float) > 0).any()
        if not any_rss:
            lines.append("  peak RSS unavailable (non-Linux host?). Compare runtime only.")
        else:
            grew = (s.sort_values("peak_rss_kb_mean", ascending=False)
                       [["allocator", "variant", "threads", "object_size", "peak_rss_kb_mean"]]
                       .head(5))
            lines.append("  highest peak RSS observations:")
            for _, row in grew.iterrows():
                lines.append(
                    f"    allocator={row['allocator']} variant={row['variant']} threads={int(row['threads'])} "
                    f"size={int(row['object_size'])} mean_peak_rss_kb={row['peak_rss_kb_mean']:.0f}"
                )
        lines.append("")
    else:
        lines.append("Producer-consumer blowup: no rows.")
        lines.append("")

    sim = parts.get("sim")
    if sim and sim.get("summary") is not None and not sim["summary"].empty:
        s = sim["summary"]
        lines.append("Mini Hoard simulation")
        lines.append(f"  rows: {sim['rows']}")
        for pattern in sorted(s["pattern"].unique()):
            sub = s[s["pattern"] == pattern]
            lines.append(f"  pattern={pattern}:")
            max_p = int(sub["processors"].max())
            tail = sub[sub["processors"] == max_p]
            for _, row in tail.iterrows():
                lines.append(
                    f"    strategy={row['strategy']} P={int(row['processors'])} "
                    f"max_blowup={row['max_blowup_mean']:.3f} final_blowup={row['final_blowup_mean']:.3f}"
                )
        lines.append("")
    else:
        lines.append("Mini Hoard simulation: no rows.")
        lines.append("")

    lines.append("Limitations:")
    lines.append("  - peak_rss_kb is Linux-only; macOS smoke runs report -1.")
    lines.append("  - Hoard / tcmalloc / jemalloc / mimalloc availability depends on third_party/install.")
    lines.append("  - Mini simulation is didactic, not a production allocator.")
    if is_smoke:
        lines.append("  - At least one CSV has fewer than 30 rows; full EdLab run is still required for the report.")

    FINDINGS.write_text("\n".join(lines) + "\n", encoding="utf-8")


# Main ---------------------------------------------------------------------

def main() -> int:
    DATA.mkdir(parents=True, exist_ok=True)
    PLOTS.mkdir(parents=True, exist_ok=True)

    parts: dict[str, dict] = {}

    # False sharing
    fs = load_csv(FS_CSV)
    if fs is not None:
        prov_fs = edlab_provenance(fs)
        fs = fs.dropna(subset=["seconds", "ops_per_second", "variant", "threads"])
        fs["seconds"] = fs["seconds"].astype(float)
        fs = fs[fs["seconds"] > 0]
        summary = summarize_false_sharing(fs)
        summary.to_csv(FS_SUM, index=False)
        plot_false_sharing(summary)
        parts["false_sharing"] = {"rows": len(fs), "summary": summary, "provenance": prov_fs}
        print(f"false_sharing: {len(fs)} rows ({prov_fs['status']}) -> {FS_SUM}, {FS_PLOT}")

    # Allocator scalability
    sc = load_csv(SCAL_CSV)
    if sc is not None:
        prov_sc = edlab_provenance(sc)
        sc = sc.dropna(subset=["seconds", "ops_per_second", "allocator", "variant", "threads", "object_size"])
        sc["seconds"] = sc["seconds"].astype(float)
        sc = sc[sc["seconds"] > 0]
        summary = summarize_scalability(sc)
        summary.to_csv(SCAL_SUM, index=False)
        plot_scalability(summary)
        parts["scalability"] = {"rows": len(sc), "summary": summary, "provenance": prov_sc}
        print(f"allocator_scalability: {len(sc)} rows ({prov_sc['status']}) -> {SCAL_SUM}, {SCAL_RUN_PLOT}, {SCAL_TPUT_PLOT}")

    # Producer-consumer blowup
    pcb = load_csv(PCB_CSV)
    if pcb is not None:
        prov_pcb = edlab_provenance(pcb)
        pcb = pcb.dropna(subset=["seconds", "ops_per_second", "allocator", "variant", "threads", "object_size"])
        pcb["seconds"] = pcb["seconds"].astype(float)
        pcb = pcb[pcb["seconds"] > 0]
        summary = summarize_pcb(pcb)
        summary.to_csv(PCB_SUM, index=False)
        plot_pcb(summary)
        parts["pcb"] = {"rows": len(pcb), "summary": summary, "provenance": prov_pcb}
        print(f"producer_consumer_blowup: {len(pcb)} rows ({prov_pcb['status']}) -> {PCB_SUM}, {PCB_PLOT}")

    # Mini Hoard simulation
    sim = load_csv(SIM_CSV)
    if sim is not None:
        prov_sim = edlab_provenance(sim)
        sim = sim.dropna(subset=["strategy", "pattern", "processors", "max_blowup", "final_blowup"])
        sim["max_blowup"] = sim["max_blowup"].astype(float)
        sim["final_blowup"] = sim["final_blowup"].astype(float)
        summary = summarize_sim(sim)
        summary.to_csv(SIM_SUM, index=False)
        plot_sim(summary)
        parts["sim"] = {"rows": len(sim), "summary": summary, "provenance": prov_sim}
        print(f"mini_hoard_sim: {len(sim)} rows ({prov_sim['status']}) -> {SIM_SUM}, {SIM_PLOT}")

    write_findings(parts)
    print(f"findings: {FINDINGS}")
    return 0 if parts else 1


if __name__ == "__main__":
    sys.exit(main())
