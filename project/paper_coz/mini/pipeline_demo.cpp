// Paper 1 (Coz) - pipeline demo.
//
// A 4-stage pipeline with bounded queues. Items flow:
//   stage_1 (input) -> stage_2 (light compute) -> stage_3 (heavy compute) -> stage_4 (output)
// Stage 3 is the throughput bottleneck. A causal profile should rank
// stage_3 highest. Rebalancing workers from a non-bottleneck stage to
// stage_3 should yield real throughput improvement.

#include "coz_common.h"
#include "coz_progress.h"

#include <atomic>
#include <condition_variable>
#include <deque>
#include <mutex>
#include <thread>

using namespace cozrepro;
using namespace minicoz;

template <typename T>
class BoundedQueue {
public:
    explicit BoundedQueue(size_t cap) : cap_(cap) {}
    void push(T v) {
        std::unique_lock<std::mutex> lk(m_);
        cv_full_.wait(lk, [&] { return q_.size() < cap_ || closed_; });
        if (closed_) return;
        q_.push_back(std::move(v));
        cv_empty_.notify_one();
    }
    bool pop(T& out) {
        std::unique_lock<std::mutex> lk(m_);
        cv_empty_.wait(lk, [&] { return !q_.empty() || closed_; });
        if (q_.empty()) return false;
        out = std::move(q_.front());
        q_.pop_front();
        cv_full_.notify_one();
        return true;
    }
    void close() {
        std::lock_guard<std::mutex> lk(m_);
        closed_ = true;
        cv_empty_.notify_all();
        cv_full_.notify_all();
    }
private:
    size_t cap_;
    std::deque<T> q_;
    std::mutex m_;
    std::condition_variable cv_empty_;
    std::condition_variable cv_full_;
    bool closed_{false};
};

struct Item { uint64_t id; uint64_t value; };

static constexpr uint64_t WORK_STAGE1 = 200'000ULL;
static constexpr uint64_t WORK_STAGE2 = 300'000ULL;
static constexpr uint64_t WORK_STAGE3 = 1'200'000ULL; // bottleneck
static constexpr uint64_t WORK_STAGE4 = 150'000ULL;

int main(int argc, char** argv) {
    ArgParser args(argc, argv);
    std::string mode = args.get("--mode", "baseline");
    std::string target = args.get("--target", "");
    double speedup_percent = args.getd("--speedup-percent", 0.0);
    long items = args.getl("--items", 400);
    long w1 = args.getl("--workers-stage1", 1);
    long w2 = args.getl("--workers-stage2", 1);
    long w3 = args.getl("--workers-stage3", 1);
    long w4 = args.getl("--workers-stage4", 1);
    long repetition = args.getl("--repetition", 1);
    std::string notes = args.get("--notes", "");

    bool causal_mode = (mode == "causal");
    if (causal_mode) {
        profiler().configure(target, speedup_percent);
    } else {
        profiler().configure("", 0.0);
    }
    profiler().reset();

    BoundedQueue<Item> q12(64), q23(64), q34(64);

    auto stage1 = [&](int /*tid*/) {
        while (true) {
            Item it;
            // stage 1 produces sequential items; we share one global counter
            // via a static atomic.
            static std::atomic<uint64_t> next{0};
            uint64_t id = next.fetch_add(1);
            if (id >= static_cast<uint64_t>(items)) break;
            {
                ScopedRegion r("stage_1");
                escape(busy_work(WORK_STAGE1, id ^ 0x11ULL));
                it = Item{id, id};
            }
            profiler().maybe_pause();
            q12.push(it);
        }
    };
    auto stage2 = [&](int /*tid*/) {
        Item it;
        while (q12.pop(it)) {
            {
                ScopedRegion r("stage_2");
                escape(busy_work(WORK_STAGE2, it.id ^ 0x22ULL));
                it.value += 2;
            }
            profiler().maybe_pause();
            q23.push(it);
        }
    };
    auto stage3 = [&](int /*tid*/) {
        Item it;
        while (q23.pop(it)) {
            {
                ScopedRegion r("stage_3");
                escape(busy_work(WORK_STAGE3, it.id ^ 0x33ULL));
                it.value += 3;
            }
            profiler().maybe_pause();
            q34.push(it);
        }
    };
    auto stage4 = [&](int /*tid*/) {
        Item it;
        while (q34.pop(it)) {
            {
                ScopedRegion r("stage_4");
                escape(busy_work(WORK_STAGE4, it.id ^ 0x44ULL));
                it.value += 4;
            }
            profiler().maybe_pause();
            COZ_PROGRESS("item_completed");
        }
    };

    profiler().start();

    std::vector<std::thread> ts;
    for (long i = 0; i < w1; ++i) ts.emplace_back(stage1, static_cast<int>(i));
    for (long i = 0; i < w2; ++i) ts.emplace_back(stage2, static_cast<int>(i));
    for (long i = 0; i < w3; ++i) ts.emplace_back(stage3, static_cast<int>(i));
    for (long i = 0; i < w4; ++i) ts.emplace_back(stage4, static_cast<int>(i));

    // Drive the pipeline to completion: when all stage1 workers exit, close q12;
    // when q12 drains, close q23; etc. Simpler: join stage1 first, then close
    // downstream queues in order as their feeders finish.
    // ts layout: w1 then w2 then w3 then w4.
    for (long i = 0; i < w1; ++i) ts[i].join();
    q12.close();
    for (long i = 0; i < w2; ++i) ts[w1 + i].join();
    q23.close();
    for (long i = 0; i < w3; ++i) ts[w1 + w2 + i].join();
    q34.close();
    for (long i = 0; i < w4; ++i) ts[w1 + w2 + w3 + i].join();

    profiler().stop();

    double real_s = profiler().real_seconds();
    double inserted_s = profiler().inserted_delay_seconds();
    double effective_s = profiler().effective_seconds();
    uint64_t prog = profiler().progress_count("item_completed");
    double pps = static_cast<double>(prog) / effective_s;

    std::vector<std::string> row = {
        csv_quote("pipeline"),
        csv_quote(mode),
        csv_quote(target.empty() ? "none" : target),
        fmt_double(speedup_percent),
        std::to_string(repetition),
        std::to_string(items),
        std::to_string(w1),
        std::to_string(w2),
        std::to_string(w3),
        std::to_string(w4),
        fmt_double(real_s),
        fmt_double(inserted_s),
        fmt_double(effective_s),
        std::to_string(prog),
        fmt_double(pps),
        csv_quote(notes),
    };
    emit_row(row);
    std::fprintf(stderr,
        "[pipeline] mode=%s target=%s speedup%%=%.2f items=%ld w=%ld/%ld/%ld/%ld real=%.3fs eff=%.3fs pps=%.2f\n",
        mode.c_str(), target.c_str(), speedup_percent, items, w1, w2, w3, w4,
        real_s, effective_s, pps);
    return 0;
}
