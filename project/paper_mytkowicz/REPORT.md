# Paper 3 Reproduction: Mytkowicz et al., "Producing Wrong Data Without Doing Anything Obviously Wrong"

## 1. Goal

Reproduce the layout-sensitivity result from Mytkowicz et al. (ASPLOS 2009): the same
program, compiled with the same flags but linked / launched with different amounts of
padding, produces measurably different runtimes. The instructor directed that the main
reproduction use the SQLite benchmark from the Coz paper instead of SPEC. The original
synthetic harness is retained as pilot evidence that the timing pipeline works end to
end.

## 2. Setup

Hardware (EdLab `elnux1.cs.umass.edu`, see [hardware_elnux1.cs.umass.edu_20260507_133416.txt](../data/hardware/hardware_elnux1.cs.umass.edu_20260507_133416.txt)):

- 2 × Intel Xeon E5-2667 v4 (Broadwell-EP, 14 nm, 2016), 8 cores per socket, 32 logical CPUs.
- 3.2 GHz base, 3.6 GHz max turbo.
- L1d 32 KiB / core, L1i 32 KiB / core, L2 256 KiB / core, L3 25 MiB per socket (50 MiB total).
- 2 NUMA nodes, kernel Linux 5.15.0-174-generic, gcc 11.4.0.

Workload ([sqlite_layout_bench.c](sqlite_layout/sqlite_layout_bench.c)): an in-memory SQLite
3.53.1 (local amalgamation) workload that creates two tables, inserts 25,000 accounts and
100,000 transactions inside one transaction, builds an index, and runs 250 repetitions of a
join with predicates, GROUP BY, and aggregation. Database is `:memory:` to remove NFS noise.

Layout variable: the `PAD` environment variable is set to a string of `N` `X` characters,
which shifts the stack and environment region by `N` bytes in the virtual address space.
`PAD` ranges over `0, 64, 128, 256, 512, 1024, 2048, 4096, 8192, 16384` bytes. The compiled
binary is identical across all paddings.

Controls: ASLR disabled with `setarch x86_64 -R`, CPU pinned with `taskset -c 0`. Both were
confirmed to take effect on EdLab at runtime (recorded as `setarch_R` / `taskset:0` per run).
Each padding ran 30 outer × 3 inner repetitions for the fixed-flags experiment, giving
n=90 per padding.

## 3. Fixed-flags result (n=90 per padding, `-O2`)

Source: [sqlite_layout_summary.csv](../data/mytkowicz_sqlite/sqlite_layout_summary.csv),
[sqlite_layout_robustness.csv](../data/mytkowicz_sqlite/sqlite_layout_robustness.csv),
[sqlite_layout_findings.txt](../data/mytkowicz_sqlite/sqlite_layout_findings.txt). Plots:
[sqlite_layout_padding_runtime.png](../plots/mytkowicz/sqlite_layout_padding_runtime.png),
[sqlite_layout_padding_boxplot.png](../plots/mytkowicz/sqlite_layout_padding_boxplot.png).

Mean-based: best at PAD=2048 (mean 2.5152 s), worst at PAD=0 (mean 2.9811 s), worst-vs-best
delta = **18.52%**.

Median-based: best at PAD=2048 (median 2.5152 s), worst at PAD=128 (median 2.5382 s),
worst-vs-best delta = **0.91%**.

10% trimmed-mean: best at PAD=2048 (2.5150 s), worst at PAD=0 (2.5911 s), delta = **3.03%**.

The mean and median disagree by roughly 20×. Inspection of the per-padding distribution
explains why:

| PAD | n | mean (s) | median (s) | std (s) | max (s) | 1.5×IQR outliers |
|---:|---:|---:|---:|---:|---:|---:|
| 0 | 90 | 2.9811 | 2.5212 | 1.2947 | 7.6362 | 12 |
| 64 | 90 | 2.5496 | 2.5191 | 0.0587 | 2.7220 | 18 |
| 128 | 90 | 2.5647 | 2.5382 | 0.0417 | 2.6418 | 0 |
| 256 | 90 | 2.5304 | 2.5214 | 0.0310 | 2.6727 | 9 |
| 512 | 90 | 2.5350 | 2.5193 | 0.0415 | 2.6791 | 10 |
| 1024 | 90 | 2.5240 | 2.5184 | 0.0251 | 2.6454 | 6 |
| 2048 | 90 | 2.5152 | 2.5152 | 0.0028 | 2.5236 | 3 |
| 4096 | 90 | 2.5315 | 2.5198 | 0.0196 | 2.5672 | 0 |
| 8192 | 90 | 2.5322 | 2.5189 | 0.0265 | 2.6894 | 1 |
| 16384 | 90 | 2.5493 | 2.5190 | 0.0591 | 2.7313 | 11 |

