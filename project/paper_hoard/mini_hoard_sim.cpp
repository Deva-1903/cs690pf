// Paper 2 (Hoard) — Mini allocator-organization simulation.
//
// This is *not* a production allocator. It is a single-process, single-thread
// model of how five different allocator organizations would account for live
// vs. allocated-from-system bytes under the patterns the paper discusses. We
// run a workload of allocations and frees against each strategy and record
// blowup = allocated_from_system / live.
//
// Strategies modeled:
//   serial_single_heap          : one global free pool, frees return globally
//   pure_private_heaps          : per-processor heap, frees go to FREEING
//                                 thread's heap; producer's heap grows
//   private_heaps_ownership     : frees return to ALLOCATING thread's heap;
//                                 typical O(P) blowup under ring patterns
//   private_heaps_threshold     : like ownership, but if a heap's free pool
//                                 exceeds threshold, excess is moved back to
//                                 a global heap; bounds blowup
//   hoard_like                  : superblocks of fixed size, per-processor
//                                 heaps + global heap, mostly-empty
//                                 superblocks transferred to global heap
//
// Patterns:
//   same_thread        : allocator T allocates and frees its own objects
//   producer_consumer  : alloc on T0, free on T1; classic blowup setup
//   ring_transfer      : alloc on T_i, free on T_(i+1) mod P
//
// Output: blowup over the workload, as max_blowup and final_blowup.

#include "common.h"

#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <deque>

using namespace hoardrepro;

namespace {

struct Args {
    std::string strategy{"serial_single_heap"};
    std::string pattern{"same_thread"};
    int processors{4};
    long steps{10000};
    long objects_per_step{8};
    long object_size{64};
    long superblock_size{4096};
    double threshold{0.25};
    int repetition{0};
    std::string notes;
};

void usage(const char* prog) {
    std::fprintf(stderr,
        "usage: %s --strategy <serial_single_heap|pure_private_heaps|private_heaps_ownership|"
        "private_heaps_threshold|hoard_like> --pattern <same_thread|producer_consumer|ring_transfer> "
        "--processors P --steps N --objects-per-step N [--object-size N] [--superblock-size N] "
        "[--threshold F] [--repetition R] [--notes TEXT]\n",
        prog);
}

// We model the world as a stream of (op, allocator_id, freer_id) events.
// Each "object" is just an opaque ID; the strategy decides how its bytes
// flow through per-thread heaps and the global heap.

// Per-thread accounting state shared across strategies.
struct PerThreadHeap {
    long long free_bytes{0};      // bytes available for reuse on this heap
};

struct WorldState {
    long long live_bytes{0};
    long long system_bytes{0};    // allocated_from_system_bytes
    long long global_free_bytes{0};
    std::vector<PerThreadHeap> heaps;
    long long max_live{0};
    long long max_system{0};
    double max_blowup{0.0};

