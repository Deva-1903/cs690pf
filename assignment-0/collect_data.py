#!/usr/bin/env python3
import subprocess
import csv
import time
import re
import os
import sys


WARMUP_BINARY = "./warmup"

# Target total number of accesses (kept fixed to normalize timing)
TARGET_ACCESSES = 50_000_000

# Array sizes in elements (each element = 8 bytes = sizeof(long))
# Range from 1 KB to 128 MB
ARRAY_SIZES = [2**k for k in range(7, 25)]

# Strides to test (powers of 2)
STRIDES = [1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024]

# perf events for cache misses (adjust if needed for your machine)
PERF_EVENTS = "L1-dcache-load-misses,LLC-loads,LLC-load-misses"

# ---------- Helpers ----------

def calculate_iterations(array_size, stride=1, pattern="sequential"):
    """Calculate iterations needed to reach TARGET_ACCESSES total accesses."""
    if pattern == "strided":
        accesses_per_iter = max(1, array_size // stride)
    else:
        accesses_per_iter = array_size
    return max(1, TARGET_ACCESSES // accesses_per_iter)


def time_run(array_size, pattern, iterations, stride=16):
    """Run the warmup binary and return wall-clock time in seconds."""
    cmd = [WARMUP_BINARY, str(array_size), pattern, str(iterations)]
    if pattern == "strided":
        cmd.append(str(stride))

    start = time.perf_counter()
    result = subprocess.run(cmd, capture_output=True, text=True)
    elapsed = time.perf_counter() - start

    if result.returncode != 0:
        print(f"  ERROR: {result.stderr.strip()}")
        return None
    return elapsed


def parse_perf_counter(output, event_name):
    """Parse a counter value from perf stat stderr output."""
    for line in output.split('\n'):
        if event_name in line:
            match = re.search(r'([\d,]+)\s+' + re.escape(event_name), line)
            if match:
                return int(match.group(1).replace(',', ''))
            if '<not supported>' in line or '<not counted>' in line:
                return -1
    return -1


def parse_perf_time(output):
    """Parse elapsed time (seconds) from perf stat output."""
    for line in output.split('\n'):
        match = re.search(r'([\d.]+)\s+seconds time elapsed', line)
        if match:
            return float(match.group(1))
    return -1.0


def perf_run(array_size, pattern, iterations, stride=16):
    """Run with perf stat; return (l1_misses, l2_misses, l3_misses, runtime)."""
    cmd = [
        "perf", "stat",
        "-e", PERF_EVENTS,
        WARMUP_BINARY, str(array_size), pattern, str(iterations)
    ]
    if pattern == "strided":
        cmd.append(str(stride))

    result = subprocess.run(cmd, capture_output=True, text=True)
    if result.returncode != 0:
        print(f"  PERF ERROR: {result.stderr.strip()}")
        return None

    output = result.stderr

    l1_misses = parse_perf_counter(output, "L1-dcache-load-misses")
    l2_misses = parse_perf_counter(output, "LLC-loads")       # L2 miss == LLC load
    l3_misses = parse_perf_counter(output, "LLC-load-misses")
    runtime   = parse_perf_time(output)

    return l1_misses, l2_misses, l3_misses, runtime

# ---------- Data Collection ----------

def collect_access_time_data():
    """Collect timing data for sequential, random, and strided patterns."""
    output_file = "access_time_data.csv"
    print(f"\n=== Collecting access time data -> {output_file} ===\n")

    with open(output_file, 'w', newline='') as f:
        writer = csv.writer(f)
        writer.writerow([
            "access_mode", "stride", "array_size_in_elements",
            "iterations", "runtime_in_seconds"
        ])

        # --- Sequential ---
        print("--- Sequential Access ---")
        for size in ARRAY_SIZES:
            iters = calculate_iterations(size, pattern="sequential")
            print(f"  size={size:>10} ({size*8:>12} bytes), iters={iters:>8}", end="", flush=True)
            elapsed = time_run(size, "sequential", iters)
            if elapsed is not None:
                writer.writerow(["sequential", 1, size, iters, f"{elapsed:.6f}"])
                print(f"  -> {elapsed:.4f}s")
            f.flush()

        # --- Random ---
        print("\n--- Random Access ---")
        for size in ARRAY_SIZES:
            iters = calculate_iterations(size, pattern="random")
            print(f"  size={size:>10} ({size*8:>12} bytes), iters={iters:>8}", end="", flush=True)
            elapsed = time_run(size, "random", iters)
            if elapsed is not None:
                writer.writerow(["random", 1, size, iters, f"{elapsed:.6f}"])
                print(f"  -> {elapsed:.4f}s")
            f.flush()

        # --- Strided (various strides) ---
        print("\n--- Strided Access ---")
        for stride in STRIDES:
            print(f"\n  Stride = {stride}")
            for size in ARRAY_SIZES:
                if size < stride:
                    continue
                iters = calculate_iterations(size, stride=stride, pattern="strided")
                print(f"    size={size:>10} ({size*8:>12} bytes), iters={iters:>8}", end="", flush=True)
                elapsed = time_run(size, "strided", iters, stride=stride)
                if elapsed is not None:
                    writer.writerow(["strided", stride, size, iters, f"{elapsed:.6f}"])
                    print(f"  -> {elapsed:.4f}s")
                f.flush()

    print(f"\nDone! Data written to {output_file}")


def collect_cache_miss_data():
    """Collect cache-miss data for strided access using perf stat."""
    output_file = "cache_miss_data.csv"
    print(f"\n=== Collecting cache miss data (perf) -> {output_file} ===")
    print(f"    Using perf events: {PERF_EVENTS}\n")

    with open(output_file, 'w', newline='') as f:
        writer = csv.writer(f)
        writer.writerow([
            "stride", "array_size_in_elements", "iterations",
            "l1_misses", "l2_misses", "l3_misses", "runtime_in_seconds"
        ])

        for stride in STRIDES:
            print(f"\n  Stride = {stride}")
            for size in ARRAY_SIZES:
                if size < stride:
                    continue
                iters = calculate_iterations(size, stride=stride, pattern="strided")
                print(f"    size={size:>10} ({size*8:>12} bytes), iters={iters:>8}", end="", flush=True)
                result = perf_run(size, "strided", iters, stride=stride)
                if result is not None:
                    l1, l2, l3, runtime = result
                    writer.writerow([stride, size, iters, l1, l2, l3, f"{runtime:.6f}"])
                    print(f"  -> L1={l1}, L2={l2}, L3={l3}, time={runtime:.4f}s")
                f.flush()

    print(f"\nDone! Data written to {output_file}")

# ---------- Main ----------

if __name__ == "__main__":
    if not os.path.exists(WARMUP_BINARY):
        print(f"Error: {WARMUP_BINARY} not found. Run 'make warmup' first.")
        sys.exit(1)

    if len(sys.argv) > 1:
        mode = sys.argv[1]
        if mode == "timing":
            collect_access_time_data()
        elif mode == "cache":
            collect_cache_miss_data()
        else:
            print(f"Unknown argument: {mode}")
            print("Usage: python3 collect_data.py [timing|cache]")
            sys.exit(1)
    else:
        collect_access_time_data()
        collect_cache_miss_data()