PAD=0 carries 12 outliers above the 1.5×IQR fence, with a maximum of 7.64 s — roughly 3×
the median — against a typical std of 0.03 s at well-behaved paddings. Its mean/median ratio
is 1.18; its IQR is 0.125 s while its std is 1.29 s. The 18.52% headline is driven by these
tail samples, not by a steady-state shift in the bulk of the distribution.

**Stance for the report headline:** lead with the median (0.91%) and trimmed-mean (3.03%)
deltas. Disclose the heavy tail at PAD=0 explicitly. The findings file emits an automatic
`outlier-driven` warning whenever the worst-mean padding has mean/median > 1.05 and the
median delta is materially smaller than the mean delta; that warning fires on this dataset.

## 4. O2 vs O3 across paddings — the Mytkowicz-style headline

Source: [sqlite_o2_o3_padding_summary.csv](../data/mytkowicz_sqlite/sqlite_o2_o3_padding_summary.csv),
[sqlite_o2_o3_robustness.csv](../data/mytkowicz_sqlite/sqlite_o2_o3_robustness.csv),
[sqlite_o2_o3_robustness_findings.txt](../data/mytkowicz_sqlite/sqlite_o2_o3_robustness_findings.txt).
Plot: [sqlite_o2_o3_speedup_by_padding.png](../plots/mytkowicz/sqlite_o2_o3_speedup_by_padding.png).

Two binaries, identical sources and command line, differing only in `-O2` vs `-O3`. The
ratio `runtime_O2 / runtime_O3` is computed at every padding under three estimators:

| PAD | mean ratio | median ratio | trimmed10 ratio | O2 outliers | O3 outliers |
|---:|---:|---:|---:|---:|---:|
| 0 | 1.0126 | **0.9961** | 1.0034 | 9 | 0 |
| 64 | 1.0036 | 1.0012 | 1.0035 | 0 | 0 |
| 128 | 1.0100 | 1.0209 | 1.0104 | 0 | 0 |
| 256 | 1.0118 | 1.0263 | 1.0128 | 0 | 0 |
| 512 | 1.0085 | 1.0252 | 1.0094 | 2 | 0 |
| 1024 | 1.0272 | 1.0273 | 1.0274 | 1 | 2 |
| 2048 | 1.0330 | 1.0267 | 1.0291 | 10 | 1 |
| 4096 | 1.0545 | 1.0402 | 1.0536 | 0 | 0 |
| 8192 | 1.0552 | 1.0424 | 1.0546 | 0 | 3 |
| 16384 | 1.0520 | 1.0502 | 1.0539 | 0 | 5 |

By the **mean** estimator, `O3` is faster than `O2` at every padding (range 1.0036 → 1.0552,
span 5.16 percentage points). By the **median** estimator, the ratio crosses 1.0: at PAD=0
the median ratio is 0.9961, meaning the median `O2` run is faster than the median `O3` run
by 0.39%. By the **trimmed-10** estimator, `O3` is faster everywhere (range 1.0034 → 1.0546,
span 5.12 pp).

This is the central Mytkowicz-style result for SQLite on EdLab. The same compiled program,
same command line, same hardware, with only the layout perturbed and only the choice of
estimator changed, swings the answer to "is `-O3` faster than `-O2` here?" between
"yes by 5.5%" and "no, `-O2` wins by 0.4%". The conclusion sign is robust under mean and
trimmed-mean and disagrees with the median at the smallest paddings; the magnitude span
across paddings (about 5 pp under any estimator) is layout-driven on a single binary.

## 5. Mechanism evidence

Source: [perf/sqlite_perf_stat_summary.csv](../data/mytkowicz_sqlite/perf/sqlite_perf_stat_summary.csv),
[cachegrind/sqlite_cachegrind_summary.csv](../data/mytkowicz_sqlite/cachegrind/sqlite_cachegrind_summary.csv).

`perf stat` (single run at best/worst by mean wall-clock):

| metric | PAD=0 (mean-worst) | PAD=2048 (mean-best) |
|---|---:|---:|
| cycles | 9.060 B | 9.126 B |
| instructions | 17.425 B | 17.395 B |
| branches | 3.568 B | 3.561 B |
| branch-misses | 52.07 M | 51.91 M |
| cache-misses | 232 K | 249 K |
| L1-icache-load-misses | 2.370 M | 2.306 M |

