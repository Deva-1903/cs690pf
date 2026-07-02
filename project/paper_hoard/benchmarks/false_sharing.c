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
  uint64_t iterations;
  size_t object_size;
  int allocate_in_thread;
  void **objects;
  simple_barrier_t *ready_barrier;
  simple_barrier_t *start_barrier;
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
          "Usage: %s [--threads N] [--iterations N] [--object-size N] "
          "[--cache-line N] [--alloc-mode thread|main]\n",
          argv0);
}

static void *worker_main(void *opaque) {
  worker_arg_t *arg = (worker_arg_t *)opaque;
  if (arg->allocate_in_thread) {
    arg->objects[arg->thread_id] = calloc(1, arg->object_size);
    if (arg->objects[arg->thread_id] == NULL) {
      arg->failed = 1;
    }
  }

  barrier_wait(arg->ready_barrier);
  barrier_wait(arg->start_barrier);

  if (arg->failed || arg->objects[arg->thread_id] == NULL) {
    return NULL;
  }

  volatile uint64_t *counter = (volatile uint64_t *)arg->objects[arg->thread_id];
  uint64_t local = (uint64_t)arg->thread_id + 1;
  for (uint64_t i = 0; i < arg->iterations; i++) {
    *counter = *counter + 1U;
    local += *counter + (i & 7U);
  }
  arg->checksum = local ^ *counter;
  return NULL;
}

static uint64_t count_shared_cacheline_pairs(void **objects, int threads, size_t cache_line) {
  uint64_t pairs = 0;
  for (int i = 0; i < threads; i++) {
    uintptr_t ai = (uintptr_t)objects[i] / cache_line;
    for (int j = i + 1; j < threads; j++) {
      uintptr_t aj = (uintptr_t)objects[j] / cache_line;
      if (ai == aj) {
        pairs++;
      }
    }
  }
  return pairs;
}

int main(int argc, char **argv) {
  int threads = 2;
  uint64_t iterations = parse_u64(getenv("FALSE_ITERS"), 50000000);
  size_t object_size = parse_size(getenv("FALSE_OBJECT_SIZE"), 16);
  size_t cache_line = parse_size(getenv("CACHE_LINE_SIZE"), 64);
  int allocate_in_thread = 1;

  const char *env_mode = getenv("FS_ALLOC_MODE");
  if (env_mode != NULL && strcmp(env_mode, "main") == 0) {
    allocate_in_thread = 0;
  }

  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--threads") == 0 && i + 1 < argc) {
      threads = (int)parse_u64(argv[++i], (uint64_t)threads);
    } else if (strcmp(argv[i], "--iterations") == 0 && i + 1 < argc) {
      iterations = parse_u64(argv[++i], iterations);
    } else if (strcmp(argv[i], "--object-size") == 0 && i + 1 < argc) {
      object_size = parse_size(argv[++i], object_size);
    } else if (strcmp(argv[i], "--cache-line") == 0 && i + 1 < argc) {
      cache_line = parse_size(argv[++i], cache_line);
    } else if (strcmp(argv[i], "--alloc-mode") == 0 && i + 1 < argc) {
      const char *mode = argv[++i];
      if (strcmp(mode, "thread") == 0) {
        allocate_in_thread = 1;
      } else if (strcmp(mode, "main") == 0) {
        allocate_in_thread = 0;
      } else {
        usage(argv[0]);
        return 2;
      }
    } else if (strcmp(argv[i], "--help") == 0) {
      usage(argv[0]);
      return 0;
    } else {
      usage(argv[0]);
      return 2;
    }
  }

  if (threads < 1 || object_size < sizeof(uint64_t) || cache_line < sizeof(uint64_t)) {
    usage(argv[0]);
    return 2;
  }

  void **objects = (void **)calloc((size_t)threads, sizeof(void *));
  pthread_t *thread_ids = (pthread_t *)calloc((size_t)threads, sizeof(pthread_t));
  worker_arg_t *args = (worker_arg_t *)calloc((size_t)threads, sizeof(worker_arg_t));
  if (objects == NULL || thread_ids == NULL || args == NULL) {
    fprintf(stderr, "failed to allocate benchmark bookkeeping\n");
    free(objects);
    free(thread_ids);
    free(args);
    return 1;
  }

  if (!allocate_in_thread) {
    for (int i = 0; i < threads; i++) {
      objects[i] = calloc(1, object_size);
      if (objects[i] == NULL) {
        fprintf(stderr, "main allocation failed for object %d\n", i);
        free(objects);
        free(thread_ids);
        free(args);
        return 1;
      }
    }
  }

  simple_barrier_t ready_barrier;
  simple_barrier_t start_barrier;
  barrier_init(&ready_barrier, threads + 1);
  barrier_init(&start_barrier, threads + 1);

  for (int i = 0; i < threads; i++) {
    args[i].thread_id = i;
    args[i].iterations = iterations;
    args[i].object_size = object_size;
    args[i].allocate_in_thread = allocate_in_thread;
    args[i].objects = objects;
    args[i].ready_barrier = &ready_barrier;
    args[i].start_barrier = &start_barrier;
    int rc = pthread_create(&thread_ids[i], NULL, worker_main, &args[i]);
    if (rc != 0) {
      fprintf(stderr, "pthread_create failed for thread %d: %s\n", i, strerror(rc));
      return 1;
    }
  }

  barrier_wait(&ready_barrier);

  int failed = 0;
  for (int i = 0; i < threads; i++) {
    failed |= args[i].failed;
  }
  uint64_t shared_pairs = failed ? 0 : count_shared_cacheline_pairs(objects, threads, cache_line);

  uintptr_t min_addr = UINTPTR_MAX;
  uintptr_t max_addr = 0;
  if (!failed) {
    for (int i = 0; i < threads; i++) {
      uintptr_t addr = (uintptr_t)objects[i];
      if (addr < min_addr) {
        min_addr = addr;
      }
      if (addr > max_addr) {
        max_addr = addr;
      }
    }
  }

  double start = seconds_now();
  barrier_wait(&start_barrier);

  uint64_t checksum = 0;
  for (int i = 0; i < threads; i++) {
    pthread_join(thread_ids[i], NULL);
    failed |= args[i].failed;
    checksum ^= args[i].checksum + (uint64_t)i;
  }
  double end = seconds_now();

  for (int i = 0; i < threads; i++) {
    free(objects[i]);
  }

  uint64_t total_writes = iterations * (uint64_t)threads;
  double elapsed = end - start;
  double writes_per_sec = elapsed > 0.0 ? (double)total_writes / elapsed : 0.0;
  uintptr_t span = (!failed && max_addr >= min_addr) ? max_addr - min_addr : 0;

  printf("elapsed_seconds=%.9f\n", elapsed);
  printf("threads=%d\n", threads);
  printf("iterations_per_thread=%" PRIu64 "\n", iterations);
  printf("total_writes=%" PRIu64 "\n", total_writes);
  printf("ops_per_sec=%.3f\n", writes_per_sec);
  printf("object_size=%zu\n", object_size);
  printf("cache_line_size=%zu\n", cache_line);
  printf("alloc_mode=%s\n", allocate_in_thread ? "thread" : "main");
  printf("shared_cacheline_pairs=%" PRIu64 "\n", shared_pairs);
  printf("address_span_bytes=%" PRIuPTR "\n", span);
  printf("checksum=%" PRIu64 "\n", checksum);

  free(objects);
  free(thread_ids);
  free(args);
  return failed ? 1 : 0;
}
