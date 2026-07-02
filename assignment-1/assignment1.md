# Assignment 1: Matrix Multiplication

In this assignment, you will explore various optimization techniques for matrix-matrix multiplication. Throughout the assignment, you'll measure performance improvements at each step using Linux's `perf` tools.

For each iteration of the matrix multiplication function, you will use a new file that does the following:
 1. Take the following parameters: `N`, the size of the matrix and `I`, the numer of iterations.
 2. Generate two `N x N` matrices and multiply them using a given implementation `I` times.

A Makefile is provided for you and can build each step of the assignment separately. Or you can also make and clear all executables with:

```bash
make all
make clean
```

Once again, please be sure to collect your `perf` statistics on the UMass EdLab machines for consistency. Throughout the assignment, we also recommend that you test your matrix multiplication implementations for correctness, but exactly how you do this is up to you. Incorrect implementations will be penalized.

## 1: Random Matrix Generation

Implement the `matmul_generate()` function in the `matrix_generator.cpp` file. This creates and returns an `NxN` matrix filled with random double values in the range [0.0, 1.0). This generator will be used throughout the assignment to create matrices for your various matrix multiplication implementations.

## 2: Naive Matrix Multiplication

Implement `matmul_naive()` in `naive.cpp`. This should use standard (i, j, k) loop ordering.

### Running the Code

Compile and run the code using the following commands:

```bash
make naive
./naive N I
```

Then, use `perf` to answer the following questions:

### Questions
1. Report the following statistics:
    - Execution time
    - L1 cache miss percentage
    - L3 cache miss percentage
    - TLB miss percentage
    - Number of CPUs used

## 3: Comparison with NumPy

Implement the `matmul_numpy()` function in the `numpy.py` file to complete the same matrix multiplication function in Python.

### Running the Code

Run the code using the following commands:

```bash
python3 numpy.py N I
```

### Questions

2. Report the following statistics:
    - Execution time
    - L1 cache miss percentage
    - L3 cache miss percentage
    - TLB miss percentage
    - Number of CPUs used
3. What is the speedup of the NumPy version compared to the naive C++ version? Why do you think there is such a difference?

## 4: Loop Reordering

Implement the `matmul_reordered()` function in the `reordered.cpp` file. This should be almost identical to your naive implementation, but will use a different loop order. There are six possible orderings of the i, j, and k loops: think about how each ordering affects the memory access pattern of the three matrices, and choose the one that results in the most cache-friendly accesses.

### Running the Code

Compile and run the code using the following commands:

```bash
make reordered
./reordered N I
```

### Questions
4. Report the following statistics:
    - Execution time
    - L1 cache miss percentage
    - L3 cache miss percentage
    - TLB miss percentage
    - Number of CPUs used
5. What is the speedup you observe when comparing this to the naive implementation? Why?

## 5: Loop Unrolling

Implement the `matmul_unrolled()` function in the `unrolled.cpp` file. Implement loop unrolling here along with the prior loop reordering optimization.

### Running the Code

Compile and run the code using the following commands:

```bash
make unrolled
./unrolled N I
```

### Questions
6. Experiment with unrolling the loops by different amonuts. Report the following statistics for your _best_ results:
    - Execution time
    - L1 cache miss percentage
    - L3 cache miss percentage
    - TLB miss percentage
    - Number of CPUs used
7. Why does loop unrolling improve performance?
8. What do you notice about unrolling the loop by different factors and why? Why don't we just unroll the loop entirely?

## 6: Blocking

Implement `matmul_blocked()` in `blocking.cpp`. Blocking (a.k.a. tiling) restructures the loop nest so that the working set fits in the cache, dramatically reducing cache misses. You should be implementing this on top of the prior loop reordering and loop unrolling techniques.

The code is designed for you to experiment with different block sizes.

### Running the Code

Compile and run the code using the following commands:

```bash
make blocking
./blocking N I B
```

### Questions
9. Which block size performed the best? Report the following statistics for your _best_ block size:
    - Execution time
    - L1 cache miss percentage
    - L3 cache miss percentage
    - TLB miss percentage
    - Number of CPUs used
10. How do you observe the performance changes with respect to block size? Explain why.
11. Given your answer to the last question and what you know about the cache sizes of the EdLab machines, calculate the optimal block size. Be sure to clearly explain your reasoning. Does this match your experimental findings?

## 7: Multithreading

Implement `matmul_multithreading()` in `multithreading.cpp`. This code will be _very similar_ to your last implementation. However, you will change it slightly to use OpenMP and take advantage of multithreading. You will also need to alter the multithreading command in the `Makefile`.

### Running the Code
```bash
make multithreading
export OMP_NUM_THREADS=1
./multithreading N I

export OMP_NUM_THREADS=2
./multithreading N I

export OMP_NUM_THREADS=4
./multithreading N I
```

### Questions
12. Report the following statistics for 1, 2, 4, and 8 threads:
    - Execution time
    - L1 cache miss percentage
    - L3 cache miss percentage
    - TLB miss percentage
    - Number of CPUs used
13. Calculate the speedup between this implementation and the last implementation for 1, 2, 4, and 8 threads.
14. Is the speedup observed perfectly linear (2x on 2 cores, 4x on 4 cores, etc.)? Discuss a few different reasons why and use evidence to support your answer.
15. Did you observe any performance decrease when using too many threads? Why might this occur?

## Tips:

- Be sure to experiment with different matrix sizes! You don't want to be waiting too long for your code to run, but the advantage of various optimizations will not be obvious if you're testing on matrices that are too small. When the question asks for perf statistics, it may be better to run an implementation for a few iterations and then report an average. Try to also be consistent between questions with the matrix sizes for the statistics that you're reporting.

## Submission Guidelines

Subimt via Github Classroom. Push your code changes to your own private repo for the assignment before the due date: March 13th, 11:59pm.