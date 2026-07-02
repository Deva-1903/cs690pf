# Paper 1 (Coz) — SQLite case study reproduction

Required reproduction per `project.md`:

> Reproduce the SQLite case study from the Coz paper. Locate the progress
> point and the critical line/function Coz identifies, implement the fix,
> measure before/after speedup, compare against Coz prediction, and
> compare against `perf record`.

## What this directory contains

```
paper_coz/
  build_coz_from_source.sh             clones+builds Coz under third_party/install/coz
  build_sqlite_case_study.sh           fetches SQLite, builds 'before' + 'after' libs
                                       and the two benchmark binaries
  sqlite_case_study/
      sqlite_threadtest_coz.c          multithreaded inserts with COZ_PROGRESS
      Makefile                         builds the two benchmark binaries
  patches/
      sqlite_indirect_to_direct.patch  STUB; finalize per the notes file
      PATCH_FINALIZATION_NOTES.txt     exact instructions for the indirect->direct fix
  apply_sqlite_fix.sh                  emits the stub patch and finalization notes
  run_coz_sqlite_edlab.sh              runs `coz run --- ./bench`
  run_perf_sqlite_edlab.sh             runs `perf record/report` on the same bench
  run_sqlite_before_after_edlab.sh     timed before/after comparison (REPS=30 default)
  run_all_coz_sqlite_edlab.sh          one-command driver
  analyze_coz_sqlite.py                parses profile.coz, perf report, before/after CSV
  verify_edlab_outputs.py              EdLab-provenance + completeness verifier
  check_build_only.sh                  local syntax/import check (no data)
  mini/                                OPTIONAL source-level demo (NOT the main result)
```

## Outputs

```
data/coz/
  coz_build_log.txt
  sqlite_build_log.txt
  coz_sqlite_raw.txt
  profile.coz
  coz_sqlite_parsed.csv
  perf_sqlite_before.data            (or perf_sqlite_blocked_reason.txt)
  perf_sqlite_before_report.txt
  perf_sqlite_before_summary.txt
  sqlite_before_after_runs.csv
  sqlite_before_after_summary.csv
  coz_prediction_vs_actual.csv
  coz_findings.txt
plots/coz/
  sqlite_coz_causal_profile.png
  sqlite_prediction_vs_actual.png
  sqlite_before_after_speedup.png
  sqlite_perf_vs_coz_comparison.png
```

## EdLab full-run command

```bash
ssh <netid>@elnux1.cs.umass.edu
cd <repo>
tmux new -s paper1_coz
REPS=30 ./scripts/run_all_paper1_edlab.sh
python3 paper_coz/analyze_coz_sqlite.py
python3 paper_coz/verify_edlab_outputs.py
```

The driver builds Coz, builds SQLite (before + after), runs Coz, runs perf,
generates the fix patch stub, runs the before/after comparison, analyzes,
and verifies — in that order. Any step that fails prints a clear reason and
the next steps continue so the verifier can report the exact blocker.

## Local build/syntax check (no data collection)

```bash
./paper_coz/check_build_only.sh
```

## Honesty about the patch

The "after" build is only meaningful once the indirect→direct call patch is
finalized. `apply_sqlite_fix.sh` ships a STUB patch and a clear instruction
file (`patches/PATCH_FINALIZATION_NOTES.txt`) describing exactly which call
sites to edit. Without that finalization, the after-build is byte-equivalent
to the before-build, the measured speedup will be ~0, and
`verify_edlab_outputs.py` reports `PRELIMINARY_NEEDS_RERUN`. We do not
fabricate a speedup number.

## Optional: mini causal profiler

`paper_coz/mini/` is a small source-level demonstration of causal profiling
ideas (progress points, virtual speedups, slope ranking) on synthetic
benchmarks. **It is not the required reproduction.** It exists for
explanatory illustration only. See `paper_coz/mini/README.md`.
