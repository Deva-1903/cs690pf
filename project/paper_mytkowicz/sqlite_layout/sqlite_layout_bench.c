#define _POSIX_C_SOURCE 200809L

#include <errno.h>
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "sqlite3.h"

enum {
  DEFAULT_ACCOUNTS = 25000,
  DEFAULT_TXNS = 100000,
  DEFAULT_QUERY_REPS = 250
};

static double seconds_now(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return 0.0;
  }
  return (double)ts.tv_sec + (double)ts.tv_nsec / 1000000000.0;
}

static int parse_int(const char *text, int fallback) {
  if (text == NULL || *text == '\0') {
    return fallback;
  }
  char *end = NULL;
  errno = 0;
  long value = strtol(text, &end, 10);
  if (errno != 0 || end == text || *end != '\0' || value <= 0 || value > 1000000000L) {
    return fallback;
  }
  return (int)value;
}

static void fail_sqlite(sqlite3 *db, const char *context, int rc) {
  fprintf(stderr, "%s failed: rc=%d msg=%s\n", context, rc, db ? sqlite3_errmsg(db) : "no db");
}

static int exec_sql(sqlite3 *db, const char *sql) {
  char *errmsg = NULL;
  int rc = sqlite3_exec(db, sql, NULL, NULL, &errmsg);
  if (rc != SQLITE_OK) {
    fprintf(stderr, "sqlite3_exec failed: %s\nSQL: %s\n", errmsg ? errmsg : "unknown", sql);
    sqlite3_free(errmsg);
    return rc;
  }
  return SQLITE_OK;
}

static int prepare(sqlite3 *db, sqlite3_stmt **stmt, const char *sql) {
  int rc = sqlite3_prepare_v2(db, sql, -1, stmt, NULL);
  if (rc != SQLITE_OK) {
    fail_sqlite(db, "prepare", rc);
    fprintf(stderr, "SQL: %s\n", sql);
  }
  return rc;
}

static int insert_accounts(sqlite3 *db, int accounts) {
  sqlite3_stmt *stmt = NULL;
  int rc = prepare(db, &stmt,
                   "INSERT INTO accounts(id, bucket, value, payload) VALUES(?1, ?2, ?3, ?4)");
  if (rc != SQLITE_OK) {
    return rc;
  }

  char payload[64];
  for (int i = 1; i <= accounts; i++) {
    int bucket = (i * 37) % 1024;
    int value = (i * 1103515245U + 12345U) & 0x7fffffff;
    snprintf(payload, sizeof(payload), "acct-%05d-bucket-%04d-group-%02d", i, bucket, i % 97);

    sqlite3_bind_int(stmt, 1, i);
    sqlite3_bind_int(stmt, 2, bucket);
    sqlite3_bind_int(stmt, 3, value % 100000);
    sqlite3_bind_text(stmt, 4, payload, -1, SQLITE_TRANSIENT);
    rc = sqlite3_step(stmt);
    if (rc != SQLITE_DONE) {
      fail_sqlite(db, "insert account", rc);
      sqlite3_finalize(stmt);
      return rc;
    }
    sqlite3_reset(stmt);
    sqlite3_clear_bindings(stmt);
  }
  sqlite3_finalize(stmt);
  return SQLITE_OK;
}

static int insert_txns(sqlite3 *db, int accounts, int txns) {
  sqlite3_stmt *stmt = NULL;
  int rc = prepare(db, &stmt,
                   "INSERT INTO tx(id, account_id, amount, category, tag) VALUES(?1, ?2, ?3, ?4, ?5)");
  if (rc != SQLITE_OK) {
    return rc;
  }

  char tag[48];
  for (int i = 1; i <= txns; i++) {
    int account_id = ((i * 48271) % accounts) + 1;
    int amount = (int)(((uint64_t)i * 6364136223846793005ULL + 1442695040888963407ULL) % 200000ULL) - 100000;
    int category = (i * 17 + account_id) % 256;
    snprintf(tag, sizeof(tag), "tag-%03d-%05d", category, i % 10007);

    sqlite3_bind_int(stmt, 1, i);
    sqlite3_bind_int(stmt, 2, account_id);
    sqlite3_bind_int(stmt, 3, amount);
    sqlite3_bind_int(stmt, 4, category);
    sqlite3_bind_text(stmt, 5, tag, -1, SQLITE_TRANSIENT);
    rc = sqlite3_step(stmt);
    if (rc != SQLITE_DONE) {
      fail_sqlite(db, "insert tx", rc);
      sqlite3_finalize(stmt);
      return rc;
    }
    sqlite3_reset(stmt);
    sqlite3_clear_bindings(stmt);
  }
  sqlite3_finalize(stmt);
  return SQLITE_OK;
}

