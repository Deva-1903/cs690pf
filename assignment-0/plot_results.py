#!/usr/bin/env python3


import csv
import os
import sys

try:
    import matplotlib
    matplotlib.use("Agg")  # non-interactive backend so it works over SSH
    import matplotlib.pyplot as plt
except ImportError:
    print("matplotlib is required. Install with: pip3 install matplotlib")
    sys.exit(1)

# ---------- Helpers ----------

def read_csv(filename):
    """Read a CSV file and return a list of dicts."""
    if not os.path.exists(filename):
        print(f"Error: {filename} not found. Run collect_data.py first.")
        sys.exit(1)
    with open(filename, 'r') as f:
        reader = csv.DictReader(f)
        return list(reader)

def bytes_label(b):
    """Pretty-print byte sizes."""
    if b >= 1024**3:
        return f"{b / 1024**3:.0f} GB"
    elif b >= 1024**2:
        return f"{b / 1024**2:.0f} MB"
    elif b >= 1024:
        return f"{b / 1024:.0f} KB"
    return f"{b} B"

# ---------- Plot 1: Access Time vs Array Size ----------

def plot_access_time():
    """
    Plot time per access (ns) vs array size (bytes).
    Lines: sequential, random, and a few representative strides.
    """
    rows = read_csv("access_time_data.csv")

    # Organize data by (access_mode, stride)
    series = {}
    for r in rows:
        mode   = r["access_mode"]
        stride = int(r["stride"])
        size   = int(r["array_size_in_elements"])
        iters  = int(r["iterations"])
        runtime = float(r["runtime_in_seconds"])

        # Compute accesses
        if mode == "strided":
            accesses_per_iter = max(1, size // stride)
        else:
            accesses_per_iter = size
        total_accesses = accesses_per_iter * iters
        ns_per_access  = (runtime * 1e9) / total_accesses if total_accesses > 0 else 0

        array_bytes = size * 8  # sizeof(long) == 8

        key = f"{mode} (stride={stride})" if mode == "strided" else mode
        series.setdefault(key, ([], []))
        series[key][0].append(array_bytes)
        series[key][1].append(ns_per_access)

    # Pick which strided series to plot (avoid clutter)
    representative_strides = {1, 2, 4, 16, 64, 256, 1024}
    plot_keys = []
    for key in series:
        if key in ("sequential", "random"):
            plot_keys.append(key)
        elif key.startswith("strided"):
            stride_val = int(key.split("=")[1].rstrip(")"))
            if stride_val in representative_strides:
                plot_keys.append(key)

    # Sort keys for consistent legend order
    def sort_key(k):
        if k == "sequential":
            return (0, 0)
        elif k == "random":
            return (2, 0)
        else:
            return (1, int(k.split("=")[1].rstrip(")")))
    plot_keys.sort(key=sort_key)

    plt.figure(figsize=(12, 7))
    for key in plot_keys:
        xs, ys = series[key]
        # Sort by array size
        paired = sorted(zip(xs, ys))
        xs = [p[0] for p in paired]
        ys = [p[1] for p in paired]
        plt.plot(xs, ys, marker='o', markersize=4, label=key)

    plt.xscale("log", base=2)
    plt.xlabel("Array Size (bytes)")
    plt.ylabel("Time per Access (ns)")
    plt.title("Memory Access Time vs Array Size")
    plt.legend()
    plt.grid(True, which="both", ls="--", alpha=0.5)
    plt.tight_layout()
    plt.savefig("access_time_plot.png", dpi=150)
    print("Saved access_time_plot.png")
    plt.close()


# ---------- Plot 2-4: Cache Misses vs Execution Time (strided) ----------

def plot_cache_misses():
    """
    Create 3 plots, one for each cache level.
    Each plot: cache misses vs execution time (s), with different strides.
    """
    rows = read_csv("cache_miss_data.csv")

    # Organize by stride
    stride_data = {}
    for r in rows:
        stride  = int(r["stride"])
        size    = int(r["array_size_in_elements"])
        iters   = int(r["iterations"])
        l1      = int(r["l1_misses"])
        l2      = int(r["l2_misses"])
        l3      = int(r["l3_misses"])
        runtime = float(r["runtime_in_seconds"])

        stride_data.setdefault(stride, [])
        stride_data[stride].append({
            "size": size, "iters": iters,
            "l1": l1, "l2": l2, "l3": l3, "runtime": runtime
        })

    cache_levels = [
        ("l1", "L1 Cache Misses", "l1_misses_plot.png"),
        ("l2", "L2 Cache Misses", "l2_misses_plot.png"),
        ("l3", "L3 Cache Misses", "l3_misses_plot.png"),
    ]

    for level_key, level_label, filename in cache_levels:
        plt.figure(figsize=(10, 7))
        for stride in sorted(stride_data.keys()):
            entries = stride_data[stride]
            # Sort by runtime
            entries.sort(key=lambda e: e["runtime"])
            runtimes = [e["runtime"] for e in entries]
            misses   = [e[level_key] for e in entries]

            # Skip if data is all -1 (not supported)
            if all(m == -1 for m in misses):
                continue

            plt.plot(runtimes, misses, marker='o', markersize=4, label=f"stride={stride}")

        plt.xlabel("Execution Time (s)")
        plt.ylabel(level_label)
        plt.title(f"{level_label} vs Execution Time (Strided Access)")
        plt.legend(fontsize=8, ncol=2)
        plt.grid(True, which="both", ls="--", alpha=0.5)
        plt.tight_layout()
        plt.savefig(filename, dpi=150)
        print(f"Saved {filename}")
        plt.close()


# ---------- Main ----------

if __name__ == "__main__":
    plot_access_time()
    plot_cache_misses()
    print("\nAll plots generated successfully!")
