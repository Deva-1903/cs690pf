CXXFLAGS = -O3 -g -std=c++20 -Wall -Wextra -Wpedantic -Werror

TARGETS = warmup

all: $(TARGETS)

warmup: warmup.cpp
	$(CXX) $(CXXFLAGS) -o $@ warmup.cpp

.PHONY: clean

clean:
	rm -f $(TARGETS) *.o