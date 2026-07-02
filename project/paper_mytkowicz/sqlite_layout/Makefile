CC ?= gcc
CFLAGS ?= -O2 -g -std=c11 -Wall -Wextra -Wno-unused-parameter
SQLITE_C ?=
SQLITE_INC ?=
SQLITE_LIBS ?= -lm -ldl -lpthread

TARGET := sqlite_layout_bench
SRC := sqlite_layout_bench.c

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRC)
	@if [ -z "$(SQLITE_C)" ]; then echo "SQLITE_C must point to sqlite3.c"; exit 2; fi
	$(CC) $(CFLAGS) -DSQLITE_THREADSAFE=0 -DSQLITE_OMIT_LOAD_EXTENSION -I"$(SQLITE_INC)" -o $@ $(SRC) "$(SQLITE_C)" $(SQLITE_LIBS)

clean:
	rm -f $(TARGET)
