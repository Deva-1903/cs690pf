# Paper 2 (Hoard) C++17 benchmarks. No machine-specific flags by default.

CXX        ?= g++
CXXSTD     ?= -std=c++17
OPT        ?= -O2
WARN       ?= -Wall -Wextra -Wno-unused-parameter
CXXFLAGS   ?= $(CXXSTD) $(OPT) $(WARN) -pthread
LDFLAGS    ?= -pthread

TARGETS := false_sharing_bench allocator_scalability_bench \
           producer_consumer_blowup_bench mini_hoard_sim

.PHONY: all clean

all: $(TARGETS)

false_sharing_bench: false_sharing_bench.cpp common.h
	$(CXX) $(CXXFLAGS) -o $@ false_sharing_bench.cpp $(LDFLAGS)

allocator_scalability_bench: allocator_scalability_bench.cpp common.h
	$(CXX) $(CXXFLAGS) -o $@ allocator_scalability_bench.cpp $(LDFLAGS)

producer_consumer_blowup_bench: producer_consumer_blowup_bench.cpp common.h
	$(CXX) $(CXXFLAGS) -o $@ producer_consumer_blowup_bench.cpp $(LDFLAGS)

mini_hoard_sim: mini_hoard_sim.cpp common.h
	$(CXX) $(CXXFLAGS) -o $@ mini_hoard_sim.cpp $(LDFLAGS)

clean:
	rm -f $(TARGETS)
