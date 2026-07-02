# Assignment 1: Matrix Multiplication Optimization Report

## Executive Summary

This report presents the performance analysis of various optimization techniques for matrix multiplication on a 768×768 matrix, measured 3 times per configuration.

## Question 1: Naive Implementation (Baseline)

| Metric | Value |
|--------|-------|
| Execution Time | 2916.73 ms |
| L1 Cache Miss % | 50.06% |
| L3 Cache Miss % | 0.01% |
| TLB Miss % | 0.0051% |
| CPUs Used | 1.00 |

## Questions 2-3: NumPy Implementation

| Metric | Value |
|--------|-------|
| Execution Time | 970.72 ms |
| L1 Cache Miss % | 6.29% |
| L3 Cache Miss % | 4.44% |
| TLB Miss % | 0.0113% |
| CPUs Used | 0.97 |
| **Speedup vs Naive** | **3.00x** |

**Discussion:** NumPy achieves significant speedup through optimized BLAS libraries that utilize SIMD instructions and better cache locality than naive C++ implementation.

## Questions 4-5: Loop Reordering (i,k,j order)

| Metric | Value |
|--------|-------|
| Execution Time | 847.91 ms |
| L1 Cache Miss % | 6.27% |
| L3 Cache Miss % | 3.62% |
| TLB Miss % | 0.0007% |
| CPUs Used | 0.99 |
| **Speedup vs Naive** | **3.44x** |

**Discussion:** Loop reordering (i,k,j) improves data locality by:
- Keeping A[i,k] in registers across j loop
- Accessing B row-sequentially (B-matrix cache friendly)
- Reducing L1 cache misses from 50% to ~6%

## Questions 6-8: Loop Unrolling Analysis

| Unroll Factor | Time (ms) | Speedup | L1 Miss % | L3 Miss % | TLB Miss % |
|---|---|---|---|---|---|
| u2 | 739.19 | 3.95x | 6.23% | 4.22% | 0.0008% |
| u4 | 714.34 | 4.08x | 6.27% | 1.82% | 0.0008% |
| u8 | 768.06 | 3.80x | 6.24% | 2.39% | 0.0007% |
| u16 | 697.57 | 4.18x | 6.25% | 1.35% | 0.0007% |
| u32 | 648.05 | 4.50x | 6.26% | 0.51% | 0.0006% |
| u64 | 672.54 | 4.34x | 6.24% | 0.29% | 0.0007% |

**Best Unroll Factor: u32** (648.05 ms)

**Why Loop Unrolling Improves Performance:**
- Reduces loop overhead (fewer iterations, comparisons, jumps)
- Increases instruction-level parallelism (multiple independent operations)
- Better compiler optimization opportunities
- Trade-off: Larger code footprint may affect instruction cache

**Why Not Unroll Entirely:**
- u32 is optimal; u64 shows regression (672.54 ms)
- Excessive unrolling increases code size → instruction cache pressure
- Diminishing returns beyond sweet spot

## Questions 9-11: Cache Blocking Analysis

| Block Size | Time (ms) | Speedup | L1 Miss % | L3 Miss % | TLB Miss % |
|---|---|---|---|---|---|
| B8 | 1541.75 | 1.89x | 1.75% | 3.60% | 0.0022% |
| B16 | 1208.71 | 2.41x | 4.33% | 3.80% | 0.0012% |
| B24 | 1119.14 | 2.61x | 10.25% | 1.57% | 0.0010% |
| B32 | 903.43 | 3.23x | 8.08% | 1.16% | 0.0012% |
| B48 | 1049.05 | 2.78x | 8.14% | 0.78% | 0.0010% |
| B64 | 858.47 | 3.40x | 7.24% | 0.30% | 0.0012% |
| B80 | 984.80 | 2.96x | 7.47% | 0.13% | 0.0010% |
| B96 | 880.84 | 3.31x | 8.13% | 0.05% | 0.0011% |
| B128 | 910.39 | 3.20x | 7.58% | 0.02% | 0.0011% |

**Best Block Size: B64** (858.47 ms)

