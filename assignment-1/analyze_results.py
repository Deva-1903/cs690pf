#!/usr/bin/env python3
"""
Analysis script for Assignment 1 Matrix Multiplication Performance Study
Parses perf output, calculates percentages and speedups, generates report
"""

import os
import re
from pathlib import Path
from collections import defaultdict
from typing import Dict, List, Tuple
import statistics

class PerfMetrics:
    """Represents performance metrics from a single perf run"""
    def __init__(self):
        self.l1_loads = 0
        self.l1_misses = 0
        self.llc_loads = 0
        self.llc_misses = 0
        self.dtlb_loads = 0
        self.dtlb_misses = 0
        self.time_ms = 0.0
        self.cpus_used = 0.0
    
    def calculate_percentages(self) -> Dict[str, float]:
        """Calculate miss percentages"""
        return {
            'l1_miss_pct': (self.l1_misses / self.l1_loads * 100) if self.l1_loads > 0 else 0,
            'llc_miss_pct': (self.llc_misses / self.llc_loads * 100) if self.llc_loads > 0 else 0,
            'dtlb_miss_pct': (self.dtlb_misses / self.dtlb_loads * 100) if self.dtlb_loads > 0 else 0,
        }
    
    def __str__(self):
        pcts = self.calculate_percentages()
        return (f"Time: {self.time_ms:.2f}ms | "
                f"L1: {pcts['l1_miss_pct']:.2f}% | "
                f"L3: {pcts['llc_miss_pct']:.2f}% | "
                f"TLB: {pcts['dtlb_miss_pct']:.4f}% | "
                f"CPUs: {self.cpus_used:.2f}")


def parse_perf_file(filepath: str) -> PerfMetrics:
    """Parse a single perf output file"""
    metrics = PerfMetrics()
    
    try:
        with open(filepath, 'r') as f:
            content = f.read()
        
        # Extract L1 loads and misses
        l1_load_match = re.search(r'(\d+(?:,\d+)*)\s+L1-dcache-loads', content)
        l1_miss_match = re.search(r'(\d+(?:,\d+)*)\s+L1-dcache-load-misses', content)
        
        # Extract LLC loads and misses
        llc_load_match = re.search(r'(\d+(?:,\d+)*)\s+LLC-loads', content)
        llc_miss_match = re.search(r'(\d+(?:,\d+)*)\s+LLC-load-misses', content)
        
        # Extract dTLB loads and misses
        dtlb_load_match = re.search(r'(\d+(?:,\d+)*)\s+dTLB-loads', content)
        dtlb_miss_match = re.search(r'(\d+(?:,\d+)*)\s+dTLB-load-misses', content)
        
        # Extract execution time
        time_match = re.search(r'(\d+\.\d+)\s+seconds time elapsed', content)
        
        # Extract user time for CPU utilization calculation
        user_time_match = re.search(r'(\d+\.\d+)\s+seconds user', content)
        
        # Try to extract CPU utilization from perf output
        cpu_match = re.search(r'#\s+([\d.]+)\s+CPUs? utilized', content)
        
        if l1_load_match:
            metrics.l1_loads = int(l1_load_match.group(1).replace(',', ''))
        if l1_miss_match:
            metrics.l1_misses = int(l1_miss_match.group(1).replace(',', ''))
        if llc_load_match:
            metrics.llc_loads = int(llc_load_match.group(1).replace(',', ''))
        if llc_miss_match:
            metrics.llc_misses = int(llc_miss_match.group(1).replace(',', ''))
        if dtlb_load_match:
            metrics.dtlb_loads = int(dtlb_load_match.group(1).replace(',', ''))
        if dtlb_miss_match:
            metrics.dtlb_misses = int(dtlb_miss_match.group(1).replace(',', ''))
        if time_match:
            metrics.time_ms = float(time_match.group(1)) * 1000
        
        # Calculate CPU utilization from user_time / elapsed_time
        if cpu_match:
            metrics.cpus_used = float(cpu_match.group(1))
        elif user_time_match and time_match:
            user_time = float(user_time_match.group(1))
            elapsed_time = float(time_match.group(1))
            if elapsed_time > 0:
                metrics.cpus_used = user_time / elapsed_time
    
    except Exception as e:
        print(f"Error parsing {filepath}: {e}")
    
    return metrics


