# Hoard Benchmarks

This directory contains two small C/pthread benchmarks for the Hoard reproduction:

- `allocator_scalability.c`: many threads repeatedly allocate and free batches of small objects.
- `false_sharing.c`: each thread writes to a hot allocator-returned object; the benchmark records whether hot objects share cache lines.

Build directly with:

```bash
make -C paper_hoard/benchmarks
```

The experiment scripts build these automatically when needed.
