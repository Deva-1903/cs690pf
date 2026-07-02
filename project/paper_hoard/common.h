#pragma once

// Shared utilities for Paper 2 (Hoard reproduction) C++17 benchmarks.

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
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

namespace hoardrepro {

inline double seconds_now() {
    using namespace std::chrono;
    return duration<double>(steady_clock::now().time_since_epoch()).count();
}

// Reusable inter-thread barrier for benchmark start synchronization.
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

// Defeat trivial dead-code elimination: write the value through a volatile
// pointer so the compiler can't observe that the store is unused.
inline void escape(uint64_t value) {
    static volatile uint64_t sink;
    *const_cast<volatile uint64_t*>(&sink) = value;
    (void)*const_cast<volatile uint64_t*>(&sink);
}

// Compose CSV-safe quoted field. We always quote so commas and newlines are safe.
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

inline std::string env_or(const char* key, const std::string& fallback) {
    const char* v = std::getenv(key);
    return (v && *v) ? std::string(v) : fallback;
}

inline std::string read_first_line(const char* path) {
    std::ifstream f(path);
    std::string line;
    if (f) std::getline(f, line);
    return line;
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

inline std::string cflags_id() {
    // Matches the Makefile defaults; runners can override via $CXXFLAGS at build time.
    return env_or("CXXFLAGS_USED", "-O2 -std=c++17 -pthread -Wall -Wextra");
}

inline std::string isodate_now() {
    using namespace std::chrono;
    auto t = system_clock::to_time_t(system_clock::now());
    char buf[32];
    std::strftime(buf, sizeof(buf), "%Y-%m-%dT%H:%M:%S%z", std::localtime(&t));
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

inline std::string cpu_model_string() {
#ifdef __linux__
    std::ifstream f("/proc/cpuinfo");
    std::string line;
    while (std::getline(f, line)) {
        auto p = line.find("model name");
        if (p != std::string::npos) {
            auto colon = line.find(':');
            if (colon != std::string::npos) {
                std::string v = line.substr(colon + 1);
                while (!v.empty() && (v.front() == ' ' || v.front() == '\t')) v.erase(v.begin());
                return v;
            }
        }
    }
#endif
    return "unknown";
}

// Linux-only RSS reading; returns -1 on macOS / unsupported. Reports peak (VmHWM)
// when peak=true, current (VmRSS) when peak=false. Both values are in kB.
inline long rss_kb(bool peak) {
#ifdef __linux__
    std::ifstream f("/proc/self/status");
    std::string line;
    const char* key = peak ? "VmHWM:" : "VmRSS:";
    while (std::getline(f, line)) {
        if (line.rfind(key, 0) == 0) {
            std::istringstream iss(line.substr(std::strlen(key)));
            long kb = -1; std::string unit;
            iss >> kb >> unit;
            return kb;
        }
    }
#else
    (void)peak;
#endif
    return -1;
}

struct ArgParser {
    std::vector<std::string> argv;
    explicit ArgParser(int argc, char** argv_in) {
        for (int i = 1; i < argc; ++i) argv.emplace_back(argv_in[i]);
    }
    std::string get(const std::string& key, const std::string& dflt) const {
        for (size_t i = 0; i + 1 < argv.size(); ++i) if (argv[i] == key) return argv[i + 1];
        return dflt;
    }
    long getl(const std::string& key, long dflt) const {
        std::string v = get(key, std::to_string(dflt));
        try { return std::stol(v); } catch (...) { return dflt; }
    }
};

// Print key=value lines that the run scripts pick up via grep/awk and embed
// in the CSV so the script does not have to know the benchmark internals.
inline void emit_kv(const char* key, const std::string& value) {
    std::printf("%s=%s\n", key, value.c_str());
}
inline void emit_kv(const char* key, double value) {
    std::printf("%s=%.9f\n", key, value);
}
inline void emit_kv(const char* key, long long value) {
    std::printf("%s=%lld\n", key, value);
}

} // namespace hoardrepro
