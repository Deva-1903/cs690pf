CC ?= gcc
CFLAGS ?= -O2 -g -std=c11 -Wall -Wextra -Wno-unused-parameter -pthread
LDFLAGS ?= -pthread

TARGETS := allocator_scalability false_sharing

.PHONY: all clean

all: $(TARGETS)

allocator_scalability: allocator_scalability.c
	$(CC) $(CFLAGS) -o $@ $< $(LDFLAGS)

false_sharing: false_sharing.c
	$(CC) $(CFLAGS) -o $@ $< $(LDFLAGS)

clean:
	rm -f $(TARGETS)
