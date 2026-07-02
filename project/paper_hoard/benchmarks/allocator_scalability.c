#define _POSIX_C_SOURCE 200809L

#include <errno.h>
#include <inttypes.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

typedef struct {
  pthread_mutex_t mutex;
  pthread_cond_t cond;
  int waiting;
  int generation;
  int parties;
} simple_barrier_t;

typedef struct {
  int thread_id;
  uint64_t ops_per_thread;
  size_t min_size;
  size_t max_size;
  size_t batch;
  simple_barrier_t *barrier;
  uint64_t checksum;
  int failed;
} worker_arg_t;

static void barrier_init(simple_barrier_t *barrier, int parties) {
  pthread_mutex_init(&barrier->mutex, NULL);
  pthread_cond_init(&barrier->cond, NULL);
  barrier->waiting = 0;
  barrier->generation = 0;
  barrier->parties = parties;
}

static void barrier_wait(simple_barrier_t *barrier) {
  pthread_mutex_lock(&barrier->mutex);
  int generation = barrier->generation;
  barrier->waiting++;
  if (barrier->waiting == barrier->parties) {
    barrier->generation++;
    barrier->waiting = 0;
    pthread_cond_broadcast(&barrier->cond);
  } else {
    while (generation == barrier->generation) {
      pthread_cond_wait(&barrier->cond, &barrier->mutex);
    }
  }
  pthread_mutex_unlock(&barrier->mutex);
}

static double seconds_now(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return 0.0;
  }
  return (double)ts.tv_sec + (double)ts.tv_nsec / 1000000000.0;
}

static uint64_t parse_u64(const char *text, uint64_t fallback) {
  if (text == NULL || *text == '\0') {
    return fallback;
  }
  char *end = NULL;
  errno = 0;
  unsigned long long value = strtoull(text, &end, 10);
  if (errno != 0 || end == text || *end != '\0') {
    return fallback;
  }
  return (uint64_t)value;
}

static size_t parse_size(const char *text, size_t fallback) {
  uint64_t parsed = parse_u64(text, (uint64_t)fallback);
  if (parsed == 0) {
    return fallback;
  }
  return (size_t)parsed;
}

static void usage(const char *argv0) {
  fprintf(stderr,
          "Usage: %s [--threads N] [--ops-per-thread N] [--min-size N] "
          "[--max-size N] [--batch N]\n",
          argv0);
}

static void *worker_main(void *opaque) {
  worker_arg_t *arg = (worker_arg_t *)opaque;
  void **ptrs = (void **)calloc(arg->batch, sizeof(void *));
  if (ptrs == NULL) {
    arg->failed = 1;
    return NULL;
  }

  size_t range = arg->max_size >= arg->min_size ? arg->max_size - arg->min_size + 1 : 1;
  uint64_t checksum = (uint64_t)arg->thread_id + 0x9e3779b97f4a7c15ULL;

  barrier_wait(arg->barrier);

  uint64_t done = 0;
  while (done < arg->ops_per_thread) {
    size_t chunk = arg->batch;
    if (arg->ops_per_thread - done < (uint64_t)chunk) {
      chunk = (size_t)(arg->ops_per_thread - done);
    }

    for (size_t i = 0; i < chunk; i++) {
      size_t size = arg->min_size + (size_t)((done + i + (uint64_t)arg->thread_id * 131ULL) % range);
      unsigned char *p = (unsigned char *)malloc(size);
      if (p == NULL) {
        arg->failed = 1;
        chunk = i;
        break;
      }
      p[0] = (unsigned char)(size + arg->thread_id);
      p[size - 1] = (unsigned char)(checksum >> 8);
      checksum += p[0] + p[size - 1] + (uintptr_t)p;
      ptrs[i] = p;
    }

    for (size_t i = 0; i < chunk; i++) {
      free(ptrs[i]);
      ptrs[i] = NULL;
    }

    done += chunk;
    if (arg->failed) {
      break;
    }
  }

  arg->checksum = checksum;
  free(ptrs);
  return NULL;
}

