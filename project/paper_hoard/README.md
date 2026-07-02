# Paper 2: Hoard reproduction

A reproducible artifact for the four core claims of Berger, McKinley, Blumofe & Wilson, "Hoard: A Scalable Memory Allocator for Multithreaded Applications" (ASPLOS 2000):

1. **Allocator-induced false sharing.** Adjacent small allocations across threads can share a cache line and cause cache-line bouncing.
2. **Scalability.** Allocators that serialize on a single global heap do not scale; allocators with per-processor heaps reduce contention.
3. **Producer-consumer blowup.** When one thread allocates and another frees, naive private-heap allocators can grow memory without bound.
4. **Bounded blowup via per-processor heaps + global heap + threshold transfer.** Hoard combines per-processor heaps with a global heap; when a per-processor heap's free-bytes exceed a threshold, mostly-empty superblocks are returned to the global heap. This keeps memory reusable across processors.

## Layout

```
paper_hoard/
  README.md                            # this file
  Makefile                             # builds 4 C++17 binaries
  common.h                             # shared headers (timing, RSS, args, kv emit)
  metadata.sh                          # bash helpers (host, CPU, allocators, taskset)

  false_sharing_bench.cpp              # claim 1
  allocator_scalability_bench.cpp      # claim 2 (LD_PRELOAD-pluggable)
  producer_consumer_blowup_bench.cpp   # claim 3 (with peak RSS)
  mini_hoard_sim.cpp                   # claim 4 (didactic simulation)

  run_false_sharing.sh
  run_allocator_scalability.sh
  run_producer_consumer_blowup.sh
  run_mini_hoard_sim.sh
  run_all_hoard.sh                     # builds + runs all four + analyzer

  analyze_hoard.py                     # pandas + matplotlib

  benchmarks/                          # legacy C sources, retained for reference
  setup_allocators.sh                  # legacy: builds jemalloc/mimalloc/Hoard
  run_perf_c2c.sh                      # legacy: optional perf c2c capture
```

## Build

```bash
make -C paper_hoard
```

Default flags: `-std=c++17 -O2 -Wall -Wextra -pthread`.

## Smoke test (any machine)

The exact commands the artifact ships with for a fast smoke run:

```bash
REPS=2 THREADS_LIST="1 2" ITERATIONS=100000 ./paper_hoard/run_false_sharing.sh
REPS=2 THREADS_LIST="1 2" OPS_PER_THREAD=10000 OBJECT_SIZES="64" \
    ./paper_hoard/run_allocator_scalability.sh
REPS=2 THREADS_LIST="1 2" OPS_PER_THREAD=10000 OBJECT_SIZES="64" \
    ./paper_hoard/run_producer_consumer_blowup.sh
REPS=2 PROCESSORS_LIST="1 2 4" STEPS=1000 \
    ./paper_hoard/run_mini_hoard_sim.sh
python3 paper_hoard/analyze_hoard.py
```

## Full run (EdLab)

```bash
./paper_hoard/run_all_hoard.sh
```

Defaults are tuned for a multi-core box: `REPS=10`, thread counts up to physical cores, object sizes `64 256 1024`, `OPS_PER_THREAD=200000` for scalability, `100000` for blowup, `STEPS=20000` for the simulator.

## Allocator selection (LD_PRELOAD)

`run_allocator_scalability.sh` and `run_producer_consumer_blowup.sh` always run the system allocator and *additionally* run any of these that are detected:

- `JEMALLOC_LIB` env var, or `third_party/install/jemalloc/lib/libjemalloc.so*`
- `TCMALLOC_LIB` env var
- `MIMALLOC_LIB` env var, or `third_party/install/mimalloc/.../libmimalloc.so*`
- `HOARD_LIB` env var, or `third_party/install/hoard/.../libhoard.so*`

If none are present, the artifact still produces valid claim-1, claim-3, and claim-4 results from the system allocator alone, plus the simulation. The legacy `setup_allocators.sh` builds jemalloc/mimalloc/Hoard from source under `third_party/install/`.

## Outputs

CSVs (one row per repetition):

- `data/hoard/false_sharing.csv`
- `data/hoard/allocator_scalability.csv`
- `data/hoard/producer_consumer_blowup.csv`
- `data/hoard/mini_hoard_sim.csv`

Summaries (one row per group):

- `data/hoard/false_sharing_summary.csv`
- `data/hoard/allocator_scalability_summary.csv`
- `data/hoard/producer_consumer_blowup_summary.csv`
- `data/hoard/mini_hoard_sim_summary.csv`

Plots:

- `plots/hoard/false_sharing_runtime.png`
- `plots/hoard/allocator_scalability_runtime.png`
- `plots/hoard/allocator_scalability_throughput.png`
- `plots/hoard/producer_consumer_memory_growth.png`
- `plots/hoard/mini_hoard_blowup_comparison.png`

Findings: `data/hoard/hoard_findings.txt`. Includes a "smoke test" warning when any CSV has < 30 successful rows.

## Limitations

- `peak_rss_kb` is captured from `/proc/self/status`. On macOS smoke runs it is recorded as `-1`; the analyzer detects this and prints a clear note instead of plotting bogus values.
- The mini Hoard simulation is single-process and accountancy-only. It models the *organizational* argument of the paper (where bytes go, what each strategy reuses or wastes) and is not a substitute for a real Hoard binary.
- Hoard / tcmalloc availability depends on local builds. Missing allocators are skipped, not faked.
