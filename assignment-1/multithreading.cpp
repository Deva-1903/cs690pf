// ============================================================================
// PART 6: MULTITHREADING IMPLEMENTATION
// ============================================================================

#include <algorithm>
#include <cstddef>
#include <iostream>
#include <utility>
#include "matrix_generator.h"

#ifndef UNROLL_FACTOR
#define UNROLL_FACTOR 32
#endif

static_assert(UNROLL_FACTOR > 0, "UNROLL_FACTOR must be positive");

namespace {
constexpr std::size_t kUnrollFactor = UNROLL_FACTOR;

template <std::size_t... Offsets>
inline void accumulate_unrolled(Matrix<double> &C, const Matrix<double> &B,
                                std::size_t i, std::size_t k, std::size_t j, double a_ik,
                                std::index_sequence<Offsets...>) {
    ((C(i, j + Offsets) += a_ik * B(k, j + Offsets)), ...);
}
}  // namespace

/**
 * TODO: Matrix multiplication with multithreading, blocking, loop reordering, and unrolling.
 * Uses blocked + reordered + unrolled multiplication with OpenMP.
 *
 * @param A: Input matrix A (n x n)
 * @param B: Input matrix B (n x n)
 */
Matrix<double> matmul_multithreading(const Matrix<double> &A, const Matrix<double> &B, std::size_t block_size) {
    const std::size_t n = A.size();
    Matrix<double> C(n);

    if (block_size == 0) {
        block_size = 1;
    }

    const std::ptrdiff_t n_signed = static_cast<std::ptrdiff_t>(n);
    const std::ptrdiff_t tile_step = static_cast<std::ptrdiff_t>(block_size);

    #ifdef _OPENMP
    #pragma omp parallel for schedule(static)
    #endif
    for (std::ptrdiff_t ii = 0; ii < n_signed; ii += tile_step) {
        const std::size_t i_begin = static_cast<std::size_t>(ii);
        const std::size_t i_max = std::min(i_begin + block_size, n);
        for (std::size_t kk = 0; kk < n; kk += block_size) {
            const std::size_t k_max = std::min(kk + block_size, n);
            for (std::size_t jj = 0; jj < n; jj += block_size) {
                const std::size_t j_max = std::min(jj + block_size, n);
                for (std::size_t i = i_begin; i < i_max; ++i) {
                    for (std::size_t k = kk; k < k_max; ++k) {
                        const double a_ik = A(i, k);
                        std::size_t j = jj;

                        for (; j + kUnrollFactor <= j_max; j += kUnrollFactor) {
                            accumulate_unrolled(C, B, i, k, j, a_ik, std::make_index_sequence<kUnrollFactor>{});
                        }

                        for (; j < j_max; ++j) {
                            C(i, j) += a_ik * B(k, j);
                        }
                    }
                }
            }
        }
    }

    return C;
}

int main(int argc, char* argv[]) {
    constexpr std::size_t kDefaultBlockSize = 64;

    if (argc != 3 && argc != 4) {
        std::cerr << "Usage: " << argv[0] << " N I [B]" << std::endl;
        std::cerr << "  N: Matrix size (N x N)" << std::endl;
        std::cerr << "  I: Number of iterations" << std::endl;
        std::cerr << "  B: Optional block size (default: " << kDefaultBlockSize << ")" << std::endl;
        return 1;
    }

    std::size_t n = std::stoull(argv[1]);
    int iterations = std::stoi(argv[2]);
    std::size_t block_size = argc == 4 ? std::stoull(argv[3]) : kDefaultBlockSize;

    Matrix<double> A = matmul_generate(n);
    Matrix<double> B = matmul_generate(n);

    Matrix<double> C;
    for (int i = 0; i < iterations; i++) {
        C = matmul_multithreading(A, B, block_size);
    }

    return 0;
}