    void note() {
        if (live_bytes > max_live) max_live = live_bytes;
        if (system_bytes > max_system) max_system = system_bytes;
        if (live_bytes > 0) {
            double bl = double(system_bytes) / double(live_bytes);
            if (bl > max_blowup) max_blowup = bl;
        } else if (system_bytes > 0) {
            // No live bytes but we hold system bytes => infinite blowup; cap.
            max_blowup = std::max(max_blowup, double(system_bytes));
        }
    }
};

// A free pool keyed by tracked owner; for hoard_like we further track per
// "superblock" allocation so we can transfer mostly-empty superblocks.
struct Superblock {
    long long capacity_bytes;
    long long live_bytes;
    int owner; // -1 means global
};

struct HoardLikeState {
    std::vector<std::vector<Superblock>> per_thread_blocks; // owner -> list
    std::vector<Superblock> global_blocks;
    long long block_size;
    double threshold;
};

// Helpers ---------------------------------------------------------------

void apply_alloc_serial(WorldState& w, long long bytes) {
    // One global pool. If global has slack we reuse; else grab from system.
    if (w.global_free_bytes >= bytes) {
        w.global_free_bytes -= bytes;
    } else {
        long long need = bytes - w.global_free_bytes;
        w.global_free_bytes = 0;
        w.system_bytes += need;
    }
    w.live_bytes += bytes;
}
void apply_free_serial(WorldState& w, long long bytes) {
    w.live_bytes -= bytes;
    w.global_free_bytes += bytes;
}

void apply_alloc_private(WorldState& w, int allocator, long long bytes) {
    auto& h = w.heaps[allocator];
    if (h.free_bytes >= bytes) {
        h.free_bytes -= bytes;
    } else {
        long long need = bytes - h.free_bytes;
        h.free_bytes = 0;
        w.system_bytes += need;
    }
    w.live_bytes += bytes;
}
// pure: free goes to freer's heap; can starve allocator's heap
void apply_free_pure_private(WorldState& w, int freer, long long bytes) {
    w.heaps[freer].free_bytes += bytes;
    w.live_bytes -= bytes;
}
// ownership: free goes to allocator's heap
void apply_free_ownership(WorldState& w, int allocator, long long bytes) {
    w.heaps[allocator].free_bytes += bytes;
    w.live_bytes -= bytes;
}
// threshold: ownership-style return, then if heap exceeds threshold,
// move excess back to global pool. threshold is a fraction of the heap's
// "high water mark" of free bytes; we use a simpler absolute threshold
// scaled by the workload so it bites in the simulated regime.
void apply_free_threshold(WorldState& w, int allocator, long long bytes,
                          long long heap_capacity_hint, double frac) {
    auto& h = w.heaps[allocator];
    h.free_bytes += bytes;
    w.live_bytes -= bytes;
    // If free_bytes exceeds frac * heap_capacity_hint, move excess back.
    long long limit = static_cast<long long>(frac * heap_capacity_hint);
    if (limit > 0 && h.free_bytes > limit) {
        long long excess = h.free_bytes - limit;
        h.free_bytes -= excess;
        w.global_free_bytes += excess;
    }
}

// hoard_like: superblock-aware. Allocations come from the allocator's
// least-empty superblock that has room; if none, we either pull a mostly-empty
// superblock from the global heap or request a new superblock from the system.
// When usage drops below threshold on a per-thread basis, mostly-empty
// superblocks are pushed to the global heap so any thread can reuse them.

void allocate_in_superblock(HoardLikeState& hs, WorldState& w, int allocator, long long bytes) {
    // Find a per-thread superblock with room.
    auto& blocks = hs.per_thread_blocks[allocator];
    for (auto& b : blocks) {
        if (b.capacity_bytes - b.live_bytes >= bytes) {
            b.live_bytes += bytes;
            w.live_bytes += bytes;
            return;
        }
    }
    // Pull a mostly-empty global block if any has room.
    for (auto it = hs.global_blocks.begin(); it != hs.global_blocks.end(); ++it) {
        if (it->capacity_bytes - it->live_bytes >= bytes) {
            Superblock pulled = *it;
            hs.global_blocks.erase(it);
            pulled.owner = allocator;
            pulled.live_bytes += bytes;
            blocks.push_back(pulled);
            w.live_bytes += bytes;
            return;
        }
    }
    // Nothing fits; request a new superblock from the system.
    Superblock nb{hs.block_size, bytes, allocator};
    blocks.push_back(nb);
    w.system_bytes += hs.block_size;
    w.live_bytes += bytes;
}

void free_in_superblock(HoardLikeState& hs, WorldState& w, int allocator, long long bytes) {
    auto& blocks = hs.per_thread_blocks[allocator];
    // Find any block on this thread with live_bytes >= bytes; this models
    // "object originally allocated from one of this thread's superblocks".
    // If none has enough live data, check the global pool, modeling a remote
    // free that would have to be tracked back to the allocating thread.
    for (auto it = blocks.begin(); it != blocks.end(); ++it) {
        if (it->live_bytes >= bytes) {
            it->live_bytes -= bytes;
            w.live_bytes -= bytes;
            // If this block is now mostly empty (below threshold), move to
            // the global heap so other threads can reuse capacity.
            if (it->capacity_bytes > 0) {
                double occ = double(it->live_bytes) / double(it->capacity_bytes);
                if (occ < hs.threshold) {
                    Superblock g = *it;
                    g.owner = -1;
                    blocks.erase(it);
                    hs.global_blocks.push_back(g);
                }
            }
            return;
        }
    }
    // Fall back: try global blocks.
    for (auto& g : hs.global_blocks) {
        if (g.live_bytes >= bytes) {
            g.live_bytes -= bytes;
            w.live_bytes -= bytes;
            return;
        }
    }
    // If we get here, accounting is off; clamp without going negative.
    long long take = std::min<long long>(bytes, w.live_bytes);
    w.live_bytes -= take;
}

// Workload generator ---------------------------------------------------

struct Event {
    bool alloc;
    int allocator; // for alloc: this thread; for free: original allocator
    int freer;     // for free: the thread executing the free
    long long bytes;
};

std::vector<Event> generate_workload(const Args& a) {
    std::vector<Event> ev;
    ev.reserve(static_cast<size_t>(a.steps) * a.objects_per_step * 2);

    // Maintain per-thread queues of "live objects we own" so we can simulate
    // patterns that route free events to specific freers.
    std::vector<std::deque<long long>> live_owned(a.processors);

    auto push_alloc = [&](int alloc_thread, long long bytes) {
        ev.push_back({true, alloc_thread, alloc_thread, bytes});
        live_owned[alloc_thread].push_back(bytes);
    };
    auto push_free = [&](int alloc_thread, int free_thread) -> bool {
        if (live_owned[alloc_thread].empty()) return false;
        long long bytes = live_owned[alloc_thread].front();
        live_owned[alloc_thread].pop_front();
        ev.push_back({false, alloc_thread, free_thread, bytes});
        return true;
    };

    for (long s = 0; s < a.steps; ++s) {
        for (long k = 0; k < a.objects_per_step; ++k) {
            int alloc_thread = static_cast<int>((s + k) % a.processors);
            push_alloc(alloc_thread, a.object_size);
        }
        // Free old objects, with destination depending on pattern.
        for (long k = 0; k < a.objects_per_step; ++k) {
            int alloc_thread = static_cast<int>((s + k) % a.processors);
            int free_thread = alloc_thread;
            if (a.pattern == "producer_consumer") {
                // Producer = thread 0; consumer = thread (P>1 ? 1 : 0).
                if (alloc_thread == 0 && a.processors > 1) {
                    free_thread = 1;
                } else {
                    // Other threads do nothing in this pattern; free locally.
                    free_thread = alloc_thread;
                }
            } else if (a.pattern == "ring_transfer") {
                free_thread = (alloc_thread + 1) % a.processors;
            }
            push_free(alloc_thread, free_thread);
        }
    }
    return ev;
}

// Run a single (strategy, pattern) and return final WorldState.
WorldState run_strategy(const Args& a) {
    WorldState w;
    w.heaps.assign(a.processors, PerThreadHeap{});
    HoardLikeState hs;
    hs.per_thread_blocks.assign(a.processors, {});
    hs.block_size = a.superblock_size;
    hs.threshold = a.threshold;

    // Heap-capacity hint for the threshold strategy: scale with workload.
    long long heap_capacity_hint = a.object_size * a.objects_per_step * a.steps;
    heap_capacity_hint = std::max<long long>(heap_capacity_hint / std::max(a.processors, 1), 1);

    auto events = generate_workload(a);
    for (const auto& e : events) {
        if (a.strategy == "serial_single_heap") {
            if (e.alloc) apply_alloc_serial(w, e.bytes);
            else         apply_free_serial(w, e.bytes);
        } else if (a.strategy == "pure_private_heaps") {
            if (e.alloc) apply_alloc_private(w, e.allocator, e.bytes);
            else         apply_free_pure_private(w, e.freer, e.bytes);
        } else if (a.strategy == "private_heaps_ownership") {
            if (e.alloc) apply_alloc_private(w, e.allocator, e.bytes);
            else         apply_free_ownership(w, e.allocator, e.bytes);
        } else if (a.strategy == "private_heaps_threshold") {
            if (e.alloc) apply_alloc_private(w, e.allocator, e.bytes);
            else         apply_free_threshold(w, e.allocator, e.bytes, heap_capacity_hint, a.threshold);
        } else if (a.strategy == "hoard_like") {
            if (e.alloc) allocate_in_superblock(hs, w, e.allocator, e.bytes);
            else         free_in_superblock(hs, w, e.allocator, e.bytes);
        }
        w.note();
    }
    return w;
}

} // namespace