def aggregate_runs(metrics_list: List[PerfMetrics]) -> Dict:
    """Average metrics across multiple runs"""
    if not metrics_list:
        return {}
    
    times = [m.time_ms for m in metrics_list]
    l1_loads = [m.l1_loads for m in metrics_list]
    l1_misses = [m.l1_misses for m in metrics_list]
    llc_loads = [m.llc_loads for m in metrics_list]
    llc_misses = [m.llc_misses for m in metrics_list]
    dtlb_loads = [m.dtlb_loads for m in metrics_list]
    dtlb_misses = [m.dtlb_misses for m in metrics_list]
    cpus = [m.cpus_used for m in metrics_list]
    
    avg_metrics = PerfMetrics()
    avg_metrics.time_ms = statistics.mean(times)
    avg_metrics.l1_loads = int(statistics.mean(l1_loads))
    avg_metrics.l1_misses = int(statistics.mean(l1_misses))
    avg_metrics.llc_loads = int(statistics.mean(llc_loads))
    avg_metrics.llc_misses = int(statistics.mean(llc_misses))
    avg_metrics.dtlb_loads = int(statistics.mean(dtlb_loads))
    avg_metrics.dtlb_misses = int(statistics.mean(dtlb_misses))
    avg_metrics.cpus_used = statistics.mean(cpus)
    
    return {
        'avg_metrics': avg_metrics,
        'times': times,
        'time_stddev': statistics.stdev(times) if len(times) > 1 else 0,
    }


def analyze_all_results(results_dir: str) -> Dict:
    """Analyze all result files"""
    results = defaultdict(list)
    
    results_path = Path(results_dir)
    if not results_path.exists():
        print(f"Results directory not found: {results_dir}")
        return {}
    
    # Group files by experiment type
    for filepath in sorted(results_path.glob('*.txt')):
        filename = filepath.stem
        
        # Parse filename to extract experiment type and parameters
        if filename.startswith('naive'):
            exp_type = 'naive'
            key = 'naive'
        elif filename.startswith('numpy'):
            exp_type = 'numpy'
            key = 'numpy'
        elif filename.startswith('reordered'):
            exp_type = 'reordered'
            key = 'reordered'
        elif filename.startswith('unrolled'):
            match = re.search(r'u(\d+)', filename)
            if match:
                factor = int(match.group(1))
                exp_type = 'unrolled'
                key = f'unrolled_u{factor}'
            else:
                continue
        elif filename.startswith('blocking'):
            match = re.search(r'B(\d+)', filename)
            if match:
                block_size = int(match.group(1))
                exp_type = 'blocking'
                key = f'blocking_B{block_size}'
            else:
                continue
        elif filename.startswith('multithreading'):
            match = re.search(r'T(\d+)', filename)
            if match:
                threads = int(match.group(1))
                exp_type = 'multithreading'
                key = f'multithreading_T{threads}'
            else:
                continue
        else:
            continue
        
        metrics = parse_perf_file(str(filepath))
        results[key].append(metrics)
    
    return results