static int run_statement_to_completion(sqlite3 *db, sqlite3_stmt *stmt, uint64_t *checksum) {
  int rc = SQLITE_OK;
  int columns = sqlite3_column_count(stmt);
  while ((rc = sqlite3_step(stmt)) == SQLITE_ROW) {
    for (int i = 0; i < columns; i++) {
      switch (sqlite3_column_type(stmt, i)) {
        case SQLITE_INTEGER:
          *checksum += (uint64_t)sqlite3_column_int64(stmt, i) * (uint64_t)(i + 1);
          break;
        case SQLITE_FLOAT:
          *checksum += (uint64_t)(sqlite3_column_double(stmt, i) * 1000.0);
          break;
        case SQLITE_TEXT: {
          const unsigned char *text = sqlite3_column_text(stmt, i);
          if (text != NULL) {
            *checksum += (uint64_t)text[0] + (uint64_t)sqlite3_column_bytes(stmt, i);
          }
          break;
        }
        default:
          *checksum += (uint64_t)i;
          break;
      }
    }
  }
  if (rc != SQLITE_DONE) {
    fail_sqlite(db, "query step", rc);
    return rc;
  }
  sqlite3_reset(stmt);
  sqlite3_clear_bindings(stmt);
  return SQLITE_OK;
}

