// Paper 2 (Hoard) — Benchmark 2: allocator scalability across threads.
//
// The paper argues a single global heap with one big lock serializes
// allocations and does not scale; scalable allocators reduce contention
// via per-processor heaps. We measure malloc/free throughput as the
// thread count varies. Allocator selection is via LD_PRELOAD from the
// run script; the binary itself only knows about malloc/free and so
// transparently picks up whatever is preloaded.
//
// Variants:
//   malloc_free_same_thread : tight malloc/free pair per op
//   burst_alloc_then_free   : allocate a batch, touch, then free
//   mixed_sizes             : cycle across multiple size classes

#include "common.h"

#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <cstring>

using namespace hoardrepro;

namespace {

struct Args {
    std::string variant{"malloc_free_same_thread"};
    int threads{1};
    long ops_per_thread{200000};
    long object_size{64};
    long batch_size{32};
    int repetition{0};
    std::string notes;
};

void usage(const char* prog) {
    std::fprintf(stderr,
        "usage: %s --variant <malloc_free_same_thread|burst_alloc_then_free|mixed_sizes> "
        "--threads N --ops-per-thread N [--object-size N] [--batch-size N] [--repetition R] [--notes TEXT]\n",
        prog);
}

inline void touch_block(void* p, size_t n) {
    // Force pages to be committed and prevent the compiler from removing the alloc.
    auto* b = static_cast<volatile uint8_t*>(p);
    if (n) { b[0] = 1; b[n - 1] = 2; }
}

void worker_malloc_free(int /*tid*/, long ops, size_t size, uint64_t* checksum) {
    uint64_t c = 0;
    for (long i = 0; i < ops; ++i) {
        void* p = std::malloc(size);
        if (!p) { *checksum = 0; return; }
        touch_block(p, size);
        c += reinterpret_cast<uintptr_t>(p) >> 4;
        std::free(p);
    }
    *checksum = c;
}

void worker_burst(int /*tid*/, long ops, size_t size, size_t batch, uint64_t* checksum) {
    std::vector<void*> live;
    live.reserve(batch);
    long done = 0;
    uint64_t c = 0;
    while (done < ops) {
        long this_batch = std::min<long>(batch, ops - done);
        for (long i = 0; i < this_batch; ++i) {
            void* p = std::malloc(size);
            if (!p) { *checksum = 0; return; }
            touch_block(p, size);
            live.push_back(p);
            c += reinterpret_cast<uintptr_t>(p) >> 4;
        }
        for (void* p : live) std::free(p);
        live.clear();
        done += this_batch;
    }
    *checksum = c;
}

void worker_mixed(int tid, long ops, uint64_t* checksum) {
    // 4 size classes spread across small allocator paths.
    static const size_t kSizes[] = {16, 64, 256, 1024};
    constexpr size_t kClasses = sizeof(kSizes) / sizeof(kSizes[0]);
    uint64_t c = 0;
    // Per-thread RNG so size choices are deterministic per (tid, op).
    std::mt19937_64 rng(0x9E3779B97F4A7C15ULL ^ static_cast<uint64_t>(tid));
    for (long i = 0; i < ops; ++i) {
        size_t sz = kSizes[rng() % kClasses];
        void* p = std::malloc(sz);
        if (!p) { *checksum = 0; return; }
        touch_block(p, sz);
        c += reinterpret_cast<uintptr_t>(p) >> 4;
        std::free(p);
    }
    *checksum = c;
}

int run_variant(const Args& a) {
    Barrier ready(a.threads + 1), start(a.threads + 1);
    std::vector<std::thread> ws; ws.reserve(a.threads);
    std::vector<uint64_t> checksums(a.threads, 0);

    for (int t = 0; t < a.threads; ++t) {
        ws.emplace_back([&, t] {
            ready.wait();
            start.wait();
            if (a.variant == "malloc_free_same_thread") {
                worker_malloc_free(t, a.ops_per_thread, a.object_size, &checksums[t]);
            } else if (a.variant == "burst_alloc_then_free") {
                worker_burst(t, a.ops_per_thread, a.object_size, a.batch_size, &checksums[t]);
            } else if (a.variant == "mixed_sizes") {
                worker_mixed(t, a.ops_per_thread, &checksums[t]);
            }
        });
    }
    ready.wait();
    double t0 = seconds_now();
    start.wait();
    for (auto& th : ws) th.join();
    double t1 = seconds_now();

    uint64_t sum = 0;
    for (auto v : checksums) sum += v;
    escape(sum);
    double elapsed = t1 - t0;
    double total_ops = double(a.threads) * double(a.ops_per_thread);
    emit_kv("elapsed_seconds", elapsed);
    emit_kv("ops_per_second", total_ops / std::max(elapsed, 1e-12));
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
    a.repetition = static_cast<int>(ap.getl("--repetition", a.repetition));
    a.notes = ap.get("--notes", "");
    if (a.threads <= 0 || a.ops_per_thread <= 0) { usage(argv[0]); return 1; }
    if (a.variant != "malloc_free_same_thread" &&
        a.variant != "burst_alloc_then_free" &&
        a.variant != "mixed_sizes") {
        std::fprintf(stderr, "unknown variant: %s\n", a.variant.c_str());
        usage(argv[0]);
        return 1;
    }

    emit_kv("variant", a.variant);
    emit_kv("threads", static_cast<long long>(a.threads));
    emit_kv("ops_per_thread", static_cast<long long>(a.ops_per_thread));
    emit_kv("object_size", static_cast<long long>(a.object_size));
    emit_kv("batch_size", static_cast<long long>(a.batch_size));
    emit_kv("repetition", static_cast<long long>(a.repetition));
    emit_kv("compiler", compiler_id());
    emit_kv("cflags", cflags_id());
    emit_kv("host", hostname_string());
    emit_kv("cpu_model", cpu_model_string());
    emit_kv("date", isodate_now());
    if (!a.notes.empty()) emit_kv("notes", a.notes);
    return run_variant(a);
}
