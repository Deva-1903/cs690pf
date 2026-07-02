// Paper 1 (Coz) - contention demo.
//
// Multiple worker threads alternate between three regions:
//   contended_lock_region: take a global mutex briefly (highly contended)
//   useful_work_region:    do CPU work outside the lock
//   noncritical_work_region: extra work not on the throughput critical path
//
// Throughput is measured by completed work units. Virtually speeding up
// the contended_lock_region can produce flat or negative program speedup
// because making one thread's lock region "faster" lets it re-take the
// lock sooner and starve others, increasing contention. This is the
// downward-slope behavior the paper highlights.
//
// Modes:
//   baseline      - no virtual speedups, no fix
//   causal        - virtual speedup experiment
//   actual_fix    - replace mutex-protected critical section with an atomic
//                   fetch-add and reduce lock frequency. Measures real win.

#include "coz_common.h"
#include "coz_progress.h"

#include <atomic>
#include <mutex>
#include <thread>

using namespace cozrepro;
using namespace minicoz;

static std::mutex g_mu;
static long g_counter = 0;
static std::atomic<long> g_atomic_counter{0};

static constexpr uint64_t CRIT_WORK = 8'000ULL;     // small in-lock work
static constexpr uint64_t USEFUL_WORK = 80'000ULL;
static constexpr uint64_t NONCRIT_WORK = 60'000ULL;

int main(int argc, char** argv) {
    ArgParser args(argc, argv);
    std::string mode = args.get("--mode", "baseline");
    std::string target = args.get("--target", "");
    double speedup_percent = args.getd("--speedup-percent", 0.0);
    long threads = args.getl("--threads", 4);
    long iterations = args.getl("--iterations", 4000);
    long repetition = args.getl("--repetition", 1);
    std::string notes = args.get("--notes", "");

    bool causal = (mode == "causal");
    bool fix = (mode == "actual_fix");
    if (causal) profiler().configure(target, speedup_percent);
    else profiler().configure("", 0.0);
    profiler().reset();

    std::atomic<uint64_t> lock_attempts{0};
    Barrier barrier(static_cast<int>(threads) + 1);

    auto worker = [&](int tid) {
        barrier.wait();
        uint64_t local_attempts = 0;
        for (long i = 0; i < iterations; ++i) {
            // Critical region.
            {
                ScopedRegion r("contended_lock_region");
                if (fix) {
                    // Lock-free fix: atomic increment, no shared mutex.
                    g_atomic_counter.fetch_add(1, std::memory_order_relaxed);
                    escape(busy_work(CRIT_WORK / 4, tid ^ i));
                } else {
                    std::lock_guard<std::mutex> lk(g_mu);
                    ++g_counter;
                    escape(busy_work(CRIT_WORK, tid ^ i));
                }
                ++local_attempts;
            }
            profiler().maybe_pause();

            // Useful work (drives throughput).
            {
                ScopedRegion r("useful_work_region");
                escape(busy_work(USEFUL_WORK, (tid * 31) ^ i));
            }
            profiler().maybe_pause();
            COZ_PROGRESS("work_unit");

            // Non-critical extra work, not on the throughput path.
            {
                ScopedRegion r("noncritical_work_region");
                escape(busy_work(NONCRIT_WORK, (tid * 17) ^ (i * 13)));
            }
            profiler().maybe_pause();
        }
        lock_attempts.fetch_add(local_attempts, std::memory_order_relaxed);
    };

    profiler().start();
    std::vector<std::thread> ts;
    for (long i = 0; i < threads; ++i) ts.emplace_back(worker, static_cast<int>(i));
    barrier.wait();
    for (auto& t : ts) t.join();
    profiler().stop();

    double real_s = profiler().real_seconds();
    double inserted_s = profiler().inserted_delay_seconds();
    double effective_s = profiler().effective_seconds();
    uint64_t prog = profiler().progress_count("work_unit");
    double pps = static_cast<double>(prog) / effective_s;

    std::vector<std::string> row = {
        csv_quote("contention"),
        csv_quote(mode),
        csv_quote(target.empty() ? "none" : target),
        fmt_double(speedup_percent),
        std::to_string(repetition),
        std::to_string(threads),
        std::to_string(iterations),
        fmt_double(real_s),
        fmt_double(inserted_s),
        fmt_double(effective_s),
        std::to_string(prog),
        fmt_double(pps),
        std::to_string(static_cast<unsigned long long>(lock_attempts.load())),
        csv_quote(notes),
    };
    emit_row(row);
    std::fprintf(stderr,
        "[contention] mode=%s target=%s speedup%%=%.2f threads=%ld real=%.3fs eff=%.3fs pps=%.2f\n",
        mode.c_str(), target.c_str(), speedup_percent, threads, real_s, effective_s, pps);
    return 0;
}