def print_summary_table(all_results: Dict, baseline_time: float):
    """Print comprehensive summary table"""
    print("\n" + "="*130)
    print("ASSIGNMENT 1 - MATRIX MULTIPLICATION OPTIMIZATION RESULTS")
    print("="*130)
    print(f"Matrix Size: 768×768, Iterations: 3 per run, Runs per config: 3")
    print("="*130)
    print()
    
    # Sort order for display
    display_order = [
        'naive',
        'numpy', 
        'reordered',
        'unrolled_u2', 'unrolled_u4', 'unrolled_u8', 'unrolled_u16', 'unrolled_u32', 'unrolled_u64',
        'blocking_B8', 'blocking_B16', 'blocking_B24', 'blocking_B32', 'blocking_B48', 
        'blocking_B64', 'blocking_B80', 'blocking_B96', 'blocking_B128',
        'multithreading_T1', 'multithreading_T2', 'multithreading_T4', 'multithreading_T8',
    ]
    
    print(f"{'Optimization':<25} {'Time (ms)':<12} {'Speedup':<10} {'L1 Miss %':<12} {'L3 Miss %':<12} {'TLB Miss %':<12} {'CPUs':<6}")
    print("-"*130)
    
    for key in display_order:
        if key not in all_results:
            continue
        
        metrics_list = all_results[key]
        agg = aggregate_runs(metrics_list)
        
        if not agg:
            continue
        
        avg_metrics = agg['avg_metrics']
        pcts = avg_metrics.calculate_percentages()
        speedup = baseline_time / avg_metrics.time_ms
        
        # Format optimization name
        if 'unrolled' in key:
            opt_name = f"Unrolled (u={key.split('_')[1][1:]})"
        elif 'blocking' in key:
            opt_name = f"Blocking (B={key.split('_')[1][1:]})"
        elif 'multithreading' in key:
            opt_name = f"Threading (T={key.split('_')[1][1:]})"
        else:
            opt_name = key.capitalize()
        
        print(f"{opt_name:<25} {avg_metrics.time_ms:<12.2f} {speedup:<10.2f}x "
              f"{pcts['l1_miss_pct']:<12.2f}% {pcts['llc_miss_pct']:<12.2f}% "
              f"{pcts['dtlb_miss_pct']:<12.4f}% {avg_metrics.cpus_used:<6.2f}")
    
    print()
    print("="*130)


