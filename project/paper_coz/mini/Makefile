# Optional source-level mini causal profiler. NOT the required Coz reproduction.

CXX        ?= g++
CXXSTD     ?= -std=c++17
OPT        ?= -O2
WARN       ?= -Wall -Wextra -Wno-unused-parameter
CXXFLAGS   ?= $(CXXSTD) $(OPT) -g -fno-omit-frame-pointer $(WARN) -pthread
LDFLAGS    ?= -pthread

LIB_SRC := mini_causal_profiler.cpp
LIB_HDR := mini_causal_profiler.h coz_progress.h coz_common.h

TARGETS := critical_path_demo pipeline_demo contention_demo sqlite_like_indirect_demo

.PHONY: all clean

all: $(TARGETS)

critical_path_demo: critical_path_demo.cpp $(LIB_SRC) $(LIB_HDR)
	$(CXX) $(CXXFLAGS) -o $@ critical_path_demo.cpp $(LIB_SRC) $(LDFLAGS)

pipeline_demo: pipeline_demo.cpp $(LIB_SRC) $(LIB_HDR)
	$(CXX) $(CXXFLAGS) -o $@ pipeline_demo.cpp $(LIB_SRC) $(LDFLAGS)

contention_demo: contention_demo.cpp $(LIB_SRC) $(LIB_HDR)
	$(CXX) $(CXXFLAGS) -o $@ contention_demo.cpp $(LIB_SRC) $(LDFLAGS)

sqlite_like_indirect_demo: sqlite_like_indirect_demo.cpp $(LIB_SRC) $(LIB_HDR)
	$(CXX) $(CXXFLAGS) -o $@ sqlite_like_indirect_demo.cpp $(LIB_SRC) $(LDFLAGS)

clean:
	rm -f $(TARGETS)
