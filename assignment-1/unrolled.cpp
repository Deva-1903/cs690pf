// ============================================================================
// PART 5: LOOP UNROLLING IMPLEMENTATION
// ============================================================================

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
 * TODO: Matrix multiplication with loop unrolling and loop reordering.
 *
 * @param A: Input matrix A (n x n)
 * @param B: Input matrix B (n x n)
 */
Matrix<double> matmul_unrolled(const Matrix<double> &A, const Matrix<double> &B) {
    const std::size_t n = A.size();
    Matrix<double> C(n);

    for (std::size_t i = 0; i < n; ++i) {
        for (std::size_t k = 0; k < n; ++k) {
            const double a_ik = A(i, k);
            std::size_t j = 0;

            for (; j + kUnrollFactor <= n; j += kUnrollFactor) {
                accumulate_unrolled(C, B, i, k, j, a_ik, std::make_index_sequence<kUnrollFactor>{});
            }

            for (; j < n; ++j) {
                C(i, j) += a_ik * B(k, j);
            }
        }
    }

    return C;
}

int main(int argc, char* argv[]) {
    if (argc != 3) {
        std::cerr << "Usage: " << argv[0] << " N I" << std::endl;
        std::cerr << "  N: Matrix size (N x N)" << std::endl;
        std::cerr << "  I: Number of iterations" << std::endl;
        return 1;
    }

    std::size_t n = std::stoull(argv[1]);
    int iterations = std::stoi(argv[2]);

    Matrix<double> A = matmul_generate(n);
    Matrix<double> B = matmul_generate(n);

    for (int i = 0; i < iterations; i++) {
        Matrix<double> C = matmul_unrolled(A, B);
    }

    return 0;
}