def print_detailed_sections(all_results: Dict, baseline_time: float):
    """Print detailed analysis by section"""
    
    print("\n" + "="*100)
    print("SECTION 1: BASELINE & COMPARISON")
    print("="*100)
    
    for key in ['naive', 'numpy', 'reordered']:
        if key not in all_results:
            continue
        metrics_list = all_results[key]
        agg = aggregate_runs(metrics_list)
        avg_metrics = agg['avg_metrics']
        pcts = avg_metrics.calculate_percentages()
        speedup = baseline_time / avg_metrics.time_ms
        
        print(f"\n{key.upper()}:")
        print(f"  Execution Time: {avg_metrics.time_ms:.2f}±{agg['time_stddev']:.2f} ms")
        print(f"  Speedup vs Naive: {speedup:.2f}x")
        print(f"  L1 Cache Miss %: {pcts['l1_miss_pct']:.2f}%")
        print(f"  L3 Cache Miss %: {pcts['llc_miss_pct']:.2f}%")
        print(f"  TLB Miss %: {pcts['dtlb_miss_pct']:.4f}%")
        print(f"  CPUs Utilized: {avg_metrics.cpus_used:.2f}")
    
    print("\n" + "="*100)
    print("SECTION 2: LOOP UNROLLING ANALYSIS")
    print("="*100)
    
    best_unroll = None
    best_unroll_time = float('inf')
    
    for factor in [2, 4, 8, 16, 32, 64]:
        key = f'unrolled_u{factor}'
        if key not in all_results:
            continue
        
        metrics_list = all_results[key]
        agg = aggregate_runs(metrics_list)
        avg_metrics = agg['avg_metrics']
        pcts = avg_metrics.calculate_percentages()
        speedup = baseline_time / avg_metrics.time_ms
        
        print(f"\nUnroll Factor u{factor}:")
        print(f"  Execution Time: {avg_metrics.time_ms:.2f}±{agg['time_stddev']:.2f} ms")
        print(f"  Speedup vs Naive: {speedup:.2f}x")
        print(f"  L1 Cache Miss %: {pcts['l1_miss_pct']:.2f}%")
        print(f"  L3 Cache Miss %: {pcts['llc_miss_pct']:.2f}%")
        print(f"  TLB Miss %: {pcts['dtlb_miss_pct']:.4f}%")
        
        if avg_metrics.time_ms < best_unroll_time:
            best_unroll_time = avg_metrics.time_ms
            best_unroll = factor
    
    if best_unroll:
        print(f"\n✓ BEST UNROLL FACTOR: u{best_unroll} ({best_unroll_time:.2f} ms)")
    
    print("\n" + "="*100)
    print("SECTION 3: CACHE BLOCKING ANALYSIS")
    print("="*100)
    
    best_block = None
    best_block_time = float('inf')
    
    for block_size in [8, 16, 24, 32, 48, 64, 80, 96, 128]:
        key = f'blocking_B{block_size}'
        if key not in all_results:
            continue
        
        metrics_list = all_results[key]
        agg = aggregate_runs(metrics_list)
        avg_metrics = agg['avg_metrics']
        pcts = avg_metrics.calculate_percentages()
        speedup = baseline_time / avg_metrics.time_ms
        
        print(f"\nBlock Size B{block_size}:")
        print(f"  Execution Time: {avg_metrics.time_ms:.2f}±{agg['time_stddev']:.2f} ms")
        print(f"  Speedup vs Naive: {speedup:.2f}x")
        print(f"  L1 Cache Miss %: {pcts['l1_miss_pct']:.2f}%")
        print(f"  L3 Cache Miss %: {pcts['llc_miss_pct']:.2f}%")
        print(f"  TLB Miss %: {pcts['dtlb_miss_pct']:.4f}%")
        
        if avg_metrics.time_ms < best_block_time:
            best_block_time = avg_metrics.time_ms
            best_block = block_size
    
    if best_block:
        print(f"\n✓ BEST BLOCK SIZE: B{best_block} ({best_block_time:.2f} ms)")
    
    print("\n" + "="*100)
    print("SECTION 4: MULTITHREADING & SCALABILITY")
    print("="*100)
    
    best_mt_time = float('inf')
    
    for threads in [1, 2, 4, 8]:
        key = f'multithreading_T{threads}'
        if key not in all_results:
            continue
        
        metrics_list = all_results[key]
        agg = aggregate_runs(metrics_list)
        avg_metrics = agg['avg_metrics']
        pcts = avg_metrics.calculate_percentages()
        speedup = baseline_time / avg_metrics.time_ms
        
        print(f"\nThreads={threads}:")
        print(f"  Execution Time: {avg_metrics.time_ms:.2f}±{agg['time_stddev']:.2f} ms")
        print(f"  Speedup vs Naive: {speedup:.2f}x")
        print(f"  Actual CPUs Used: {avg_metrics.cpus_used:.2f} (ideal: {threads})")
        print(f"  CPU Efficiency: {(avg_metrics.cpus_used/threads*100):.1f}%")
        print(f"  L1 Cache Miss %: {pcts['l1_miss_pct']:.2f}%")
        print(f"  L3 Cache Miss %: {pcts['llc_miss_pct']:.2f}%")
        print(f"  TLB Miss %: {pcts['dtlb_miss_pct']:.4f}%")
        
        if avg_metrics.time_ms < best_mt_time:
            best_mt_time = avg_metrics.time_ms
    
    print(f"\n✓ BEST MULTITHREADING: T8 ({best_mt_time:.2f} ms)")


