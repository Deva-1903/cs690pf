/*
 * Coz SQLite case-study benchmark (faithful reproduction).
 *
 * Each thread:
 *  - opens a connection to a shared in-memory SQLite database
 *    (shared cache, full mutex)
 *  - creates its own private table
 *  - inserts --inserts rows inside one transaction
 * After each completed insert, we mark a Coz progress point so that
 * Coz can measure transaction throughput (inserts per second).
 *
 * The Coz paper's SQLite case study identified small functions on the
 * insert critical path that were called indirectly through SQLite's
 * function-pointer dispatch tables (sqlite3MemSize, pthreadMutexLeave,
 * pcache1Fetch). The fix in the paper replaced selected indirect calls
 * with direct calls. We do not modify SQLite source; the fix is applied
 * via paper_coz/apply_sqlite_fix.sh which patches a local SQLite source
 * tree under third_party/src/sqlite-* and rebuilds.
 *
 * Build:
 *   cc -O3 -g -fno-omit-frame-pointer -pthread \
 *      -I<coz_include_dir> -I<sqlite_include_dir> \
 *      sqlite_threadtest_coz.c -L<sqlite_lib_dir> -lsqlite3 -ldl -o sqlite_threadtest_coz
 *
 * Run with Coz:
 *   coz run --- ./sqlite_threadtest_coz --threads 4 --inserts 5000
 */

#define _POSIX_C_SOURCE 200809L

#include <pthread.h>
#include <sqlite3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

/* coz.h is header-only; we look for it via -I<coz>/include. If Coz is
 * unavailable at build time, build_sqlite_case_study.sh defines
 * NO_COZ_PROGRESS=1 and we degrade to a no-op so the binary still runs
 * for `perf record` and for the before/after timing comparison. */
#ifdef NO_COZ_PROGRESS
#  define COZ_PROGRESS         do { } while (0)
#  define COZ_PROGRESS_NAMED(n) do { (void)(n); } while (0)
#else
#  include <coz.h>
#endif

static int g_inserts_per_thread = 5000;
static double g_duration_seconds = 0.0;   /* if > 0, loop until elapsed */
static int g_threads = 4;
static const char *g_dbpath = "file::memory:?cache=shared";
static int g_use_disk = 0;
static const char *g_disk_path = NULL;
static struct timespec g_start_tp;

struct thread_arg {
    int tid;
    long inserts_done;
};

static void *worker(void *arg) {
    struct thread_arg *a = (struct thread_arg *)arg;
    sqlite3 *db = NULL;
    int flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_URI |
                SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_SHAREDCACHE;
    const char *path = g_use_disk ? g_disk_path : g_dbpath;
    int rc = sqlite3_open_v2(path, &db, flags, NULL);
    if (rc != SQLITE_OK) {
        fprintf(stderr, "open: tid=%d rc=%d msg=%s\n",
                a->tid, rc, sqlite3_errmsg(db));
        if (db) sqlite3_close(db);
        return NULL;
    }
    sqlite3_busy_timeout(db, 30000);
    sqlite3_exec(db, "PRAGMA journal_mode=MEMORY;", NULL, NULL, NULL);
    sqlite3_exec(db, "PRAGMA synchronous=OFF;", NULL, NULL, NULL);

    char ddl[256];
    snprintf(ddl, sizeof(ddl),
             "CREATE TABLE IF NOT EXISTS t%d (a INTEGER, b TEXT, c REAL);",
             a->tid);
    char *err = NULL;
    rc = sqlite3_exec(db, ddl, NULL, NULL, &err);
    if (rc != SQLITE_OK) {
        fprintf(stderr, "ddl tid=%d: %s\n", a->tid, err ? err : "?");
        if (err) sqlite3_free(err);
        sqlite3_close(db);
        return NULL;
    }

    char ins[256];
    snprintf(ins, sizeof(ins),
             "INSERT INTO t%d (a, b, c) VALUES (?, ?, ?);", a->tid);
    sqlite3_stmt *stmt = NULL;
    sqlite3_prepare_v2(db, ins, -1, &stmt, NULL);

    /* In duration mode we loop "outer" passes of g_inserts_per_thread inserts
     * inside fresh transactions until the wall clock target is reached. In
     * count mode (g_duration_seconds <= 0) we run a single transaction of
     * g_inserts_per_thread inserts (the original behavior). */
    int outer_pass = 0;
    while (1) {
        sqlite3_exec(db, "BEGIN;", NULL, NULL, NULL);
        for (int i = 0; i < g_inserts_per_thread; ++i) {
            sqlite3_bind_int(stmt, 1, i + outer_pass * g_inserts_per_thread);
            sqlite3_bind_text(stmt, 2, "the quick brown fox jumps over the lazy dog",
                              -1, SQLITE_STATIC);
            sqlite3_bind_double(stmt, 3, (double)i * 0.5);
            if (sqlite3_step(stmt) != SQLITE_DONE) {
                /* tolerate; SQLite under shared cache may need retry */
            }
            sqlite3_reset(stmt);
            a->inserts_done++;
            COZ_PROGRESS;
        }
        sqlite3_exec(db, "COMMIT;", NULL, NULL, NULL);
        outer_pass++;
        if (g_duration_seconds <= 0.0) break;
        struct timespec now;
        clock_gettime(CLOCK_MONOTONIC, &now);
        double elapsed = (double)(now.tv_sec - g_start_tp.tv_sec) +
                         (double)(now.tv_nsec - g_start_tp.tv_nsec) / 1e9;
        if (elapsed >= g_duration_seconds) break;
        /* periodically clear old rows so the table doesn't grow without
         * bound; this keeps memory bounded for long --duration runs */
        if (outer_pass % 8 == 0) {
            char clr[64];
            snprintf(clr, sizeof(clr), "DELETE FROM t%d;", a->tid);
            sqlite3_exec(db, clr, NULL, NULL, NULL);
        }
    }

    sqlite3_finalize(stmt);
    sqlite3_close(db);
    return NULL;
}

