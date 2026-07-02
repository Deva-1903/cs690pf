# Optional: source-level mini causal profiler

**This directory is NOT the required Paper 1 reproduction.**

The required reproduction is the real Coz SQLite case study, implemented in
the parent directory (`paper_coz/`). See `paper_coz/README.md`.

The code in this folder is a small, self-contained source-level demonstration
of causal profiling ideas:

- progress points (`COZ_PROGRESS` analogue, an atomic counter incremented at named source points)
- virtual speedups (target-thread runs at full speed; other threads pay matching pauses)
- causal profiles (program speedup vs virtual speedup of a named region)

Use it for **conceptual understanding and pedagogical illustration only**. It
does not satisfy the project requirement of running real Coz on SQLite.

## Files

```
mini_causal_profiler.{h,cpp}   library
coz_progress.h, coz_common.h   helpers and macros
critical_path_demo.cpp         Figure 1-style two-thread example
pipeline_demo.cpp              4-stage pipeline with bottleneck
contention_demo.cpp            mutex vs atomic
sqlite_like_indirect_demo.cpp  tiny indirect calls, not real SQLite
Makefile                       g++ -std=c++17 -O2 -g
analyze_coz.py                 reads the mini CSVs, plots and findings
run_*_edlab.sh                 EdLab-only runners (gated by edlab_guard.sh)
run_all_coz_edlab.sh           driver
```

## Build/check only

```
make -C paper_coz/mini
```

## EdLab run (optional, supplementary)

```
REPS=30 SPEEDUPS="0 5 10 15 20 25 50 75 100" THREADS_LIST="1 2 4 8 16" \
    ./paper_coz/mini/run_all_coz_edlab.sh
python3 paper_coz/mini/analyze_coz.py
```

This writes optional outputs to `data/coz/mini/` and `plots/coz/mini/` (or
the legacy `data/coz/` if the run scripts have not been updated yet — see
the run scripts for current paths).

## Why this exists

The previous iteration of the task created this code as the "main" Paper 1
result. The assignment in `project.md` instead requires real Coz running on
the SQLite case study with a before/after fix and a `perf` comparison. We
kept the mini code because it is a useful explanatory artifact, but the
final report's Paper 1 numbers must come from the real Coz pipeline in
`paper_coz/`, not from this folder.
