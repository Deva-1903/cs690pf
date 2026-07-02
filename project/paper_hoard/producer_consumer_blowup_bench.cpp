// Paper 2 (Hoard) — Benchmark 3: producer-consumer memory blowup.
//
// The paper's blowup argument: when one thread allocates and a different
// thread frees, an allocator with strict per-thread heaps and no return
// path can mark memory as "free in thread A's heap" yet leave thread B
// (the producer) demanding more from the OS, growing RSS unboundedly.
//
// We don't implement allocators here; we drive a fixed allocation pattern
// at whatever allocator is loaded (system or LD_PRELOAD-injected), and we
// record peak RSS so different allocator policies become visible.
//
// Variants:
//   same_thread       : thread allocates and frees (baseline, no transfer)
//   producer_consumer : 1 producer, 1 consumer, fixed-capacity queue
//   ring_transfer     : P threads, allocator hands to (i+1) mod P for free

#include "common.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <mutex>
#include <queue>

using namespace hoardrepro;

namespace {

constexpr size_t kRssSampleEvery = 1024; // workers sample peak RSS occasionally

struct Args {
    std::string variant{"same_thread"};
    int threads{2};
    long ops_per_thread{50000};
    long object_size{64};
    long batch_size{32};
    long queue_capacity{4096};
    int repetition{0};
    std::string notes;
};

void usage(const char* prog) {
    std::fprintf(stderr,
        "usage: %s --variant <same_thread|producer_consumer|ring_transfer> --threads N "
        "--ops-per-thread N [--object-size N] [--batch-size N] [--queue-capacity N] "
        "[--repetition R] [--notes TEXT]\n",
        prog);
}

inline void touch(void* p, size_t n) {
    auto* b = static_cast<volatile uint8_t*>(p);
    if (n) { b[0] = 1; b[n - 1] = 2; }
}

// Bounded blocking queue for producer-consumer / ring variants.
template <typename T>
class BoundedQueue {
public:
    explicit BoundedQueue(size_t cap) : cap_(cap) {}
    void push(T v) {
        std::unique_lock<std::mutex> lk(m_);
        not_full_.wait(lk, [&] { return q_.size() < cap_ || closed_; });
        if (closed_) return;
        q_.push(v);
        not_empty_.notify_one();
    }
    bool pop(T& out) {
        std::unique_lock<std::mutex> lk(m_);
        not_empty_.wait(lk, [&] { return !q_.empty() || closed_; });
        if (q_.empty()) return false;
        out = q_.front(); q_.pop();
        not_full_.notify_one();
        return true;
    }
    void close() {
        std::lock_guard<std::mutex> lk(m_);
        closed_ = true;
        not_full_.notify_all();
        not_empty_.notify_all();
    }
private:
    std::mutex m_;
    std::condition_variable not_full_, not_empty_;
    std::queue<T> q_;
    size_t cap_;
    bool closed_{false};
};

int run_same_thread(const Args& a) {
    Barrier ready(a.threads + 1), start(a.threads + 1);
    std::vector<std::thread> ws; ws.reserve(a.threads);
    std::vector<uint64_t> checksums(a.threads, 0);
    for (int t = 0; t < a.threads; ++t) {
        ws.emplace_back([&, t] {
            uint64_t c = 0;
            ready.wait();
            start.wait();
            for (long i = 0; i < a.ops_per_thread; ++i) {
                void* p = std::malloc(a.object_size);
                if (!p) { checksums[t] = 0; return; }
                touch(p, a.object_size);
                c += reinterpret_cast<uintptr_t>(p) >> 4;
                std::free(p);
            }
            checksums[t] = c;
        });
    }
    ready.wait();
    double t0 = seconds_now();
    start.wait();
    for (auto& th : ws) th.join();
    double t1 = seconds_now();

    uint64_t sum = 0; for (auto v : checksums) sum += v;
    escape(sum);
    long peak = rss_kb(true);
    emit_kv("elapsed_seconds", t1 - t0);
    emit_kv("ops_per_second", double(a.threads) * a.ops_per_thread / std::max(t1 - t0, 1e-12));
    emit_kv("peak_rss_kb", static_cast<long long>(peak));
    emit_kv("checksum", static_cast<long long>(sum));
    return 0;
}

int run_producer_consumer(const Args& a) {
    if (a.threads < 2) { std::fprintf(stderr, "producer_consumer needs >= 2 threads\n"); return 1; }
    int producers = a.threads / 2;
    int consumers = a.threads - producers;
    BoundedQueue<void*> q(a.queue_capacity);

    Barrier ready(a.threads + 1), start(a.threads + 1);
    std::vector<std::thread> ws; ws.reserve(a.threads);
    std::atomic<long> produced{0};
    long total_to_produce = a.ops_per_thread * producers;
    std::vector<uint64_t> alloc_checksum(producers, 0);
    std::vector<uint64_t> free_checksum(consumers, 0);

    for (int p = 0; p < producers; ++p) {
        ws.emplace_back([&, p] {
            uint64_t c = 0;
            ready.wait(); start.wait();
            for (long i = 0; i < a.ops_per_thread; ++i) {
                void* ptr = std::malloc(a.object_size);
                if (!ptr) return;
                touch(ptr, a.object_size);
                c += reinterpret_cast<uintptr_t>(ptr) >> 4;
                q.push(ptr);
                ++produced;
            }
            alloc_checksum[p] = c;
        });
    }
    for (int c = 0; c < consumers; ++c) {
        ws.emplace_back([&, c] {
            uint64_t cs = 0;
            ready.wait(); start.wait();
            void* ptr = nullptr;
            while (true) {
                if (!q.pop(ptr)) break;
                cs += reinterpret_cast<uintptr_t>(ptr) >> 4;
                std::free(ptr);
                if ((cs & (kRssSampleEvery - 1)) == 0) {
                    // Touch RSS path so getrusage updates; cheap.
                    (void)rss_kb(false);
                }
                if (produced.load() >= total_to_produce && q.pop(ptr) == false) break;
            }
            free_checksum[c] = cs;
        });
    }

    ready.wait();
    double t0 = seconds_now();
    start.wait();

    // Wait for producers to finish, then close the queue.
    // Simpler: join producer threads first, then close. But we can't
    // distinguish here, so spin-wait briefly.
    while (produced.load() < total_to_produce) std::this_thread::sleep_for(std::chrono::microseconds(200));
    q.close();
    for (auto& th : ws) th.join();
    double t1 = seconds_now();

    uint64_t sum = 0;
    for (auto v : alloc_checksum) sum += v;
    for (auto v : free_checksum) sum += v;
    escape(sum);

    long peak = rss_kb(true);
    emit_kv("elapsed_seconds", t1 - t0);
    emit_kv("ops_per_second", double(total_to_produce) / std::max(t1 - t0, 1e-12));
    emit_kv("peak_rss_kb", static_cast<long long>(peak));
    emit_kv("checksum", static_cast<long long>(sum));
    return 0;
}

int run_ring_transfer(const Args& a) {
    if (a.threads < 2) { std::fprintf(stderr, "ring_transfer needs >= 2 threads\n"); return 1; }
    int P = a.threads;
    std::vector<std::unique_ptr<BoundedQueue<void*>>> qs;
    qs.reserve(P);
    for (int i = 0; i < P; ++i) qs.push_back(std::make_unique<BoundedQueue<void*>>(a.queue_capacity));

    Barrier ready(P + 1), start(P + 1);
    std::vector<std::thread> ws; ws.reserve(P);
    std::vector<uint64_t> checksum(P, 0);
    std::atomic<int> done_producers{0};

    for (int t = 0; t < P; ++t) {
        ws.emplace_back([&, t] {
            uint64_t c = 0;
            ready.wait(); start.wait();
            int next = (t + 1) % P;
            // Phase 1: this thread allocates, hands to next thread for freeing.
            // Phase 2: this thread also drains its own incoming queue concurrently.
            std::thread freer([&] {
                void* ptr;
                while (qs[t]->pop(ptr)) {
                    uint64_t cc = reinterpret_cast<uintptr_t>(ptr) >> 4;
                    c += cc;
                    std::free(ptr);
                }
            });
            for (long i = 0; i < a.ops_per_thread; ++i) {
                void* ptr = std::malloc(a.object_size);
                if (!ptr) break;
                touch(ptr, a.object_size);
                qs[next]->push(ptr);
            }
            if (++done_producers == P) {
                for (auto& q : qs) q->close();
            }
            freer.join();
            checksum[t] = c;
        });
    }
    ready.wait();
    double t0 = seconds_now();
    start.wait();
    for (auto& th : ws) th.join();
    double t1 = seconds_now();

    uint64_t sum = 0; for (auto v : checksum) sum += v;
    escape(sum);
    long peak = rss_kb(true);
    emit_kv("elapsed_seconds", t1 - t0);
    emit_kv("ops_per_second", double(P) * a.ops_per_thread / std::max(t1 - t0, 1e-12));
    emit_kv("peak_rss_kb", static_cast<long long>(peak));
    emit_kv("checksum", static_cast<long long>(sum));
    return 0;
}

} // namespace

