// Paper 1 (Coz) - SQLite-like indirect-call demo.
//
// Approximates the COZ paper's SQLite case study without modifying SQLite.
// Threads execute many small operations through function-pointer indirection
// (mem_size_like, mutex_leave_like, cache_fetch_like). A causal profile of
// each indirect-call region predicts how much program speedup we would
// see if those tiny indirect calls became cheaper. The "actual_direct"
// mode replaces the function pointers with direct calls and measures the
// realized program speedup, mirroring the SQLite patch the paper applied.
//
// This is NOT real SQLite. It is a deliberately small reproduction of
// the mechanism (small functions, called through a struct of function
// pointers, on the hot path).

#include "coz_common.h"
#include "coz_progress.h"

#include <atomic>
#include <thread>

using namespace cozrepro;
using namespace minicoz;

static constexpr uint64_t MEM_SIZE_WORK = 1'000ULL;
static constexpr uint64_t MUTEX_LEAVE_WORK = 1'200ULL;
static constexpr uint64_t CACHE_FETCH_WORK = 2'000ULL;
static constexpr uint64_t TXN_OUTER_WORK = 25'000ULL;

struct OpsTable {
    uint64_t (*mem_size)(uint64_t);
    uint64_t (*mutex_leave)(uint64_t);
    uint64_t (*cache_fetch)(uint64_t);
};

static uint64_t real_mem_size(uint64_t x) { return busy_work(MEM_SIZE_WORK, x); }
static uint64_t real_mutex_leave(uint64_t x) { return busy_work(MUTEX_LEAVE_WORK, x); }
static uint64_t real_cache_fetch(uint64_t x) { return busy_work(CACHE_FETCH_WORK, x); }

static OpsTable g_ops = { &real_mem_size, &real_mutex_leave, &real_cache_fetch };

int main(int argc, char** argv) {
    ArgParser args(argc, argv);
    std::string mode = args.get("--mode", "baseline_indirect");
    std::string target = args.get("--target", "");
    double speedup_percent = args.getd("--speedup-percent", 0.0);
    long threads = args.getl("--threads", 4);
    long ops_per_thread = args.getl("--operations-per-thread", 5000);
    long repetition = args.getl("--repetition", 1);
    std::string notes = args.get("--notes", "");

    bool causal = (mode == "causal");
    bool actual_direct = (mode == "actual_direct");
    if (causal) profiler().configure(target, speedup_percent);
    else profiler().configure("", 0.0);
    profiler().reset();

    std::atomic<uint64_t> indirect_calls{0};
    Barrier barrier(static_cast<int>(threads) + 1);

    auto worker = [&](int tid) {
        barrier.wait();
        uint64_t local = 0;
        for (long i = 0; i < ops_per_thread; ++i) {
            uint64_t seed = static_cast<uint64_t>(tid) ^ static_cast<uint64_t>(i);
            uint64_t v = 0;

            // mem_size_like: tiny size lookup
            {
                ScopedRegion r("mem_size_like");
                if (actual_direct) v ^= real_mem_size(seed);
                else { v ^= g_ops.mem_size(seed); ++local; }
            }
            profiler().maybe_pause();

            // mutex_leave_like: tiny "leave critical section" helper
            {
                ScopedRegion r("mutex_leave_like");
                if (actual_direct) v ^= real_mutex_leave(seed + 1);
                else { v ^= g_ops.mutex_leave(seed + 1); ++local; }
            }
            profiler().maybe_pause();

            // cache_fetch_like: tiny fetch helper
            {
                ScopedRegion r("cache_fetch_like");
                if (actual_direct) v ^= real_cache_fetch(seed + 2);
                else { v ^= g_ops.cache_fetch(seed + 2); ++local; }
            }
            profiler().maybe_pause();

            // Outer per-transaction work (the rest of the query).
            escape(busy_work(TXN_OUTER_WORK, v));

            COZ_PROGRESS("transaction_completed");
        }
        indirect_calls.fetch_add(local, std::memory_order_relaxed);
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
    uint64_t prog = profiler().progress_count("transaction_completed");
    double pps = static_cast<double>(prog) / effective_s;

    std::vector<std::string> row = {
        csv_quote("sqlite_like_indirect"),
        csv_quote(mode),
        csv_quote(target.empty() ? "none" : target),
        fmt_double(speedup_percent),
        std::to_string(repetition),
        std::to_string(threads),
        std::to_string(ops_per_thread),
        fmt_double(real_s),
        fmt_double(inserted_s),
        fmt_double(effective_s),
        std::to_string(prog),
        fmt_double(pps),
        std::to_string(static_cast<unsigned long long>(indirect_calls.load())),
        csv_quote(notes),
    };
    emit_row(row);
    std::fprintf(stderr,
        "[sqlite_like] mode=%s target=%s speedup%%=%.2f threads=%ld ops=%ld real=%.3fs eff=%.3fs pps=%.2f\n",
        mode.c_str(), target.c_str(), speedup_percent, threads, ops_per_thread,
        real_s, effective_s, pps);
    return 0;
}
