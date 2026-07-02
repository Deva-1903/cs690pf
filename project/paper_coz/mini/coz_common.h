#pragma once

// Shared utilities for Paper 1 (Coz) C++17 benchmarks.

#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <mutex>
#include <random>
#include <sstream>
#include <string>
#include <thread>
#include <vector>

#if defined(__unix__) || defined(__APPLE__)
#include <unistd.h>
#endif

namespace cozrepro {

inline std::string env_or(const char* key, const std::string& fallback) {
    const char* v = std::getenv(key);
    return (v && *v) ? std::string(v) : fallback;
}

inline std::string compiler_id() {
#if defined(__clang__)
    return std::string("clang ") + __clang_version__;
#elif defined(__GNUC__)
    char b[64];
    std::snprintf(b, sizeof(b), "gcc %d.%d.%d", __GNUC__, __GNUC_MINOR__, __GNUC_PATCHLEVEL__);
    return b;
#else
    return "unknown";
#endif
}

inline std::string isodate_now() {
    using namespace std::chrono;
    auto t = system_clock::to_time_t(system_clock::now());
    char buf[32];
    std::strftime(buf, sizeof(buf), "%Y-%m-%dT%H:%M:%S", std::localtime(&t));
    return buf;
}

inline std::string hostname_string() {
    if (auto h = std::getenv("HOSTNAME"); h && *h) return h;
    char buf[256] = {0};
#if defined(__unix__) || defined(__APPLE__)
    if (gethostname(buf, sizeof(buf) - 1) == 0) return buf;
#endif
    return "unknown";
}

struct ArgParser {
    std::vector<std::string> argv;
    explicit ArgParser(int argc, char** argv_in) {
        for (int i = 1; i < argc; ++i) argv.emplace_back(argv_in[i]);
    }
    std::string get(const std::string& key, const std::string& dflt) const {
        for (size_t i = 0; i + 1 < argv.size(); ++i)
            if (argv[i] == key) return argv[i + 1];
        return dflt;
    }
    long getl(const std::string& key, long dflt) const {
        std::string v = get(key, std::to_string(dflt));
        try { return std::stol(v); } catch (...) { return dflt; }
    }
    double getd(const std::string& key, double dflt) const {
        std::string v = get(key, std::to_string(dflt));
        try { return std::stod(v); } catch (...) { return dflt; }
    }
};

// Defeat dead-code elimination for synthetic work.
inline void escape(uint64_t value) {
    static volatile uint64_t sink;
    *const_cast<volatile uint64_t*>(&sink) = value;
}

// CSV helpers: quote strings, format doubles deterministically.
inline std::string csv_quote(const std::string& s) {
    std::string out;
    out.reserve(s.size() + 2);
    out.push_back('"');
    for (char c : s) {
        if (c == '"') out.push_back('"');
        out.push_back(c);
    }
    out.push_back('"');
    return out;
}

inline std::string fmt_double(double v) {
    char buf[64];
    std::snprintf(buf, sizeof(buf), "%.9f", v);
    return buf;
}

class Barrier {
public:
    explicit Barrier(int parties) : parties_(parties) {}
    void wait() {
        std::unique_lock<std::mutex> lk(m_);
        const int gen = generation_;
        if (++waiting_ == parties_) {
            ++generation_;
            waiting_ = 0;
            cv_.notify_all();
        } else {
            cv_.wait(lk, [&] { return gen != generation_; });
        }
    }
private:
    std::mutex m_;
    std::condition_variable cv_;
    int parties_;
    int waiting_{0};
    int generation_{0};
};

// Print one CSV row to stdout. The run script captures stdout and the
// row is the only line that begins with "ROW,".
inline void emit_row(const std::vector<std::string>& fields) {
    std::printf("ROW");
    for (const auto& f : fields) {
        std::printf(",%s", f.c_str());
    }
    std::printf("\n");
    std::fflush(stdout);
}

// A small CPU-bound work loop. Returns a checksum so the optimizer cannot
// remove it. The compiler can still vectorize, but iteration count
// dominates the runtime.
inline uint64_t busy_work(uint64_t iterations, uint64_t seed) {
    uint64_t x = seed | 1ULL;
    for (uint64_t i = 0; i < iterations; ++i) {
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        x += i;
    }
    return x;
}

} // namespace cozrepro