int main(int argc, char** argv) {
    ArgParser ap(argc, argv);
    Args a;
    a.variant = ap.get("--variant", a.variant);
    a.threads = static_cast<int>(ap.getl("--threads", a.threads));
    a.ops_per_thread = ap.getl("--ops-per-thread", a.ops_per_thread);
    a.object_size = ap.getl("--object-size", a.object_size);
    a.batch_size = ap.getl("--batch-size", a.batch_size);
    a.queue_capacity = ap.getl("--queue-capacity", a.queue_capacity);
    a.repetition = static_cast<int>(ap.getl("--repetition", a.repetition));
    a.notes = ap.get("--notes", "");
    if (a.threads <= 0 || a.ops_per_thread <= 0) { usage(argv[0]); return 1; }

    emit_kv("variant", a.variant);
    emit_kv("threads", static_cast<long long>(a.threads));
    emit_kv("ops_per_thread", static_cast<long long>(a.ops_per_thread));
    emit_kv("object_size", static_cast<long long>(a.object_size));
    emit_kv("batch_size", static_cast<long long>(a.batch_size));
    emit_kv("queue_capacity", static_cast<long long>(a.queue_capacity));
    emit_kv("repetition", static_cast<long long>(a.repetition));
    emit_kv("compiler", compiler_id());
    emit_kv("cflags", cflags_id());
    emit_kv("host", hostname_string());
    emit_kv("cpu_model", cpu_model_string());
    emit_kv("date", isodate_now());
    if (!a.notes.empty()) emit_kv("notes", a.notes);

    if (a.variant == "same_thread") return run_same_thread(a);
    if (a.variant == "producer_consumer") return run_producer_consumer(a);
    if (a.variant == "ring_transfer") return run_ring_transfer(a);
    std::fprintf(stderr, "unknown variant: %s\n", a.variant.c_str());
    usage(argv[0]);
    return 1;
}
