#pragma once

// Source-level mini causal profiler.
//
// This is NOT production COZ. It does not use LD_PRELOAD, perf_event,
// DWARF source mapping, breakpoints, or pthread interposition. It is a
// controlled, source-level reproduction of COZ's central ideas:
//
//   1. Progress points: throughput is measured by how often a named
//      progress point is reached.
//   2. Virtual speedup: instead of actually making a target region
//      faster, we simulate an X% speedup by inserting matching pauses
//      in OTHER threads. The thread executing the target sees no pause;
//      every other thread pays a delay proportional to the target's
//      observed runtime times the chosen speedup percent.
//   3. Effective duration: real elapsed wall time minus inserted delay
//      time. Throughput is progress / effective_duration.
//
// Targets are addressed by string name (e.g. "region_a"), not source
// line. ScopedRegion times the actual time spent in a target on the
// current thread; on each exit, it credits the pause budget owed by
// other threads. Worker threads call maybe_pause() periodically to
// "pay" any owed delay.
//
// All state is in a singleton Profiler accessed via profiler().

#include <atomic>
#include <chrono>
#include <cstdint>
#include <mutex>
#include <string>
#include <thread>
#include <unordered_map>
#include <vector>

namespace minicoz {

using clock_t = std::chrono::steady_clock;

struct ProgressCounter {
    std::atomic<uint64_t> count{0};
};

class Profiler {
public:
    static Profiler& instance();

    // Configure the experiment for this process. Call before workers run.
    // target_name == "" disables virtual speedups (baseline / conventional).
    void configure(const std::string& target_name,
                   double speedup_percent);

    // Reset all counters. Call between repetitions if reusing a process.
    void reset();

    // Mark the start/end of an experiment for timing accounting.
    void start();
    void stop();

    // True if the profiler is the active target equal to name.
    bool is_target(const std::string& name) const;

    // Increment the named progress point counter.
    void progress(const std::string& name);

    // Read a progress count (0 if missing).
    uint64_t progress_count(const std::string& name) const;

    // Sum of all progress counts, useful when only one is used.
    uint64_t total_progress() const;

    // Real elapsed time of the experiment in seconds.
    double real_seconds() const;

    // Inserted delay seconds across all threads.
    double inserted_delay_seconds() const;

    // Effective seconds = real - inserted_delay (clamped to >= small epsilon).
    double effective_seconds() const;

    // Cumulative measured time (seconds) the executing threads spent inside
    // the named region. Used by the analyzer for conventional comparison.
    double region_seconds(const std::string& name) const;

    // Internal: called by ScopedRegion at the end of a target region.
    // Adds (elapsed * speedup_fraction) nanoseconds to the global "owed
    // pause" budget that other threads must pay.
    void note_target_exit_ns(uint64_t elapsed_ns);

    // Internal: called by ScopedRegion to record raw region timing.
    void note_region_ns(const std::string& name, uint64_t elapsed_ns);

    // Worker threads call this periodically. If pause budget has been
    // credited by other threads, this thread sleeps for its share.
    // The executing target thread itself does not pause when inside
    // the target (managed by ScopedRegion).
    void maybe_pause();

    // Active target name (empty if none).
    const std::string& target() const { return target_; }

    // Speedup percent currently configured.
    double speedup_percent() const { return speedup_percent_; }

    friend class ScopedRegion;

private:
    Profiler() = default;

    std::string target_;
    double speedup_percent_{0.0};
    double speedup_fraction_{0.0};

    clock_t::time_point start_tp_{};
    clock_t::time_point stop_tp_{};
    bool running_{false};

    // Global pause budget in nanoseconds owed across all threads.
    std::atomic<uint64_t> owed_pause_ns_{0};
    // Total nanoseconds actually slept by all worker threads.
    std::atomic<uint64_t> inserted_delay_ns_{0};
    // Number of times this thread is currently inside the target region.
    // While > 0, maybe_pause() returns immediately for this thread.
    static thread_local int target_depth_;

    mutable std::mutex regions_mu_;
    std::unordered_map<std::string, uint64_t> region_ns_;

    mutable std::mutex progress_mu_;
    std::unordered_map<std::string, ProgressCounter> progress_counts_;
};

inline Profiler& profiler() { return Profiler::instance(); }

// RAII helper. Wrap a code region you might want to virtually speed up.
//   { ScopedRegion r("region_a"); ... do work ... }
// On entry: marks the thread as inside the named target if name matches
// the active target. On exit: records elapsed time and, if it was the
// active target, credits the pause budget owed by other threads.
class ScopedRegion {
public:
    explicit ScopedRegion(const std::string& name);
    ~ScopedRegion();

    ScopedRegion(const ScopedRegion&) = delete;
    ScopedRegion& operator=(const ScopedRegion&) = delete;

private:
    std::string name_;
    bool is_target_;
    clock_t::time_point start_;
};

} // namespace minicoz