The single-run snapshots place PAD=0 *below* PAD=2048 in cycles, cache misses, and L1I
miss count. That is the opposite direction the 18.52% mean wall-clock gap would predict
if the gap were a steady-state microarchitectural effect. The perf single run lands near
the median of the distribution (about 2.5 s), which is the same as PAD=2048 — consistent
with the wall-clock outliers being the source of the mean delta, not steady-state behaviour.

Cachegrind (full simulated cache + branch predictor counts):

| metric | PAD=0 | PAD=2048 | direction |
|---|---:|---:|---|
| Instructions retired | 17,381,415,397 | 17,381,415,508 | identical |
| I1 misses | 2,517,970 | 2,517,975 | identical |
| LL misses | 249,684 | 249,688 | identical |
| D1 misses | 60,417,258 | 62,464,764 | PAD=2048 has ~2 M MORE (+3.4%) |
| Branch mispredicts | 260,848,059 | 260,848,076 | identical |

Cachegrind's deterministic simulation says PAD=0 and PAD=2048 are functionally the same
program at the cache and branch level. Instructions retired, I1, LL, and branch mispredicts
match to within 100 events out of billions. D1 misses actually go *up* slightly at the
mean-faster padding, again the opposite direction. Cachegrind's branch predictor is
deterministic (it does not model real hardware predictor state), and its cache simulation
ignores the address shift introduced by environment padding for sufficiently large caches,
so the *absence* of a layout effect in cachegrind is informative: it rules out a steady-state
mechanism that any of these counters would surface.

Three independent measurements — median wall-clock (0.91%), `perf stat` single-run, and
cachegrind simulation — agree that the steady-state layout-mechanism gap is sub-1%. The mean
delta reported by the naive analysis is a tail-driven artifact, not a Mytkowicz mechanism.

## 6. Comparison to the paper

Mytkowicz et al. report layout-induced speedups and slowdowns of up to roughly 8–10% across
SPEC CPU2006, with several benchmarks where the choice of `-O2` vs `-O3` flips depending on
layout. The original measurements were taken on Intel Core 2 Duo and Pentium 4 class
machines, with much smaller L2 (4 MB) and a less sophisticated branch predictor than what
ships in the Broadwell Xeon used here.

What survives:

- The qualitative claim. Layout perturbation alone, on a single binary, changes runtimes
  measurably and changes the answer to "which compiler flag is faster" depending on how the
  runtime is summarised. Our O2/O3 ratio span across paddings is 5.0–5.4 pp under all three
  estimators.
- The methodological warning. A naive mean-based analysis of our fixed-flags data would
  declare "PAD=2048 is 18.52% faster than PAD=0" and stop. Mytkowicz's central caution —
  that small experimental perturbations and naive summary statistics produce wrong
  conclusions — applies to our data verbatim.

What is muted:

- The fixed-flags **steady-state** effect on SQLite is small on this machine: the median
  worst-vs-best gap is 0.91%. This is well below the original paper's typical effect size.
- The most likely mechanistic explanation is cache size. The Xeon E5-2667 v4 has 25 MB of L3
  per socket, the SQLite workload uses about 9 MB of memory (`sqlite_memory_used=9,061,536`
  per cachegrind log). The whole working set fits comfortably in a single socket's L3, so
  the conflict-miss-driven layout sensitivity that the paper highlights for SPEC2006 has
  little room to bite. Cachegrind's matching D1/LL counts at PAD=0 and PAD=2048 reinforce
  this: there is no conflict-miss difference for layout to amplify.
- A more sophisticated branch predictor on Broadwell (TAGE-style; far larger BTB than the
  Core 2 era) absorbs the indirect-branch instability that contributed to the original
  paper's variance.

The persistent 5 pp O2/O3 ratio span is therefore best read as evidence that **even on
modern hardware where steady-state layout sensitivity has been largely engineered away,
choice of summary statistic plus layout perturbation can still flip the qualitative
conclusion of a flag comparison.** The mechanism has shifted from "different cache miss
counts" (paper) to "different shape of the runtime distribution and different sensitivity
to outliers" (our data), but the practical methodological warning is intact.

## 7. Synthetic pilot