**Theoretical vs Experimental Optimal Block Size:**
- EdLab core cache sizes: 32 KB L1d and 256 KB L2 per core
- Simple three-tile L1 model: 3 × B² × 8 bytes <= 32 KB
- L1-only estimate: B <= sqrt(32768 / 24) ≈ 36
- Similar L2 estimate: B <= sqrt(262144 / 24) ≈ 104
- Experimental optimum: B=64
- Interpretation: the measured optimum does not match the L1-only estimate, but it falls between the L1 and L2 bounds, which is reasonable for a blocked kernel whose data is reused across multiple cache levels rather than fitting entirely in L1 at once

**Performance Changes with Block Size:**
- Small blocks (B8-B24) are slow because the extra blocking loops add overhead and the tiles are too small to amortize that cost
- Medium blocks (B32-B64) work best; B64 gives the best tradeoff between locality and overhead
- Larger blocks (B80-B128) do not keep improving even though LLC miss % continues to fall; runtime bottoms out and then rises again
- This shows LLC miss rate is not the only bottleneck here: once blocks get larger, L1/L2 pressure and tile-management overhead outweigh the remaining LLC benefit
- Blocking clearly improved LLC locality, but it still did not beat the best single-thread unrolled kernel in this experiment: B64 = 858.47 ms versus u32 = 648.05 ms

## Questions 12-15: Multithreading & Parallelization

### Q12: Multithreading Performance Metrics

| Threads | Time (ms) | L1 Miss % | L3 Miss % | TLB Miss % | CPUs Used |
|---|---|---|---|---|---|
| T1 | 888.64 | 7.07% | 0.28% | 0.0013% | 0.98 |
| T2 | 477.43 | 6.99% | 0.28% | 0.0009% | 1.90 |
| T4 | 248.76 | 7.01% | 0.27% | 0.0011% | 3.61 |
| T8 | 176.11 | 6.95% | 0.89% | 0.0014% | 5.35 |

### Q13: Speedup Analysis

| Threads | Speedup vs Blocking | Speedup vs Naive |
|---|---|---|
| T1 | 0.97x | 3.28x |
| T2 | 1.80x | 6.11x |
| T4 | 3.45x | 11.73x |
| T8 | 4.87x | 16.56x |

### Q14-15: Scaling & Performance Analysis

**Is Speedup Linear?** No

- T1→T2: 1.86x (ideal: 2.0x)
- T2→T4: 1.92x (ideal: 2.0x)
- T4→T8: 1.41x (ideal: 2.0x)

**Reasons for Sub-Linear Scaling:**
1. **OpenMP overhead**: the T1 result is slightly slower than the blocked baseline, so there is measurable parallel-runtime overhead even before scaling helps
2. **Shared-cache and memory pressure**: LLC miss % stays low through T4 but jumps at T8, which suggests heavier contention in the shared memory hierarchy
3. **Less-than-ideal CPU utilization**: at higher thread counts the program uses fewer CPUs than the ideal thread count, so the machine is not keeping all requested cores fully busy
4. **Amdahl-style limits**: fixed serial costs and synchronization become a larger fraction of runtime as the thread count increases

**Performance Degradation at High Thread Count:**
- I did not observe an absolute slowdown up to 8 threads; T8 is still the fastest configuration tested
- What does decrease is the marginal gain: going from 4 to 8 threads gives only 1.41x speedup instead of the ideal 2x
- If thread count increased further, bandwidth saturation, cache contention, and OpenMP overhead could eventually cause a real slowdown

## Conclusion

This study demonstrates:
1. **Loop reordering** reduces memory misses through better data locality
2. **Loop unrolling** reduces instruction overhead and increases ILP
3. **Cache blocking** reduces LLC miss rate substantially, but for this matrix size it did not outperform the best single-thread unrolled kernel
4. **Multithreading** provides strong scaling through 4 threads and smaller but still positive gains at 8 threads
5. **The best overall measured configuration** is the 8-thread multithreaded kernel, which achieves about a 16.56x speedup over the naive baseline
