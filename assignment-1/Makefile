CXXFLAGS = -O3 -g -std=c++20 -Wall -Wextra -Wpedantic -Werror -fno-unroll-loops -fno-tree-vectorize
OPENMP_FLAGS ?= -fopenmp
UNROLL_FACTOR ?= 32
UNROLL_DEFS = -DUNROLL_FACTOR=$(UNROLL_FACTOR)

TARGETS = naive reordered unrolled blocking multithreading

all: $(TARGETS)

# Part 1: Naive
naive: naive.cpp matrix_generator.cpp matrix_generator.h SquareMatrix.h
	$(CXX) $(CXXFLAGS) -o $@ naive.cpp matrix_generator.cpp

# Part 3: Reordered loops
reordered: reordered.cpp matrix_generator.cpp matrix_generator.h SquareMatrix.h
	$(CXX) $(CXXFLAGS) -o $@ reordered.cpp matrix_generator.cpp

# Part 5: Loop unrolling
unrolled: unrolled.cpp matrix_generator.cpp matrix_generator.h SquareMatrix.h
	$(CXX) $(CXXFLAGS) $(UNROLL_DEFS) -o $@ unrolled.cpp matrix_generator.cpp

# Part 6: Blocking
blocking: blocking.cpp matrix_generator.cpp matrix_generator.h SquareMatrix.h
	$(CXX) $(CXXFLAGS) $(UNROLL_DEFS) -o $@ blocking.cpp matrix_generator.cpp

# Part 7: Multithreading
multithreading: multithreading.cpp matrix_generator.cpp matrix_generator.h SquareMatrix.h
	$(CXX) $(CXXFLAGS) $(UNROLL_DEFS) $(OPENMP_FLAGS) -o $@ multithreading.cpp matrix_generator.cpp

.PHONY: clean

clean:
	rm -f $(TARGETS) *.o