int main(int argc, char** argv) {
    ArgParser ap(argc, argv);
    Args a;
    a.strategy = ap.get("--strategy", a.strategy);
    a.pattern = ap.get("--pattern", a.pattern);
    a.processors = static_cast<int>(ap.getl("--processors", a.processors));
    a.steps = ap.getl("--steps", a.steps);
    a.objects_per_step = ap.getl("--objects-per-step", a.objects_per_step);
    a.object_size = ap.getl("--object-size", a.object_size);
    a.superblock_size = ap.getl("--superblock-size", a.superblock_size);
    a.threshold = std::atof(ap.get("--threshold", std::to_string(a.threshold)).c_str());
    a.repetition = static_cast<int>(ap.getl("--repetition", a.repetition));
    a.notes = ap.get("--notes", "");
    if (a.processors <= 0 || a.steps <= 0 || a.objects_per_step <= 0) { usage(argv[0]); return 1; }

    static const std::vector<std::string> ok_strats = {
        "serial_single_heap", "pure_private_heaps", "private_heaps_ownership",
        "private_heaps_threshold", "hoard_like"};
    static const std::vector<std::string> ok_patts = {
        "same_thread", "producer_consumer", "ring_transfer"};
    if (std::find(ok_strats.begin(), ok_strats.end(), a.strategy) == ok_strats.end()) {
        std::fprintf(stderr, "unknown strategy: %s\n", a.strategy.c_str());
        usage(argv[0]); return 1;
    }
    if (std::find(ok_patts.begin(), ok_patts.end(), a.pattern) == ok_patts.end()) {
        std::fprintf(stderr, "unknown pattern: %s\n", a.pattern.c_str());
        usage(argv[0]); return 1;
    }

    emit_kv("strategy", a.strategy);
    emit_kv("pattern", a.pattern);
    emit_kv("processors", static_cast<long long>(a.processors));
    emit_kv("steps", static_cast<long long>(a.steps));
    emit_kv("objects_per_step", static_cast<long long>(a.objects_per_step));
    emit_kv("object_size", static_cast<long long>(a.object_size));
    emit_kv("superblock_size", static_cast<long long>(a.superblock_size));
    emit_kv("threshold", a.threshold);
    emit_kv("repetition", static_cast<long long>(a.repetition));
    emit_kv("compiler", compiler_id());
    emit_kv("cflags", cflags_id());
    emit_kv("host", hostname_string());
    emit_kv("date", isodate_now());
    if (!a.notes.empty()) emit_kv("notes", a.notes);

    WorldState w = run_strategy(a);
    double final_blowup = (w.live_bytes > 0)
        ? double(w.system_bytes) / double(w.live_bytes)
        : (w.system_bytes > 0 ? double(w.system_bytes) : 0.0);
    emit_kv("max_live_bytes", static_cast<long long>(w.max_live));
    emit_kv("max_allocated_bytes", static_cast<long long>(w.max_system));
    emit_kv("max_blowup", w.max_blowup);
    emit_kv("final_blowup", final_blowup);
    return 0;
}
