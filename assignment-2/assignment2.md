# Assignment 2: Matrix Multiplication Pt 2

In this assignment, you will explore more advanced optimization techniques for matrix-matrix multiplication. Throughout the assignment, you'll measure performance improvements at each step using Linux's `perf` tools.

For each part of the assignment, you will implement a new version of the matrix multiplication function in a separate file. Each executable:
1. Takes the following parameters: `N` (the matrix dimension) and `I` (the number of iterations).
2. Generates two `N x N` matrices and multiplies them `I` times using the given implementation.

A Makefile is provided and can build each part separately, or all at once:

```bash
make all
make clean
```

Please collect your `perf` statistics on the UMass EdLab machines for consistency. We also recommend testing your implementations for correctness throughout the assignment. Incorrect implementations will be penalized.

---

## 1: Getting Started

Implement the `matmul_start()` function in `start.cpp`. This implementation should include _loop reordering_ and _blocking_ from Assignment 1. Do not include any of the other optimizations from Assignment 1; we want a clean baseline for this assignment. Use the default block size of 64.

### Running the Code

```bash
make start
./start N I [B]
```

### Questions

1. Report the time that it took this implementation to run.

## 2: Vectorization

Implement `matmul_vectorized()` in `vectorized.cpp`. In this part, you will manually vectorize the inner loop using AVX (Advanced Vector Extensions) SIMD intrinsics, which allow you to operate on multiple floating-point values while simultaneously using wide registers.

Modern x86 processors support 256-bit AVX registers (via `<immintrin.h>`), each of which can hold eight 32-bit floats. You will need to load chunks of data into `__m256` registers and operate on them using commands that begin with the `_mm256` prefix. Think about how data is laid out in memory—you want to try and optimize spatial locality as much as possible.

### Running the Code

```bash
make vectorized
./vectorized N I [B]
```

### Questions

2. Report the time that it took this implementation to run and the speedup when compared to the last implementation.

3. Compare your manual AVX implementation to how the compiler auto-vectorizes the starting code (this will require you to edit the `Makefile`).
    - What did the compiler auto-vectorize or not auto-vectorize? How can you tell?
    - Which version is faster? Give a few plausible reasons for why.

---

## 3: Cache-Aware Implementation

Implement the `matmul_cache()` function in `cache.cpp`. This builds on your vectorized implementation by replacing the fixed block size with specific cache dimensions derived from the actual hardware cache sizes on the EdLab machines. Depending on your implementation, you may also have to write some helper functions outside of the provided function definition.

The goal is to partition the computation into subproblems that fit precisely within each level of the cache hierarchy. You will use parameters `Kc`, `Mc`, and `Nc` for the cache dimensions and `Mr` and `Nr` for the micro-kernel dimensions that fit in the registers (more on this in Part 3). To optimize each of these parameters, you will need to know the exact dimensions of the memory being used on the EdLab machines.

### Running the Code

```bash
make cache
./cache N I
```

### Questions

4. Report the time that it took this implementation to run and the speedup when compared to the last implementation.

5. What are the L1, L2, and L3 cache sizes on the EdLab machines? What values did you choose for Kc, Mc, Nc, Mr, and Nr, and how did you calculate them based on the cache sizes? Think about how many matrix panels of dimension Mc x Kc, Kc x Nr, etc., must simultaneously fit in a given cache level.

6. How do the L1 and L3 cache miss rates compare to the previous implementations within this assignment? Does this align with your expectations, why or why not?

7. What is the register utilization of the current implementation? How do you know?

---

## 4: Register-Aware Implementation

Implement the `matmul_reg()` function in `reg.cpp`. While the cache-aware implementation reduces memory traffic, this part focuses on maximizing utilization of the processor's physical AVX registers within the innermost micro-kernel. Consider how many total AVX registers are available on this hardware, for this will dictate your `Mr` and `Nr` values, as well as how many registers your prior implementation used. Depending on your implementation, you may also have to write some helper functions outside of the provided function definition.

It is highly recommended that you check the generated assembly code in order to verify that your compiled code is utilizing the registers as you intend, especially if you are not observing expected results.

### Running the Code

```bash
make reg
./reg N I
```

### Questions

8. Report the time that it took this implementation to run and the speedup when compared to the last implementation.

9. How many YMM registers are available? How many are being used by your implementation?

10. Explain generally what each register is being used for in your implementation. If a register is being reused consistently for different purposes, then explain that too.

---

## Tips

- Check the assembly! This is not strictly required, since there are other ways to find evidence for your observations. But this is probably the best way to verify that your optimizations are being applied as intended.

---

## Submission Guidelines

Submit via GitHub Classroom. Push your code changes to your private repo for this assignment before the due date: March 27th, 11:59pm.
