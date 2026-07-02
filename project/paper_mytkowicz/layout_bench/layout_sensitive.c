#define _POSIX_C_SOURCE 200809L

#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#if defined(__GNUC__) || defined(__clang__)
#define NOINLINE __attribute__((noinline))
#define USED __attribute__((used))
#define ALIGNED(n) __attribute__((aligned(n)))
#else
#define NOINLINE
#define USED
#define ALIGNED(n)
#endif

enum {
  STACK_ELEMS = 8192,
  GLOBAL_ELEMS = 262144,
  DEFAULT_ITERS = 20000000
};

static uint64_t global_table[GLOBAL_ELEMS] ALIGNED(64);
static volatile uint64_t sink_value USED;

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
  unsigned long long parsed = strtoull(text, &end, 10);
  if (end == text || *end != '\0') {
    return fallback;
  }
  return (uint64_t)parsed;
}

static void init_global(void) {
  uint64_t x = 0x9e3779b97f4a7c15ULL;
  for (size_t i = 0; i < GLOBAL_ELEMS; i++) {
    x ^= x >> 12;
    x ^= x << 25;
    x ^= x >> 27;
    global_table[i] = x * 0x2545f4914f6cdd1dULL;
  }
}

static NOINLINE uint64_t hot_kernel(uint64_t iterations, int print_layout) {
  volatile uint64_t stack_table[STACK_ELEMS];
  uint64_t acc = 0x123456789abcdef0ULL;

  for (size_t i = 0; i < STACK_ELEMS; i++) {
    stack_table[i] = (uint64_t)i * 0x100000001b3ULL;
  }

  if (print_layout) {
    uintptr_t stack_addr = (uintptr_t)&stack_table[0];
    uintptr_t global_addr = (uintptr_t)&global_table[0];
    printf("stack_addr_mod4096=%" PRIuPTR "\n", stack_addr & 4095U);
    printf("global_addr_mod4096=%" PRIuPTR "\n", global_addr & 4095U);
    printf("stack_global_xor_mod4096=%" PRIuPTR "\n", (stack_addr ^ global_addr) & 4095U);
  }

  for (uint64_t i = 0; i < iterations; i++) {
    size_t stack_idx = (size_t)((i * 512ULL) & (STACK_ELEMS - 1));
    size_t global_idx = (size_t)((i * 512ULL) & (GLOBAL_ELEMS - 1));

    uint64_t local = stack_table[stack_idx];
    uint64_t global = global_table[global_idx];
    uint64_t mixed = local ^ (global + acc + i);

    stack_table[stack_idx] = mixed + (acc >> 7);
    acc += (mixed ^ (mixed >> 17)) + 0x9e3779b97f4a7c15ULL;

    if ((acc & 0x7fffU) == 0x1234U) {
      acc ^= global_table[(global_idx + 64U) & (GLOBAL_ELEMS - 1)];
    }
  }

  sink_value = acc;
  return acc;
}

int main(int argc, char **argv) {
  uint64_t iterations = parse_u64(getenv("BENCH_ITERS"), DEFAULT_ITERS);
  int print_layout = 0;
  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--print-layout") == 0) {
      print_layout = 1;
    } else if (strcmp(argv[i], "--iters") == 0 && i + 1 < argc) {
      iterations = parse_u64(argv[++i], iterations);
    }
  }

  init_global();

  double start = seconds_now();
  uint64_t result = hot_kernel(iterations, print_layout);
  double end = seconds_now();
  double elapsed = end - start;

  printf("elapsed_seconds=%.9f\n", elapsed);
  printf("iterations=%" PRIu64 "\n", iterations);
  printf("result=%" PRIu64 "\n", result);
  return elapsed > 0.0 ? 0 : 2;
}
