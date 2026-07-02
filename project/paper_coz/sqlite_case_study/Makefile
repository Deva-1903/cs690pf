# Build the Coz SQLite case-study benchmark.
#
# Required environment (set by build_sqlite_case_study.sh):
#   COZ_INCLUDE   include dir for coz.h (header-only is fine)
#   SQLITE_INC    include dir for sqlite3.h
#   SQLITE_LIB    directory containing libsqlite3.{so,a}
#   SQLITE_RPATH  optional rpath added to LDFLAGS
#
# Outputs two binaries with identical sources but different SQLite linkage:
#   sqlite_threadtest_coz_before  -- linked against the original SQLite
#   sqlite_threadtest_coz_after   -- linked against the patched SQLite

CC          ?= gcc
CFLAGS      ?= -O3 -g -fno-omit-frame-pointer -pthread -Wall -Wextra
COZ_INCLUDE ?=
SQLITE_INC  ?= /usr/include
SQLITE_LIB  ?= /usr/lib
SQLITE_RPATH ?=

ifneq ($(strip $(COZ_INCLUDE)),)
  CFLAGS += -I$(COZ_INCLUDE)
else
  CFLAGS += -DNO_COZ_PROGRESS=1
endif

CFLAGS += -I$(SQLITE_INC)
LDFLAGS = -L$(SQLITE_LIB) $(SQLITE_RPATH) -ldl -lpthread -lm

# Two output names, but the same source. The "before" and "after" diff lives
# in the SQLite library, not in the benchmark.
.PHONY: all clean
all: sqlite_threadtest_coz_before sqlite_threadtest_coz_after

sqlite_threadtest_coz_before: sqlite_threadtest_coz.c
	$(CC) $(CFLAGS) -o $@ sqlite_threadtest_coz.c $(LDFLAGS) -lsqlite3

sqlite_threadtest_coz_after: sqlite_threadtest_coz.c
	$(CC) $(CFLAGS) -DSQLITE_PATCHED_BUILD=1 -o $@ sqlite_threadtest_coz.c $(LDFLAGS) -lsqlite3

clean:
	rm -f sqlite_threadtest_coz_before sqlite_threadtest_coz_after
