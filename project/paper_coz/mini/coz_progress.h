#pragma once

// Progress-point macros for the source-level mini causal profiler.
// Inspired by COZ's progress_point API. We do not use binary instrumentation;
// users insert COZ_PROGRESS calls in source code at meaningful throughput
// boundaries (e.g., end of a transaction, item leaving a pipeline).

#include "mini_causal_profiler.h"

#define COZ_PROGRESS(name) \
    do { ::minicoz::profiler().progress(name); } while (0)

#define COZ_BEGIN(name) \
    ::minicoz::ScopedRegion _coz_scoped_region_##__LINE__(name)
