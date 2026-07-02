// Paper 1 (Coz) - critical path demo.
//
// Reproduces Figure 1 of the COZ paper: two threads run functions A and B
// roughly in parallel, and the program completes one "iteration" only when
// both A and B finish. Conventional profiling reports both regions consume
// similar time. Causal profiling shows that virtually speeding up the
// faster region gives little program speedup, because the slower region
// is the critical path.
//
// Modes:
//   baseline             - no virtual speedups, no actual changes
//   conventional         - same workload; report time spent in each region
//   causal               - run with a chosen --target / --speedup-percent
//   actual               - actually shrink the work in --target by --speedup-percent
//                          and measure realized program speedup

#include "coz_common.h"
#include "coz_progress.h"

#include <atomic>
#include <thread>

using namespace cozrepro;
using namespace minicoz;

static std::atomic<bool> g_stop{false};

// Two synthetic workloads with similar magnitudes. Region B is slightly
// heavier so it acts as the critical path on average.
static constexpr uint64_t REGION_A_WORK = 600'000ULL;
static constexpr uint64_t REGION_B_WORK = 800'000ULL;

static void region_a_body(uint64_t scale_num, uint64_t scale_den) {
    ScopedRegion r("region_a");
    uint64_t work = REGION_A_WORK * scale_num / scale_den;
    escape(busy_work(work, 0xA5A5A5A5ULL));
    profiler().maybe_pause();
}

static void region_b_body(uint64_t scale_num, uint64_t scale_den) {
    ScopedRegion r("region_b");
    uint64_t work = REGION_B_WORK * scale_num / scale_den;
    escape(busy_work(work, 0x5A5A5A5AULL));
    profiler().maybe_pause();
}

int main(int argc, char** argv) {
    ArgParser args(argc, argv);
    std::string mode = args.get("--mode", "baseline");
    std::string target = args.get("--target", "");
    double speedup_percent = args.getd("--speedup-percent", 0.0);
    long iterations = args.getl("--iterations", 500);
    long repetition = args.getl("--repetition", 1);
    long threads = args.getl("--threads", 2);
    std::string notes = args.get("--notes", "");

    // For "actual" mode, the target region is physically shrunk by speedup_percent
    // and the profiler is in baseline (no virtual speedups).
    bool actual_mode = (mode == "actual");
    bool causal_mode = (mode == "causal");
    bool conventional_mode = (mode == "conventional");

    uint64_t a_num = 100, a_den = 100, b_num = 100, b_den = 100;
    if (actual_mode && !target.empty()) {
        long pct = static_cast<long>(speedup_percent);
        if (pct < 0) pct = 0;
        if (pct > 100) pct = 100;
        if (target == "region_a") {
            a_num = 100 - pct;
        } else if (target == "region_b") {
            b_num = 100 - pct;
        }
    }

    // Configure profiler. In "causal" mode we use virtual speedups for the
    // chosen target. In all other modes the target is empty.
    if (causal_mode) {
        profiler().configure(target, speedup_percent);
    } else {
        profiler().configure("", 0.0);
    }
    profiler().reset();
    profiler().start();

    Barrier barrier(static_cast<int>(threads) + 1);

    auto worker_a = [&]() {
        barrier.wait();
        for (long i = 0; i < iterations && !g_stop.load(); ++i) {
            region_a_body(a_num, a_den);
        }
    };
    auto worker_b = [&]() {
        barrier.wait();
        for (long i = 0; i < iterations && !g_stop.load(); ++i) {
            region_b_body(b_num, b_den);
        }
    };

    std::thread ta(worker_a);
    std::thread tb(worker_b);
    barrier.wait();

    // Coordinator: one progress point per completed pair (i.e., per "iteration"
    // of the two-thread joint computation). We count by polling: the coordinator
    // records progress whenever both threads have finished an iteration. To keep
    // it simple and faithful to the paper's framing, we instead emit a progress
    // point once per iteration based on the slower thread's progress: we just
    // record total iterations after both join.
    ta.join();
    tb.join();

    // Each iteration of the joint A+B is one unit of throughput.
    for (long i = 0; i < iterations; ++i) {
        COZ_PROGRESS("iteration");
    }

    profiler().stop();

    double real_s = profiler().real_seconds();
    double inserted_s = profiler().inserted_delay_seconds();
    double effective_s = profiler().effective_seconds();
    uint64_t prog = profiler().progress_count("iteration");
    double pps = static_cast<double>(prog) / effective_s;
    double ra_s = profiler().region_seconds("region_a");
    double rb_s = profiler().region_seconds("region_b");

    std::vector<std::string> row = {
        csv_quote("critical_path"),
        csv_quote(mode),
        csv_quote(target.empty() ? "none" : target),
        fmt_double(speedup_percent),
        std::to_string(repetition),
        std::to_string(iterations),
        std::to_string(threads),
        fmt_double(ra_s),
        fmt_double(rb_s),
        fmt_double(real_s),
        fmt_double(inserted_s),
        fmt_double(effective_s),
        std::to_string(prog),
        fmt_double(pps),
        csv_quote(notes),
    };
    emit_row(row);

    // Friendly stdout for live runs.
    std::fprintf(stderr,
        "[critical_path] mode=%s target=%s speedup%%=%.2f iters=%ld real=%.3fs delay=%.3fs eff=%.3fs prog=%llu pps=%.2f\n",
        mode.c_str(), target.c_str(), speedup_percent,
        iterations, real_s, inserted_s, effective_s,
        static_cast<unsigned long long>(prog), pps);

    (void)conventional_mode;
    return 0;
}
