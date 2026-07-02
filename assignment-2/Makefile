# Base flags: no auto-vectorization (baseline for Part 1)
CXXFLAGS     = -O3 -g -std=c++20 -Wall -Wextra -Wpedantic -Werror -fno-unroll-loops -fno-tree-vectorize

# Flags for explicit AVX2+FMA intrinsics (Parts 2-4); auto-vec still disabled
CXXFLAGS_VEC = -O3 -g -std=c++20 -Wall -Wextra -Wpedantic -Werror -fno-unroll-loops -fno-tree-vectorize -mavx2 -mfma

# Flags for auto-vectorization comparison (Part 1 start, no -fno-tree-vectorize)
CXXFLAGS_AUTOVEC = -O3 -g -std=c++20 -Wall -Wextra -Wpedantic -Werror -fno-unroll-loops -mavx2 -mfma

TARGETS = start vectorized cache reg

all: $(TARGETS)

# Part 1: Start (loop reordering + blocking, no vectorization)
start: start.cpp matrix_generator.cpp matrix_generator.h SquareMatrix.h
	$(CXX) $(CXXFLAGS) -o $@ start.cpp matrix_generator.cpp

# Part 1 auto-vectorized build (for Q3 comparison: remove -fno-tree-vectorize)
start_autovec: start.cpp matrix_generator.cpp matrix_generator.h SquareMatrix.h
	$(CXX) $(CXXFLAGS_AUTOVEC) -fopt-info-vec -o $@ start.cpp matrix_generator.cpp

# Part 2: Vectorized (explicit AVX2 intrinsics)
vectorized: vectorized.cpp matrix_generator.cpp matrix_generator.h SquareMatrix.h
	$(CXX) $(CXXFLAGS_VEC) -o $@ vectorized.cpp matrix_generator.cpp

# Part 3: Cache-Aware (BLIS-style, L1-tuned Kc/Mc/Nc/Mr/Nr)
cache: cache.cpp matrix_generator.cpp matrix_generator.h SquareMatrix.h
	$(CXX) $(CXXFLAGS_VEC) -o $@ cache.cpp matrix_generator.cpp

# Part 4: Register-Aware (Mr=8, maximizes YMM register use)
reg: reg.cpp matrix_generator.cpp matrix_generator.h SquareMatrix.h
	$(CXX) $(CXXFLAGS_VEC) -o $@ reg.cpp matrix_generator.cpp

.PHONY: clean

clean:
	rm -f $(TARGETS) start_autovec *.o
