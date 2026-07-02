# Assignment 0: Warm-up - Understanding Cache Locality

To get started with performance engineering, you'll explore how memory access patterns affect performance through cache behavior. You will complete a program that accesses a large array using three different access patterns and measure their performance.

### Access Patterns

1. **Sequential access**: Access array elements in order: `a[i]`
2. **Strided access**: Access array elements with a fixed stride: `a[i * stride]`
3. **Random access**: Create a vector of indices `rnd`, shuffle it randomly, then access the array indirectly through that vector as `a[rnd[i]]`. To isolate the effect of shuffling, you can compare this to a baseline where the indices are sequential (`rnd[i] = i`) and still access as `a[rnd[i]]`.

### Implementation (`warmup.cpp`)

Fill out the three `TODO` sections in the file called `warmup.cpp`. It will have you fill out three different implementations of array accessing as described above.

### Compiling and Running

Then compile and run using the provided Makefile:

```bash
make warmup
./warmup sequential
./warmup strided
./warmup random
```

### Using EdLab to Collect Results

For the sake of everyone getting the cleanest, most consistent results, we have set up a CS 490PF and 690PF class on the UMass EdLab machines for you to collect your data on.

If this is your first time using EdLab, please follow the instructions on the EdLab website here: https://www-edlab.cs.umass.edu/ under "Remote access to EdLab hosts". These instructions will walk you through how to setup your account and how to SSH remotely into the machines.

_All of your submitted data must be collected on the EdLab machines!_ While you are free to edit or test your code on your own personal machine using your editor of choice, we test the assignments on the EdLab machines and do not guarantee that our starter code will work with your personal machine or its architecture.

### Graph Your Results

For each access pattern, time the accesses and measure cache behavior using `perf`.
It is up to you to write the code to collect and graph the results, although we recommend using a Python script to do so. You must collect and submit your data as two separate CSV files:
- `access_time_data.csv` should have the following headers: `access_mode`, `stride`, `array_size_in_elements`, `iterations`, `runtime_in_seconds`. For random and sequential access, `stride` should just be `1`. `iterations` is how many times the access pattern was run on the array. These results will be used to plot the time spent on each access (in ns) vs. the size of the array (in bytes).
- `cache_miss_data.csv` should have the following headers: `stride`, `array_size_in_elements`, `iterations`, `l1_misses`, `l2_misses`, `l3_misses`, `runtime_in_seconds`. These results will only be collected for the strided data and will be used to create 3 separate graphs, each plotting one type of cache miss vs. execution time (s). 


### Some Tips
- Experiment with different stride lengths. Try powers of 2.
- Your graphs should be normalizing "total program execution time" down to "runtime per single access". To do this, we recommend fixing the number of accesses, and then iterating over the array as many times as necessary to reach that number of accesses.
- Remember that small arrays will not make performance differences obvious. How large of arrays should you be testing? Think about what you're trying to measure in terms of cache behavior. 1KB is probably too small, but 10GB is probably too large.

### Questions

**1.** Examine your plot of access time vs. array size.
   - Which access pattern is the slowest? Why?
   - Which access pattern is the fastest? Why?

**2.** For sequential access, what percentage of memory accesses should theoretically result in cache misses? Does your measured cache miss rate match this theoretical prediction? Why or why not?

**3.** Based on your plots, how large is each of the L1, L2, and L3 caches? Explain your evidence for each.

**4.** Explain the relationship between the stride amount and the number of cache misses.

**Submitting**

Subimt via Github Classroom. Push your code changes to your own private repo for the assignment before the due date: February 20th, 11:59pm. Once a commit is pushed, this is considered a submission.
