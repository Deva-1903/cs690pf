// Paper 2 (Hoard) — Benchmark 1: allocator-induced false sharing.
//
// Demonstrates the paper's "passive false sharing" claim: two threads that
// never logically share data can still bounce a cache line if their objects
// were allocated next to each other. Variants:
//   false_shared : one shared malloc'd buffer, threads update adjacent slots
//   padded       : per-thread allocations padded/aligned to a cache line
//   local_reduce : per-thread stack accumulator, write-back once at the end
//
// The compiled binary is one binary; the variant chosen at runtime selects
// memory layout. We never measure setup time; we only time the inner update
// loop after a barrier-synchronized start.

#include "common.h"

#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <new>

using namespace hoardrepro;

namespace {

constexpr size_t kDefaultCacheLine = 64;

// One counter slot in a "false shared" buffer: contiguous in memory.
struct TightSlot {
    volatile uint64_t counter;
};

// Cache-line-padded slot. We allocate via aligned_alloc so the *array* is
// also aligned; the per-element padding then guarantees one slot per line.
struct alignas(kDefaultCacheLine) PaddedSlot {
    volatile uint64_t counter;
    char pad[kDefaultCacheLine - sizeof(uint64_t)];
};
static_assert(sizeof(PaddedSlot) == kDefaultCacheLine, "PaddedSlot must be one cache line");

void* aligned_block(size_t bytes, size_t align) {
    void* p = nullptr;
#if defined(_ISOC11_SOURCE) || defined(__APPLE__) || defined(__linux__)
    if (posix_memalign(&p, align, bytes) != 0) p = nullptr;
#else
    p = std::aligned_alloc(align, ((bytes + align - 1) / align) * align);
#endif
    if (p) std::memset(p, 0, bytes);
    return p;
}

struct Args {
    std::string variant{"false_shared"};
    int threads{1};
    long iterations{1000000};
    int repetition{0};
    size_t cache_line{kDefaultCacheLine};
    std::string notes;
};

void usage(const char* prog) {
    std::fprintf(stderr,
        "usage: %s --variant <false_shared|padded|local_reduce> --threads N "
        "--iterations N [--repetition R] [--cache-line BYTES] [--notes TEXT]\n",
        prog);
}

int run_false_shared(const Args& a) {
    auto* slots = static_cast<TightSlot*>(aligned_block(sizeof(TightSlot) * a.threads, a.cache_line));
    if (!slots) { std::fprintf(stderr, "alloc failed\n"); return 2; }

    Barrier ready(a.threads + 1), start(a.threads + 1);
    std::vector<std::thread> ws;
    ws.reserve(a.threads);
    for (int t = 0; t < a.threads; ++t) {
        ws.emplace_back([&, t] {
            ready.wait();
            start.wait();
            volatile uint64_t* p = &slots[t].counter;
            for (long i = 0; i < a.iterations; ++i) {
                (*p)++;
            }
        });
    }
    ready.wait();
    double t0 = seconds_now();
    start.wait();
    for (auto& th : ws) th.join();
    double t1 = seconds_now();

    uint64_t sum = 0;
    for (int t = 0; t < a.threads; ++t) sum += slots[t].counter;
    escape(sum);
    std::free(slots);

    double elapsed = t1 - t0;
    double total_ops = double(a.threads) * double(a.iterations);
    emit_kv("elapsed_seconds", elapsed);
    emit_kv("ops_per_second", total_ops / std::max(elapsed, 1e-12));
    emit_kv("checksum", static_cast<long long>(sum));
    return 0;
}

int run_padded(const Args& a) {
    // Each thread gets an independently-allocated, cache-line-aligned slot.
    // Allocations come from the system allocator; spacing them out is the
    // contrast vs the false_shared variant.
    std::vector<PaddedSlot*> slots(a.threads, nullptr);
    for (int t = 0; t < a.threads; ++t) {
        slots[t] = static_cast<PaddedSlot*>(aligned_block(sizeof(PaddedSlot), a.cache_line));
        if (!slots[t]) { std::fprintf(stderr, "alloc failed\n"); return 2; }
    }

    Barrier ready(a.threads + 1), start(a.threads + 1);
    std::vector<std::thread> ws; ws.reserve(a.threads);
    for (int t = 0; t < a.threads; ++t) {
        ws.emplace_back([&, t] {
            ready.wait();
            start.wait();
            volatile uint64_t* p = &slots[t]->counter;
            for (long i = 0; i < a.iterations; ++i) (*p)++;
        });
    }
    ready.wait();
    double t0 = seconds_now();
    start.wait();
    for (auto& th : ws) th.join();
    double t1 = seconds_now();

    uint64_t sum = 0;
    for (auto* s : slots) sum += s->counter;
    escape(sum);
    for (auto* s : slots) std::free(s);

    double elapsed = t1 - t0;
    double total_ops = double(a.threads) * double(a.iterations);
    emit_kv("elapsed_seconds", elapsed);
    emit_kv("ops_per_second", total_ops / std::max(elapsed, 1e-12));
    emit_kv("checksum", static_cast<long long>(sum));
    return 0;
}

int run_local_reduce(const Args& a) {
    // Lower bound: each thread accumulates in a stack-resident counter, no
    // memory traffic on the hot path beyond a register, then writes back once.
    std::vector<uint64_t> totals(a.threads, 0);
    Barrier ready(a.threads + 1), start(a.threads + 1);
    std::vector<std::thread> ws; ws.reserve(a.threads);
    for (int t = 0; t < a.threads; ++t) {
        ws.emplace_back([&, t] {
            ready.wait();
            start.wait();
            uint64_t local = 0;
            for (long i = 0; i < a.iterations; ++i) local++;
            totals[t] = local;
            escape(local);
        });
    }
    ready.wait();
    double t0 = seconds_now();
    start.wait();
    for (auto& th : ws) th.join();
    double t1 = seconds_now();

    uint64_t sum = 0;
    for (auto v : totals) sum += v;
    escape(sum);
    double elapsed = t1 - t0;
    double total_ops = double(a.threads) * double(a.iterations);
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
    a.iterations = ap.getl("--iterations", a.iterations);
    a.repetition = static_cast<int>(ap.getl("--repetition", a.repetition));
    a.cache_line = static_cast<size_t>(ap.getl("--cache-line", static_cast<long>(a.cache_line)));
    a.notes = ap.get("--notes", "");
    if (a.threads <= 0 || a.iterations <= 0) { usage(argv[0]); return 1; }

    // Echo back the configuration so the run script can stitch CSV rows.
    emit_kv("variant", a.variant);
    emit_kv("threads", static_cast<long long>(a.threads));
    emit_kv("iterations", static_cast<long long>(a.iterations));
    emit_kv("repetition", static_cast<long long>(a.repetition));
    emit_kv("cache_line", static_cast<long long>(a.cache_line));
    emit_kv("compiler", compiler_id());
    emit_kv("cflags", cflags_id());
    emit_kv("host", hostname_string());
    emit_kv("cpu_model", cpu_model_string());
    emit_kv("date", isodate_now());
    if (!a.notes.empty()) emit_kv("notes", a.notes);

    if (a.variant == "false_shared") return run_false_shared(a);
    if (a.variant == "padded")       return run_padded(a);
    if (a.variant == "local_reduce") return run_local_reduce(a);
    std::fprintf(stderr, "unknown variant: %s\n", a.variant.c_str());
    usage(argv[0]);
    return 1;
}
