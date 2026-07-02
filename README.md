# CS 690PF — Performance Engineering

Coursework and final project for **CS 690PF (Performance Engineering)** at UMass Amherst.
All experiments were collected on the UMass **EdLab** machines (28-core Broadwell Linux
servers, no root access) using Linux `perf` for hardware-counter measurements.

## Repository layout

| Folder | Topic |
| --- | --- |
| [`assignment-0/`](assignment-0/) | Cache locality & memory access patterns |
| [`assignment-1/`](assignment-1/) | Matrix multiplication optimization (reorder, unroll, blocking, threads) |
| [`assignment-2/`](assignment-2/) | Advanced matmul: SIMD vectorization, cache-aware & register-aware kernels |
| [`project/`](project/) | Reproducing three classic papers: Coz, Hoard, and Mytkowicz et al. |

Each folder keeps its own source code, raw `perf` data, plots, and write-up/report.

---

## Assignment 0 — Cache Locality Warm-up

**Goal:** measure how memory access patterns interact with the cache hierarchy.

**What was done:**
- Implemented three array-traversal patterns in [`warmup.cpp`](assignment-0/warmup.cpp):
  **sequential** (`a[i]`), **strided** (`a[i*stride]`, swept over powers of two), and
  **random** (`a[rnd[i]]` with a shuffled index vector).
- Normalized total program time down to **time per single access** by fixing the total
  number of accesses and iterating over each array size as many times as needed.
- Collected two datasets on EdLab with `perf`:
  - [`access_time_data.csv`](assignment-0/access_time_data.csv) — runtime per access vs. array size for all three patterns.
  - [`cache_miss_data.csv`](assignment-0/cache_miss_data.csv) — L1/L2/L3 misses vs. execution time for the strided sweep.
- Wrote [`collect_data.py`](assignment-0/collect_data.py) and [`plot_results.py`](assignment-0/plot_results.py) to run the sweeps and produce the plots.

**Findings:** random access is slowest and sequential fastest (hardware prefetching +
spatial locality). The access-time-vs-size curve shows clear "knees" where the working set
spills out of L1, then L2, then L3 — used to back out the effective cache sizes. Larger
strides monotonically increase cache-miss rate as each cache line is used less fully.
See [`deva_compsci690pf_assignment0.pdf`](assignment-0/deva_compsci690pf_assignment0.pdf) and the four PNG plots.

---

## Assignment 1 — Matrix Multiplication Optimization

**Goal:** take a naive `768×768` C++ matmul and optimize it step by step, measuring
runtime, L1/L3 cache-miss rate, TLB misses, and CPU utilization at each stage
(3 runs per configuration). Full write-up: [`ANALYSIS_REPORT.md`](assignment-1/ANALYSIS_REPORT.md).

**What was implemented** (one file per optimization):

| Stage | File | Time (ms) | Speedup vs naive |
| --- | --- | --- | --- |
| Naive baseline (i,j,k) | [`naive.cpp`](assignment-1/naive.cpp) | 2916.7 | 1.0× |
| NumPy / BLAS reference | [`matmul_numpy.py`](assignment-1/matmul_numpy.py) | 970.7 | 3.0× |
| Loop reorder (i,k,j) | [`reordered.cpp`](assignment-1/reordered.cpp) | 847.9 | 3.4× |
| Loop unrolling (best = u32) | [`unrolled.cpp`](assignment-1/unrolled.cpp) | 648.1 | 4.5× |
| Cache blocking (best = B64) | [`blocking.cpp`](assignment-1/blocking.cpp) | 858.5 | 3.4× |
| Multithreading (8 threads, OpenMP) | [`multithreading.cpp`](assignment-1/multithreading.cpp) | 176.1 | **16.6×** |

**Key results & analysis:**
- **Loop reordering** cut L1 miss rate from ~50% to ~6% by making the inner loop stream
  B row-sequentially while keeping `A[i,k]` in a register.
- **Unrolling** was swept u2→u64; u32 was optimal (648 ms) — beyond that, instruction-cache
  pressure causes regression.
- **Blocking** was swept B8→B128; B64 best. A three-tile L1 model predicts B≈36 and an L2
  model B≈104 — the measured optimum (64) sits between the two bounds, consistent with reuse
  across multiple cache levels.
- **Multithreading** scaled well through 4 threads (near-ideal ~1.9× per doubling) then
  fell to 1.41× for 4→8, attributed to OpenMP overhead, shared-cache/memory pressure
  (L3 miss % jumps at T8), imperfect CPU utilization, and Amdahl-style serial costs.
- Best overall configuration: **8-thread kernel, 16.56× over the naive baseline.**

---

## Assignment 2 — Advanced Matrix Multiplication

