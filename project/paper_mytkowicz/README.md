# Mytkowicz et al. Layout Sensitivity Reproduction

Instructor update: the main Paper 3 reproduction should use the SQLite benchmark from the Coz paper instead of SPEC. The original synthetic benchmark remains useful as a pilot/harness validation, but the SQLite path is now the primary Mytkowicz result.

## Main SQLite Benchmark

```bash
./paper_mytkowicz/run_sqlite_layout_padding.sh
./paper_mytkowicz/analyze_sqlite_layout.py
./paper_mytkowicz/run_sqlite_cachegrind.sh
./paper_mytkowicz/run_sqlite_perf_tma.sh
```

The SQLite benchmark builds against a local SQLite amalgamation by default and uses an in-memory `:memory:` database. It creates tables, inserts deterministic rows inside a transaction, creates indexes, and runs repeated join/aggregation queries. The same compiled binary and flags are used across all `PAD` sizes.

The main fixed-flags run uses one binary and varies only `PAD`:

```bash
REPS=30 SQLITE_OPT_LEVEL=O2 ./paper_mytkowicz/run_sqlite_layout_padding.sh
./paper_mytkowicz/analyze_sqlite_layout.py
```

For faithfulness to the Mytkowicz paper, the optional O2/O3 runner builds two fixed binaries:

- `sqlite_layout_bench_O2` with `-O2`
- `sqlite_layout_bench_O3` with `-O3`

Each padding condition is run against both binaries, and analysis computes `runtime_O2 / runtime_O3` for every padding:

```bash
REPS=30 ./paper_mytkowicz/run_sqlite_o2_o3_padding.sh
./paper_mytkowicz/analyze_sqlite_o2_o3.py
```

Outputs:

- Raw CSV: `data/mytkowicz_sqlite/sqlite_layout_runs.csv`
- Summary CSV: `data/mytkowicz_sqlite/sqlite_layout_summary.csv`
- O2/O3 runs CSV: `data/mytkowicz_sqlite/sqlite_o2_o3_padding_runs.csv`
- O2/O3 summary CSV: `data/mytkowicz_sqlite/sqlite_o2_o3_padding_summary.csv`
- Findings: `data/mytkowicz_sqlite/sqlite_layout_findings.txt`
- Plot: `plots/mytkowicz/sqlite_layout_padding_runtime.png`
- O2/O3 ratio plot: `plots/mytkowicz/sqlite_o2_o3_speedup_by_padding.png`
- Cachegrind: `data/mytkowicz_sqlite/cachegrind/`
- perf stat: `data/mytkowicz_sqlite/perf/`

## Synthetic Pilot Benchmark

The original synthetic benchmark creates a small, controllable reproduction of layout sensitivity. The compiled benchmark is fixed; the experiment varies only the size of the `PAD` environment variable. Keep it as pilot evidence that the harness works, not as the main Paper 3 result.

## Pilot: What Changes

The benchmark uses:

- A stack-resident hot array.
- A global hot array.
- Strided accesses that make cache-set placement matter.

Changing `PAD` can move stack/environment addresses while leaving the binary unchanged. On machines where ASLR can be disabled with `setarch $(uname -m) -R`, the effect should be more repeatable. If ASLR cannot be disabled, the script records that limitation.

## Run

```bash
./paper_mytkowicz/run_layout_padding.sh
./paper_mytkowicz/analyze_layout.py
```

Defaults:

- Padding sizes: `0 64 128 256 512 1024 2048 4096 8192 16384`
- Repetitions per padding: `30`
- Benchmark iterations per run: `20000000`

Useful overrides:

```bash
PADDINGS="0 4096 8192" REPS=30 BENCH_ITERS=10000000 ./paper_mytkowicz/run_layout_padding.sh
```

## Optional Mechanism Evidence

```bash
./paper_mytkowicz/run_cachegrind.sh
./paper_mytkowicz/run_perf_tma.sh
```

These scripts are best-effort. If `valgrind` or `perf` is missing or blocked, they save the exact limitation under `data/mytkowicz/`.