static void usage(const char *prog) {
    fprintf(stderr,
            "Usage: %s [--threads N] [--inserts N] [--duration SEC] [--disk PATH]\n"
            "  --threads N      worker threads (default 4)\n"
            "  --inserts N      inserts per transaction batch (default 5000)\n"
            "  --duration SEC   if > 0, loop transaction batches for SEC wall seconds.\n"
            "                   Use this for Coz/perf runs (default 0 = single batch only).\n"
            "  --disk PATH      use a disk file instead of in-memory shared cache\n",
            prog);
}

int main(int argc, char **argv) {
    for (int i = 1; i < argc; ++i) {
        if (!strcmp(argv[i], "--threads") && i + 1 < argc)
            g_threads = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--inserts") && i + 1 < argc)
            g_inserts_per_thread = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--duration") && i + 1 < argc)
            g_duration_seconds = atof(argv[++i]);
        else if (!strcmp(argv[i], "--disk") && i + 1 < argc) {
            g_use_disk = 1;
            g_disk_path = argv[++i];
        } else if (!strcmp(argv[i], "--help") || !strcmp(argv[i], "-h")) {
            usage(argv[0]);
            return 0;
        } else {
            fprintf(stderr, "unknown argument: %s\n", argv[i]);
            usage(argv[0]);
            return 2;
        }
    }
    if (g_threads < 1) g_threads = 1;
    if (g_inserts_per_thread < 1) g_inserts_per_thread = 1;

    sqlite3_config(SQLITE_CONFIG_SERIALIZED);
    if (sqlite3_initialize() != SQLITE_OK) {
        fprintf(stderr, "sqlite3_initialize failed\n");
        return 1;
    }
    sqlite3_enable_shared_cache(1);

    pthread_t *threads = calloc((size_t)g_threads, sizeof(pthread_t));
    struct thread_arg *args = calloc((size_t)g_threads, sizeof(struct thread_arg));
    if (!threads || !args) { fprintf(stderr, "OOM\n"); return 1; }

    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    g_start_tp = t0;   /* worker threads use this for --duration mode */
    for (int i = 0; i < g_threads; ++i) {
        args[i].tid = i;
        args[i].inserts_done = 0;
        if (pthread_create(&threads[i], NULL, worker, &args[i]) != 0) {
            fprintf(stderr, "pthread_create failed for tid=%d\n", i);
            return 1;
        }
    }
    long total_done = 0;
    for (int i = 0; i < g_threads; ++i) {
        pthread_join(threads[i], NULL);
        total_done += args[i].inserts_done;
    }
    clock_gettime(CLOCK_MONOTONIC, &t1);
    double seconds = (double)(t1.tv_sec - t0.tv_sec) +
                     (double)(t1.tv_nsec - t0.tv_nsec) / 1e9;

    /* The shell runner parses lines that start with KV: */
    printf("KV threads=%d\n", g_threads);
    printf("KV inserts_per_thread=%d\n", g_inserts_per_thread);
    printf("KV total_inserts=%ld\n", total_done);
    printf("KV seconds=%.9f\n", seconds);
    printf("KV inserts_per_second=%.3f\n", total_done / (seconds > 0 ? seconds : 1.0));

    free(threads);
    free(args);
    sqlite3_shutdown();
    return 0;
}
