#include "mini_causal_profiler.h"

#include <algorithm>
#include <cstdint>

namespace minicoz {

thread_local int Profiler::target_depth_ = 0;

Profiler& Profiler::instance() {
    static Profiler p;
    return p;
}

void Profiler::configure(const std::string& target_name,
                         double speedup_percent) {
    target_ = target_name;
    speedup_percent_ = speedup_percent;
    speedup_fraction_ = std::max(0.0, std::min(speedup_percent / 100.0, 1.0));
}

void Profiler::reset() {
    owed_pause_ns_.store(0);
    inserted_delay_ns_.store(0);
    {
        std::lock_guard<std::mutex> lk(regions_mu_);
        region_ns_.clear();
    }
    {
        std::lock_guard<std::mutex> lk(progress_mu_);
        progress_counts_.clear();
    }
    running_ = false;
}

void Profiler::start() {
    start_tp_ = clock_t::now();
    running_ = true;
}

void Profiler::stop() {
    stop_tp_ = clock_t::now();
    running_ = false;
}

bool Profiler::is_target(const std::string& name) const {
    return !target_.empty() && name == target_;
}

void Profiler::progress(const std::string& name) {
    std::lock_guard<std::mutex> lk(progress_mu_);
    progress_counts_[name].count.fetch_add(1, std::memory_order_relaxed);
}

uint64_t Profiler::progress_count(const std::string& name) const {
    std::lock_guard<std::mutex> lk(progress_mu_);
    auto it = progress_counts_.find(name);
    if (it == progress_counts_.end()) return 0;
    return it->second.count.load(std::memory_order_relaxed);
}

uint64_t Profiler::total_progress() const {
    std::lock_guard<std::mutex> lk(progress_mu_);
    uint64_t sum = 0;
    for (const auto& kv : progress_counts_) {
        sum += kv.second.count.load(std::memory_order_relaxed);
    }
    return sum;
}

double Profiler::real_seconds() const {
    auto end = running_ ? clock_t::now() : stop_tp_;
    auto ns = std::chrono::duration_cast<std::chrono::nanoseconds>(
                  end - start_tp_).count();
    return static_cast<double>(ns) / 1e9;
}

double Profiler::inserted_delay_seconds() const {
    return static_cast<double>(inserted_delay_ns_.load()) / 1e9;
}

double Profiler::effective_seconds() const {
    double r = real_seconds();
    double d = inserted_delay_seconds();
    double e = r - d;
    if (e < 1e-9) e = 1e-9;
    return e;
}

double Profiler::region_seconds(const std::string& name) const {
    std::lock_guard<std::mutex> lk(regions_mu_);
    auto it = region_ns_.find(name);
    if (it == region_ns_.end()) return 0.0;
    return static_cast<double>(it->second) / 1e9;
}

void Profiler::note_target_exit_ns(uint64_t elapsed_ns) {
    if (speedup_fraction_ <= 0.0) return;
    auto add = static_cast<uint64_t>(
        static_cast<double>(elapsed_ns) * speedup_fraction_);
    if (add == 0) return;
    owed_pause_ns_.fetch_add(add, std::memory_order_relaxed);
}

void Profiler::note_region_ns(const std::string& name, uint64_t elapsed_ns) {
    std::lock_guard<std::mutex> lk(regions_mu_);
    region_ns_[name] += elapsed_ns;
}

void Profiler::maybe_pause() {
    // Threads currently executing the target region don't pause; they get
    // the "virtual speedup" effect because everyone else slows down.
    if (target_depth_ > 0) return;
    if (target_.empty()) return;

    uint64_t want = owed_pause_ns_.load(std::memory_order_relaxed);
    while (want > 0) {
        // Pay up to 1 ms at a time to keep latency bounded.
        uint64_t pay = want > 1'000'000ULL ? 1'000'000ULL : want;
        if (owed_pause_ns_.compare_exchange_weak(
                want, want - pay,
                std::memory_order_relaxed, std::memory_order_relaxed)) {
            auto t0 = clock_t::now();
            std::this_thread::sleep_for(std::chrono::nanoseconds(pay));
            auto t1 = clock_t::now();
            uint64_t actual = std::chrono::duration_cast<std::chrono::nanoseconds>(
                                  t1 - t0).count();
            inserted_delay_ns_.fetch_add(actual, std::memory_order_relaxed);
            return; // pay one chunk per call to limit interference
        }
    }
}

ScopedRegion::ScopedRegion(const std::string& name)
    : name_(name),
      is_target_(profiler().is_target(name)),
      start_(clock_t::now()) {
    if (is_target_) {
        ++Profiler::target_depth_;
    }
}

ScopedRegion::~ScopedRegion() {
    auto end = clock_t::now();
    auto ns = std::chrono::duration_cast<std::chrono::nanoseconds>(
                  end - start_).count();
    profiler().note_region_ns(name_, ns);
    if (is_target_) {
        profiler().note_target_exit_ns(ns);
        --Profiler::target_depth_;
    }
}

} // namespace minicoz