int main(int argc, char **argv) {
  int threads = 1;
  uint64_t ops_per_thread = parse_u64(getenv("OPS_PER_THREAD"), 500000);
  size_t min_size = parse_size(getenv("MIN_ALLOC_SIZE"), 16);
  size_t max_size = parse_size(getenv("MAX_ALLOC_SIZE"), 256);
  size_t batch = parse_size(getenv("ALLOC_BATCH"), 64);

  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--threads") == 0 && i + 1 < argc) {
      threads = (int)parse_u64(argv[++i], (uint64_t)threads);
    } else if (strcmp(argv[i], "--ops-per-thread") == 0 && i + 1 < argc) {
      ops_per_thread = parse_u64(argv[++i], ops_per_thread);
    } else if (strcmp(argv[i], "--min-size") == 0 && i + 1 < argc) {
      min_size = parse_size(argv[++i], min_size);
    } else if (strcmp(argv[i], "--max-size") == 0 && i + 1 < argc) {
      max_size = parse_size(argv[++i], max_size);
    } else if (strcmp(argv[i], "--batch") == 0 && i + 1 < argc) {
      batch = parse_size(argv[++i], batch);
    } else if (strcmp(argv[i], "--help") == 0) {
      usage(argv[0]);
      return 0;
    } else {
      usage(argv[0]);
      return 2;
    }
  }

  if (threads < 1 || batch < 1 || min_size < 1 || max_size < min_size) {
    usage(argv[0]);
    return 2;
  }

  pthread_t *thread_ids = (pthread_t *)calloc((size_t)threads, sizeof(pthread_t));
  worker_arg_t *args = (worker_arg_t *)calloc((size_t)threads, sizeof(worker_arg_t));
  if (thread_ids == NULL || args == NULL) {
    fprintf(stderr, "failed to allocate thread bookkeeping\n");
    free(thread_ids);
    free(args);
    return 1;
  }

  simple_barrier_t barrier;
  barrier_init(&barrier, threads + 1);

  for (int i = 0; i < threads; i++) {
    args[i].thread_id = i;
    args[i].ops_per_thread = ops_per_thread;
    args[i].min_size = min_size;
    args[i].max_size = max_size;
    args[i].batch = batch;
    args[i].barrier = &barrier;
    int rc = pthread_create(&thread_ids[i], NULL, worker_main, &args[i]);
    if (rc != 0) {
      fprintf(stderr, "pthread_create failed for thread %d: %s\n", i, strerror(rc));
      free(thread_ids);
      free(args);
      return 1;
    }
  }

  double start = seconds_now();
  barrier_wait(&barrier);

  int failed = 0;
  uint64_t checksum = 0;
  for (int i = 0; i < threads; i++) {
    pthread_join(thread_ids[i], NULL);
    failed |= args[i].failed;
    checksum ^= args[i].checksum + (uint64_t)i;
  }
  double end = seconds_now();

  uint64_t total_ops = ops_per_thread * (uint64_t)threads;
  double elapsed = end - start;
  double ops_per_sec = elapsed > 0.0 ? (double)total_ops / elapsed : 0.0;

  printf("elapsed_seconds=%.9f\n", elapsed);
  printf("threads=%d\n", threads);
  printf("ops_per_thread=%" PRIu64 "\n", ops_per_thread);
  printf("total_malloc_free_pairs=%" PRIu64 "\n", total_ops);
  printf("ops_per_sec=%.3f\n", ops_per_sec);
  printf("min_size=%zu\n", min_size);
  printf("max_size=%zu\n", max_size);
  printf("batch=%zu\n", batch);
  printf("checksum=%" PRIu64 "\n", checksum);

  free(thread_ids);
  free(args);
  return failed ? 1 : 0;
}