static int run_queries(sqlite3 *db, int query_reps, uint64_t *checksum) {
  sqlite3_stmt *join_stmt = NULL;
  sqlite3_stmt *agg_stmt = NULL;
  sqlite3_stmt *range_stmt = NULL;
  int rc = prepare(
      db, &join_stmt,
      "SELECT a.bucket, count(*), sum(t.amount), avg(a.value) "
      "FROM tx t JOIN accounts a ON a.id = t.account_id "
      "WHERE a.bucket BETWEEN ?1 AND ?2 AND t.category BETWEEN ?3 AND ?4 "
      "GROUP BY a.bucket ORDER BY sum(t.amount) DESC LIMIT 12");
  if (rc != SQLITE_OK) {
    goto cleanup;
  }
  rc = prepare(
      db, &agg_stmt,
      "SELECT category, count(*), sum(amount), min(amount), max(amount) "
      "FROM tx WHERE tag >= ?1 AND tag < ?2 GROUP BY category HAVING count(*) > 5 "
      "ORDER BY category");
  if (rc != SQLITE_OK) {
    goto cleanup;
  }
  rc = prepare(
      db, &range_stmt,
      "SELECT count(*), sum(value), avg(value) FROM accounts "
      "WHERE payload LIKE ?1 AND bucket IN (?2, ?3, ?4, ?5)");
  if (rc != SQLITE_OK) {
    goto cleanup;
  }

  for (int i = 0; i < query_reps; i++) {
    int lo_bucket = (i * 13) % 900;
    int hi_bucket = lo_bucket + 96;
    int cat_lo = (i * 7) % 190;
    int cat_hi = cat_lo + 48;
    char tag_lo[32];
    char tag_hi[32];
    char like_pat[32];
    snprintf(tag_lo, sizeof(tag_lo), "tag-%03d-", cat_lo);
    snprintf(tag_hi, sizeof(tag_hi), "tag-%03d-", cat_hi + 1);
    snprintf(like_pat, sizeof(like_pat), "acct-%%%02d%%", i % 97);

    sqlite3_bind_int(join_stmt, 1, lo_bucket);
    sqlite3_bind_int(join_stmt, 2, hi_bucket);
    sqlite3_bind_int(join_stmt, 3, cat_lo);
    sqlite3_bind_int(join_stmt, 4, cat_hi);
    rc = run_statement_to_completion(db, join_stmt, checksum);
    if (rc != SQLITE_OK) {
      goto cleanup;
    }

    sqlite3_bind_text(agg_stmt, 1, tag_lo, -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(agg_stmt, 2, tag_hi, -1, SQLITE_TRANSIENT);
    rc = run_statement_to_completion(db, agg_stmt, checksum);
    if (rc != SQLITE_OK) {
      goto cleanup;
    }

    sqlite3_bind_text(range_stmt, 1, like_pat, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int(range_stmt, 2, (i * 11) % 1024);
    sqlite3_bind_int(range_stmt, 3, (i * 17) % 1024);
    sqlite3_bind_int(range_stmt, 4, (i * 23) % 1024);
    sqlite3_bind_int(range_stmt, 5, (i * 29) % 1024);
    rc = run_statement_to_completion(db, range_stmt, checksum);
    if (rc != SQLITE_OK) {
      goto cleanup;
    }
  }

cleanup:
  sqlite3_finalize(join_stmt);
  sqlite3_finalize(agg_stmt);
  sqlite3_finalize(range_stmt);
  return rc;
}

static void usage(const char *argv0) {
  fprintf(stderr,
          "Usage: %s [--accounts N] [--txns N] [--query-reps N] [--database :memory:]\n",
          argv0);
}

int main(int argc, char **argv) {
  int accounts = parse_int(getenv("SQLITE_LAYOUT_ACCOUNTS"), DEFAULT_ACCOUNTS);
  int txns = parse_int(getenv("SQLITE_LAYOUT_TXNS"), DEFAULT_TXNS);
  int query_reps = parse_int(getenv("SQLITE_LAYOUT_QUERY_REPS"), DEFAULT_QUERY_REPS);
  const char *database = getenv("SQLITE_LAYOUT_DB");
  if (database == NULL || *database == '\0') {
    database = ":memory:";
  }

  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--accounts") == 0 && i + 1 < argc) {
      accounts = parse_int(argv[++i], accounts);
    } else if (strcmp(argv[i], "--txns") == 0 && i + 1 < argc) {
      txns = parse_int(argv[++i], txns);
    } else if (strcmp(argv[i], "--query-reps") == 0 && i + 1 < argc) {
      query_reps = parse_int(argv[++i], query_reps);
    } else if (strcmp(argv[i], "--database") == 0 && i + 1 < argc) {
      database = argv[++i];
    } else if (strcmp(argv[i], "--help") == 0) {
      usage(argv[0]);
      return 0;
    } else {
      usage(argv[0]);
      return 2;
    }
  }

  sqlite3 *db = NULL;
  double start = seconds_now();
  int rc = sqlite3_open_v2(database, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_PRIVATECACHE, NULL);
  if (rc != SQLITE_OK) {
    fail_sqlite(db, "sqlite3_open_v2", rc);
    sqlite3_close(db);
    return 1;
  }

  rc = exec_sql(db,
                "PRAGMA journal_mode=OFF;"
                "PRAGMA synchronous=OFF;"
                "PRAGMA temp_store=MEMORY;"
                "PRAGMA locking_mode=EXCLUSIVE;"
                "PRAGMA cache_size=-200000;"
                "CREATE TABLE accounts(id INTEGER PRIMARY KEY, bucket INTEGER NOT NULL, value INTEGER NOT NULL, payload TEXT NOT NULL);"
                "CREATE TABLE tx(id INTEGER PRIMARY KEY, account_id INTEGER NOT NULL, amount INTEGER NOT NULL, category INTEGER NOT NULL, tag TEXT NOT NULL);"
                "BEGIN IMMEDIATE;");
  if (rc != SQLITE_OK) {
    sqlite3_close(db);
    return 1;
  }

  rc = insert_accounts(db, accounts);
  if (rc == SQLITE_OK) {
    rc = insert_txns(db, accounts, txns);
  }
  if (rc == SQLITE_OK) {
    rc = exec_sql(db, "COMMIT;");
  }
  if (rc != SQLITE_OK) {
    sqlite3_close(db);
    return 1;
  }

  rc = exec_sql(db,
                "CREATE INDEX idx_accounts_bucket ON accounts(bucket, value);"
                "CREATE INDEX idx_tx_account_category ON tx(account_id, category);"
                "CREATE INDEX idx_tx_category_tag ON tx(category, tag);"
                "ANALYZE;");
  if (rc != SQLITE_OK) {
    sqlite3_close(db);
    return 1;
  }

  uint64_t checksum = 0;
  rc = run_queries(db, query_reps, &checksum);
  double end = seconds_now();
  if (rc != SQLITE_OK) {
    sqlite3_close(db);
    return 1;
  }

  int memory_used = sqlite3_memory_used() > INT32_MAX ? INT32_MAX : (int)sqlite3_memory_used();
  sqlite3_close(db);

  double elapsed = end - start;
  printf("elapsed_seconds=%.9f\n", elapsed);
  printf("accounts=%d\n", accounts);
  printf("transactions=%d\n", txns);
  printf("query_reps=%d\n", query_reps);
  printf("database=%s\n", database);
  printf("sqlite_version=%s\n", sqlite3_libversion());
  printf("sqlite_memory_used=%d\n", memory_used);
  printf("checksum=%" PRIu64 "\n", checksum);
  return elapsed > 0.0 ? 0 : 2;
}