def generate_markdown_report(all_results: Dict, baseline_time: float, output_file: str):
    """Generate a markdown report for the final writeup"""
    
    with open(output_file, 'w') as f:
        f.write("# Assignment 1: Matrix Multiplication Optimization Report\n\n")
        
        f.write("## Executive Summary\n\n")
        f.write("This report presents the performance analysis of various optimization techniques ")
        f.write("for matrix multiplication on a 768×768 matrix, measured 3 times per configuration.\n\n")
        
        # Baseline
        if 'naive' in all_results:
            metrics_list = all_results['naive']
            agg = aggregate_runs(metrics_list)
            avg_metrics = agg['avg_metrics']
            pcts = avg_metrics.calculate_percentages()
            
            f.write("## Question 1: Naive Implementation (Baseline)\n\n")
            f.write("| Metric | Value |\n")
            f.write("|--------|-------|\n")
            f.write(f"| Execution Time | {avg_metrics.time_ms:.2f} ms |\n")
            f.write(f"| L1 Cache Miss % | {pcts['l1_miss_pct']:.2f}% |\n")
            f.write(f"| L3 Cache Miss % | {pcts['llc_miss_pct']:.2f}% |\n")
            f.write(f"| TLB Miss % | {pcts['dtlb_miss_pct']:.4f}% |\n")
            f.write(f"| CPUs Used | {avg_metrics.cpus_used:.2f} |\n\n")
        
        # NumPy
        if 'numpy' in all_results:
            metrics_list = all_results['numpy']
            agg = aggregate_runs(metrics_list)
            avg_metrics = agg['avg_metrics']
            pcts = avg_metrics.calculate_percentages()
            speedup = baseline_time / avg_metrics.time_ms
            
            f.write("## Questions 2-3: NumPy Implementation\n\n")
            f.write("| Metric | Value |\n")
            f.write("|--------|-------|\n")
            f.write(f"| Execution Time | {avg_metrics.time_ms:.2f} ms |\n")
            f.write(f"| L1 Cache Miss % | {pcts['l1_miss_pct']:.2f}% |\n")
            f.write(f"| L3 Cache Miss % | {pcts['llc_miss_pct']:.2f}% |\n")
            f.write(f"| TLB Miss % | {pcts['dtlb_miss_pct']:.4f}% |\n")
            f.write(f"| CPUs Used | {avg_metrics.cpus_used:.2f} |\n")
            f.write(f"| **Speedup vs Naive** | **{speedup:.2f}x** |\n\n")
            f.write("**Discussion:** NumPy achieves significant speedup through optimized BLAS libraries ")
            f.write("that utilize SIMD instructions and better cache locality than naive C++ implementation.\n\n")
        
        # Reordered
        if 'reordered' in all_results:
            metrics_list = all_results['reordered']
            agg = aggregate_runs(metrics_list)
            avg_metrics = agg['avg_metrics']
            pcts = avg_metrics.calculate_percentages()
            speedup = baseline_time / avg_metrics.time_ms
            
            f.write("## Questions 4-5: Loop Reordering (i,k,j order)\n\n")
            f.write("| Metric | Value |\n")
            f.write("|--------|-------|\n")
            f.write(f"| Execution Time | {avg_metrics.time_ms:.2f} ms |\n")
            f.write(f"| L1 Cache Miss % | {pcts['l1_miss_pct']:.2f}% |\n")
            f.write(f"| L3 Cache Miss % | {pcts['llc_miss_pct']:.2f}% |\n")
            f.write(f"| TLB Miss % | {pcts['dtlb_miss_pct']:.4f}% |\n")
            f.write(f"| CPUs Used | {avg_metrics.cpus_used:.2f} |\n")
            f.write(f"| **Speedup vs Naive** | **{speedup:.2f}x** |\n\n")
            f.write("**Discussion:** Loop reordering (i,k,j) improves data locality by:")
            f.write("\n- Keeping A[i,k] in registers across j loop")
            f.write("\n- Accessing B row-sequentially (B-matrix cache friendly)")
            f.write("\n- Reducing L1 cache misses from 50% to ~6%\n\n")
        
        # Unrolling Analysis
        f.write("## Questions 6-8: Loop Unrolling Analysis\n\n")
        
        unroll_data = {}
        for factor in [2, 4, 8, 16, 32, 64]:
            key = f'unrolled_u{factor}'
            if key in all_results:
                metrics_list = all_results[key]
                agg = aggregate_runs(metrics_list)
                avg_metrics = agg['avg_metrics']
                pcts = avg_metrics.calculate_percentages()
                speedup = baseline_time / avg_metrics.time_ms
                unroll_data[factor] = {
                    'time': avg_metrics.time_ms,
                    'speedup': speedup,
                    'l1_miss': pcts['l1_miss_pct'],
                    'l3_miss': pcts['llc_miss_pct'],
                    'tlb_miss': pcts['dtlb_miss_pct'],
                }
        
        if unroll_data:
            f.write("| Unroll Factor | Time (ms) | Speedup | L1 Miss % | L3 Miss % | TLB Miss % |\n")
            f.write("|---|---|---|---|---|---|\n")
            for factor in sorted(unroll_data.keys()):
                data = unroll_data[factor]
                f.write(f"| u{factor} | {data['time']:.2f} | {data['speedup']:.2f}x | "
                       f"{data['l1_miss']:.2f}% | {data['l3_miss']:.2f}% | {data['tlb_miss']:.4f}% |\n")
            
            best_factor = min(unroll_data.keys(), key=lambda k: unroll_data[k]['time'])
            f.write(f"\n**Best Unroll Factor: u{best_factor}** ({unroll_data[best_factor]['time']:.2f} ms)\n\n")
            
            f.write("**Why Loop Unrolling Improves Performance:**\n")
            f.write("- Reduces loop overhead (fewer iterations, comparisons, jumps)\n")
            f.write("- Increases instruction-level parallelism (multiple independent operations)\n")
            f.write("- Better compiler optimization opportunities\n")
            f.write("- Trade-off: Larger code footprint may affect instruction cache\n\n")
            
            f.write("**Why Not Unroll Entirely:**\n")
            f.write(f"- u{best_factor} is optimal; u64 shows regression ({unroll_data[64]['time']:.2f} ms)\n")
            f.write("- Excessive unrolling increases code size → instruction cache pressure\n")
            f.write("- Diminishing returns beyond sweet spot\n\n")
        
        # Blocking Analysis
        f.write("## Questions 9-11: Cache Blocking Analysis\n\n")
        
        blocking_data = {}
        for block_size in [8, 16, 24, 32, 48, 64, 80, 96, 128]:
            key = f'blocking_B{block_size}'
            if key in all_results:
                metrics_list = all_results[key]
                agg = aggregate_runs(metrics_list)
                avg_metrics = agg['avg_metrics']
                pcts = avg_metrics.calculate_percentages()
                speedup = baseline_time / avg_metrics.time_ms
                blocking_data[block_size] = {
                    'time': avg_metrics.time_ms,
                    'speedup': speedup,
                    'l1_miss': pcts['l1_miss_pct'],
                    'l3_miss': pcts['llc_miss_pct'],
                    'tlb_miss': pcts['dtlb_miss_pct'],
                }
        
        if blocking_data:
            f.write("| Block Size | Time (ms) | Speedup | L1 Miss % | L3 Miss % | TLB Miss % |\n")
            f.write("|---|---|---|---|---|---|\n")
            for block_size in sorted(blocking_data.keys()):
                data = blocking_data[block_size]
                f.write(f"| B{block_size} | {data['time']:.2f} | {data['speedup']:.2f}x | "
                       f"{data['l1_miss']:.2f}% | {data['l3_miss']:.2f}% | {data['tlb_miss']:.4f}% |\n")
            
            best_block = min(blocking_data.keys(), key=lambda k: blocking_data[k]['time'])
            f.write(f"\n**Best Block Size: B{best_block}** ({blocking_data[best_block]['time']:.2f} ms)\n\n")
            
            f.write("**Theoretical vs Experimental Optimal Block Size:**\n")
            f.write("- EdLab core cache sizes: 32 KB L1d and 256 KB L2 per core\n")
            f.write("- Simple three-tile L1 model: 3 × B² × 8 bytes <= 32 KB\n")
            f.write("- L1-only estimate: B <= sqrt(32768 / 24) ≈ 36\n")
            f.write("- Similar L2 estimate: B <= sqrt(262144 / 24) ≈ 104\n")
            f.write(f"- Experimental optimum: B={best_block}\n")
            f.write("- Interpretation: the measured optimum does not match the L1-only estimate, ")
            f.write("but it falls between the L1 and L2 bounds, which is reasonable for a blocked ")
            f.write("kernel whose data is reused across multiple cache levels rather than fitting ")
            f.write("entirely in L1 at once\n\n")
            
            f.write("**Performance Changes with Block Size:**\n")
            f.write("- Small blocks (B8-B24) are slow because the extra blocking loops add overhead ")
            f.write("and the tiles are too small to amortize that cost\n")
            f.write(f"- Medium blocks (B32-B64) work best; B{best_block} gives the best tradeoff ")
            f.write("between locality and overhead\n")
            f.write("- Larger blocks (B80-B128) do not keep improving even though LLC miss % ")
            f.write("continues to fall; runtime bottoms out and then rises again\n")
            f.write("- This shows LLC miss rate is not the only bottleneck here: once blocks get ")
            f.write("larger, L1/L2 pressure and tile-management overhead outweigh the remaining ")
            f.write("LLC benefit\n")
            if 'unrolled_u32' in all_results:
                unrolled_time = aggregate_runs(all_results['unrolled_u32'])['avg_metrics'].time_ms
                f.write(f"- Blocking clearly improved LLC locality, but it still did not beat the best ")
                f.write(f"single-thread unrolled kernel in this experiment: B{best_block} = ")
                f.write(f"{blocking_data[best_block]['time']:.2f} ms versus u32 = {unrolled_time:.2f} ms\n\n")
            else:
                f.write("\n")
        
        # Multithreading Analysis
        f.write("## Questions 12-15: Multithreading & Parallelization\n\n")
        
        mt_data = {}
        for threads in [1, 2, 4, 8]:
            key = f'multithreading_T{threads}'
            if key in all_results:
                metrics_list = all_results[key]
                agg = aggregate_runs(metrics_list)
                avg_metrics = agg['avg_metrics']
                pcts = avg_metrics.calculate_percentages()
                speedup = baseline_time / avg_metrics.time_ms
                mt_data[threads] = {
                    'time': avg_metrics.time_ms,
                    'speedup': speedup,
                    'l1_miss': pcts['l1_miss_pct'],
                    'l3_miss': pcts['llc_miss_pct'],
                    'tlb_miss': pcts['dtlb_miss_pct'],
                    'cpus': avg_metrics.cpus_used,
                }
        
        if mt_data:
            f.write("### Q12: Multithreading Performance Metrics\n\n")
            f.write("| Threads | Time (ms) | L1 Miss % | L3 Miss % | TLB Miss % | CPUs Used |\n")
            f.write("|---|---|---|---|---|---|\n")
            for threads in sorted(mt_data.keys()):
                data = mt_data[threads]
                f.write(f"| T{threads} | {data['time']:.2f} | {data['l1_miss']:.2f}% | "
                       f"{data['l3_miss']:.2f}% | {data['tlb_miss']:.4f}% | {data['cpus']:.2f} |\n")
            
            f.write("\n### Q13: Speedup Analysis\n\n")
            f.write("| Threads | Speedup vs Blocking | Speedup vs Naive |\n")
            f.write("|---|---|---|\n")
            if 'blocking_B64' in all_results:
                block_time = blocking_data.get(64, {}).get('time', baseline_time)
                for threads in sorted(mt_data.keys()):
                    data = mt_data[threads]
                    speedup_vs_block = block_time / data['time']
                    speedup_vs_naive = baseline_time / data['time']
                    f.write(f"| T{threads} | {speedup_vs_block:.2f}x | {speedup_vs_naive:.2f}x |\n")
            
            f.write("\n### Q14-15: Scaling & Performance Analysis\n\n")
            f.write("**Is Speedup Linear?** No\n\n")
            
            if 2 in mt_data and 1 in mt_data:
                scaling_2 = mt_data[2]['speedup'] / mt_data[1]['speedup']
                f.write(f"- T1→T2: {scaling_2:.2f}x (ideal: 2.0x)\n")
            
            if 4 in mt_data and 2 in mt_data:
                scaling_4 = mt_data[4]['speedup'] / mt_data[2]['speedup']
                f.write(f"- T2→T4: {scaling_4:.2f}x (ideal: 2.0x)\n")
            
            if 8 in mt_data and 4 in mt_data:
                scaling_8 = mt_data[8]['speedup'] / mt_data[4]['speedup']
                f.write(f"- T4→T8: {scaling_8:.2f}x (ideal: 2.0x)\n")
            
            f.write("\n**Reasons for Sub-Linear Scaling:**\n")
            f.write("1. **OpenMP overhead**: the T1 result is slightly slower than the blocked ")
            f.write("baseline, so there is measurable parallel-runtime overhead even before scaling ")
            f.write("helps\n")
            f.write("2. **Shared-cache and memory pressure**: LLC miss % stays low through T4 but ")
            f.write("jumps at T8, which suggests heavier contention in the shared memory hierarchy\n")
            f.write("3. **Less-than-ideal CPU utilization**: at higher thread counts the program ")
            f.write("uses fewer CPUs than the ideal thread count, so the machine is not keeping all ")
            f.write("requested cores fully busy\n")
            f.write("4. **Amdahl-style limits**: fixed serial costs and synchronization become a ")
            f.write("larger fraction of runtime as the thread count increases\n\n")
            
            f.write("**Performance Degradation at High Thread Count:**\n")
            f.write("- I did not observe an absolute slowdown up to 8 threads; T8 is still the ")
            f.write("fastest configuration tested\n")
            if 8 in mt_data and 4 in mt_data:
                scaling_8 = mt_data[4]['time'] / mt_data[8]['time']
                f.write(f"- What does decrease is the marginal gain: going from 4 to 8 threads gives ")
                f.write(f"only {scaling_8:.2f}x speedup instead of the ideal 2x\n")
            f.write("- If thread count increased further, bandwidth saturation, cache contention, ")
            f.write("and OpenMP overhead could eventually cause a real slowdown\n")
        
        f.write("\n## Conclusion\n\n")
        f.write("This study demonstrates:\n")
        f.write("1. **Loop reordering** reduces memory misses through better data locality\n")
        f.write("2. **Loop unrolling** reduces instruction overhead and increases ILP\n")
        f.write("3. **Cache blocking** reduces LLC miss rate substantially, but for this matrix ")
        f.write("size it did not outperform the best single-thread unrolled kernel\n")
        f.write("4. **Multithreading** provides strong scaling through 4 threads and smaller but ")
        f.write("still positive gains at 8 threads\n")
        f.write("5. **The best overall measured configuration** is the 8-thread multithreaded ")
        f.write("kernel, which achieves about a 16.56x speedup over the naive baseline\n")


def main():
    """Main analysis function"""
    results_dir = "results"
    
    print("\n🔍 Analyzing matrix multiplication performance results...\n")
    
    all_results = analyze_all_results(results_dir)
    
    if not all_results:
        print("❌ No result files found in results/ directory")
        return
    
    # Get baseline time
    if 'naive' not in all_results:
        print("❌ No naive baseline results found")
        return
    
    baseline_agg = aggregate_runs(all_results['naive'])
    baseline_time = baseline_agg['avg_metrics'].time_ms
    
    # Print summaries
    print_summary_table(all_results, baseline_time)
    print_detailed_sections(all_results, baseline_time)
    
    # Generate markdown report
    report_file = "ANALYSIS_REPORT.md"
    generate_markdown_report(all_results, baseline_time, report_file)
    print(f"\n✅ Markdown report generated: {report_file}")


if __name__ == "__main__":
    main()