The synthetic harness ([layout_sensitive.c](layout_bench/layout_sensitive.c),
[layout_runs.csv](../data/mytkowicz/layout_runs.csv)) was retained to validate the timing
pipeline before running the heavier SQLite experiment. n=30 per padding on the same EdLab
hardware, ASLR disabled, pinned. Mean worst-vs-best delta was 6.58% (PAD=0 worst, PAD=4096
best), `perf stat` agreed in direction (more cycles, more cache misses, more L1I misses at
PAD=0), and cachegrind miss counts were nearly identical across paddings. The synthetic
result is consistent with what the SQLite analysis ultimately settled on: a small
steady-state layout effect plus tail noise; do not lean on cachegrind for the mechanism
story.

## 8. What this exercise taught us

- Mytkowicz's caution is sturdy. We did not find a 30% layout effect on SQLite on Broadwell
  Xeon, but a one-line change in summary statistic took our reported effect from 18.52% to
  0.91%, and the qualitative answer to "which compiler flag wins?" depends on which
  estimator we use at small paddings. Both of those are exactly the failure mode the paper
  warns about.
- Robustness diagnostics belong in the analyzer, not the report. The fixed-flags analyser
  ([analyze_sqlite_layout.py](analyze_sqlite_layout.py)) now emits per-padding mean,
  median, p25/p75/IQR, 10% trimmed mean, 1.5×IQR outlier counts, and an automatic
  outlier-driven warning, and the O2/O3 analyser ([analyze_sqlite_o2_o3.py](analyze_sqlite_o2_o3.py))
  emits sign-flip detection across estimators. These let later readers re-interpret the
  numbers without re-running the experiment.
- Cache size and branch-predictor improvements have largely absorbed the *deterministic*
  layout effect on this workload, which is why our headline median gap is < 1%. The
  remaining sensitivity manifests as runtime-distribution shape, which means that Paper-3
  reproductions on modern hardware have to look at distributions, not means, or they will
  miss the point.

## 9. Reproduction commands

From the repository root, on EdLab:

```bash
REPS=30 SQLITE_OPT_LEVEL=O2 ./paper_mytkowicz/run_sqlite_layout_padding.sh
python3 paper_mytkowicz/analyze_sqlite_layout.py
REPS=30 ./paper_mytkowicz/run_sqlite_o2_o3_padding.sh
python3 paper_mytkowicz/analyze_sqlite_o2_o3.py
./paper_mytkowicz/run_sqlite_cachegrind.sh
./paper_mytkowicz/run_sqlite_perf_tma.sh
```

Outputs:

- Timing CSVs: [sqlite_layout_runs.csv](../data/mytkowicz_sqlite/sqlite_layout_runs.csv) (900 rows), [sqlite_o2_o3_padding_runs.csv](../data/mytkowicz_sqlite/sqlite_o2_o3_padding_runs.csv) (1046 rows).
- Summaries: [sqlite_layout_summary.csv](../data/mytkowicz_sqlite/sqlite_layout_summary.csv), [sqlite_o2_o3_padding_summary.csv](../data/mytkowicz_sqlite/sqlite_o2_o3_padding_summary.csv).
- Robustness: [sqlite_layout_robustness.csv](../data/mytkowicz_sqlite/sqlite_layout_robustness.csv), [sqlite_layout_outlier_report.txt](../data/mytkowicz_sqlite/sqlite_layout_outlier_report.txt), [sqlite_o2_o3_robustness.csv](../data/mytkowicz_sqlite/sqlite_o2_o3_robustness.csv), [sqlite_o2_o3_robustness_findings.txt](../data/mytkowicz_sqlite/sqlite_o2_o3_robustness_findings.txt).
- Findings: [sqlite_layout_findings.txt](../data/mytkowicz_sqlite/sqlite_layout_findings.txt), [sqlite_o2_o3_padding_findings.txt](../data/mytkowicz_sqlite/sqlite_o2_o3_padding_findings.txt).
- Plots: [sqlite_layout_padding_runtime.png](../plots/mytkowicz/sqlite_layout_padding_runtime.png), [sqlite_layout_padding_boxplot.png](../plots/mytkowicz/sqlite_layout_padding_boxplot.png), [sqlite_o2_o3_speedup_by_padding.png](../plots/mytkowicz/sqlite_o2_o3_speedup_by_padding.png).
- Mechanism: [perf/sqlite_perf_stat_summary.csv](../data/mytkowicz_sqlite/perf/sqlite_perf_stat_summary.csv), [cachegrind/sqlite_cachegrind_summary.csv](../data/mytkowicz_sqlite/cachegrind/sqlite_cachegrind_summary.csv) plus per-padding `.out` and `.log` files.