**Goal:** push a single-thread matmul toward peak FLOPs using SIMD and a cache/register
blocking hierarchy, verifying each step against the generated assembly and `perf` counters.
Report: [`690PF_Assisgnment_2_report.pdf`](assignment-2/690PF_Assisgnment_2_report.pdf).

**What was implemented** (each in its own file, timings from [`results/`](assignment-2/results)):

| Stage | File | Time (s) | Speedup |
| --- | --- | --- | --- |
| Clean baseline (reorder + B64 blocking) | [`start.cpp`](assignment-2/start.cpp) | 0.647 | 1.0× |
| Compiler auto-vectorized baseline | (auto-vec build) | 0.327 | 1.98× |
| **Manual AVX** (256-bit `__m256` intrinsics) | [`vectorized.cpp`](assignment-2/vectorized.cpp) | 0.320 | 2.02× |
| **Cache-aware** (Kc/Mc/Nc tiling to L1/L2/L3) | [`cache.cpp`](assignment-2/cache.cpp) | 0.250 | 2.59× |
| **Register-aware** micro-kernel (Mr×Nr in YMM) | [`reg.cpp`](assignment-2/reg.cpp) | 0.188 | **3.44×** |

**Key results & analysis:**
- **Manual AVX** hand-vectorized the inner loop with `_mm256_*` FMA intrinsics, matching and
  slightly beating the compiler's auto-vectorization (0.320 s vs 0.327 s).
- **Cache-aware** replaced the fixed block with `Kc/Mc/Nc` panels sized to the measured L1/L2/L3
  capacities, driving LLC-load-misses to ~0% (the higher *L1* miss % is expected — the kernel
  now streams larger panels).
- **Register-aware** added an `Mr×Nr` micro-kernel that keeps accumulators resident in the YMM
  register file, cutting L1 traffic and reaching **3.44× over the clean baseline**. Register
  utilization was confirmed by inspecting the emitted assembly for `ymm` usage.

---

## Project — Reproducing Classic Performance Results

Reproduction study of three landmark systems papers on modern EdLab hardware, with a
statistically-treated harness (multiple runs, confidence intervals, ASLR/CPU-pin control).
Full 6-page report: [`report/690pf_report.pdf`](project/report/690pf_report.pdf) · reproduction
scripts in [`scripts/`](project/scripts) · raw data in [`data/`](project/data) · figures in [`plots/`](project/plots).
Allocators (`coz`, `hoard`, `jemalloc`, `mimalloc`) were all **built from source** since EdLab has no `sudo`.

### Paper 1 — Coz (causal profiling), SQLite case study — *partial reproduction*
Built real Coz from source, built the SQLite case-study benchmark with progress points, and
ran the full before/after harness on EdLab (n=30, 240 timing rows). The manual
indirect→direct call patch was **not finalized in time**, so the "after" build is
byte-identical to "before"; the collected rows measure run-to-run noise rather than the Coz
fix, and are **not** quoted as a Coz result. Verdict: `blocked_with_explanation` — reported
honestly rather than over-claimed. See [`paper_coz/`](project/paper_coz).

### Paper 2 — Hoard allocator (false sharing & scalability) — *reproduced*
Ran scalability and false-sharing benchmarks comparing **glibc ptmalloc2, Hoard, jemalloc,
and mimalloc** across 1–32 threads, using `perf c2c` to inspect cache-line sharing.
**Finding:** Hoard's *mechanism* survives, but its historical advantage has been absorbed by
modern allocators — jemalloc/mimalloc lead glibc by ~3.6× at 1 thread, shrinking to ~1.7× at
32 threads as glibc's own per-thread arenas kick in. The magnitude is far smaller than the
2000s-era paper. See [`paper_hoard/`](project/paper_hoard).

### Paper 3 — Mytkowicz et al. (measurement bias / layout sensitivity) — *reproduced*
Built a harness varying link/environment padding with ASLR disabled (`setarch -R`) and CPU
pinning (`taskset`), using Cachegrind and TMA to explain the mechanism.
**Finding:** the layout effect is real but small on Broadwell — worst-vs-best padding shifts
SQLite runtime by **~6.6%** (single-digit percent), versus the tens-of-percent the original
reports, and the headline depends sharply on whether you use a mean, median, or trimmed-mean
estimator. See [`paper_mytkowicz/`](project/paper_mytkowicz) (a microbenchmark and a SQLite variant).

### Cross-cutting conclusion
Two of three mechanisms (Hoard, Mytkowicz) still reproduce on modern hardware, but their
**magnitudes have shrunk dramatically** as caches grew and allocators improved — a concrete
lesson in the durability (and fragility) of performance-engineering results, and in reporting
reproductions honestly, including the one that didn't fully land.
