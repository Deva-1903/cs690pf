// ============================================================================
// PART 1: STARTING IMPLEMENTATION
// ============================================================================

#include <iostream>
#include <algorithm>
#include "matrix_generator.h"

/**
 * Matrix multiplication with loop reordering and tiling.
 *
 * @param A Input matrix A
 * @param B Input matrix B
 * @param block_size Tile size for blocking (default: 64)
 */
Matrix<double> matmul_start(const Matrix<double>& A,
                            const Matrix<double>& B,
                            int block_size)
{
    const std::size_t n = A.size();
    Matrix<double> C(n);
    const std::size_t bs = static_cast<std::size_t>(block_size);

    for (std::size_t ii = 0; ii < n; ii += bs) {
        const std::size_t i_end = std::min(ii + bs, n);
        for (std::size_t kk = 0; kk < n; kk += bs) {
            const std::size_t k_end = std::min(kk + bs, n);
            for (std::size_t jj = 0; jj < n; jj += bs) {
                const std::size_t j_end = std::min(jj + bs, n);
                for (std::size_t i = ii; i < i_end; ++i) {
                    for (std::size_t k = kk; k < k_end; ++k) {
                        const double a_ik = A(i, k);
                        for (std::size_t j = jj; j < j_end; ++j) {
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
    if (argc < 3 || argc > 4) {
        std::cerr << "Usage: " << argv[0] << " N I [BLOCK]" << std::endl;
        std::cerr << "  N: Matrix size (N x N)" << std::endl;
        std::cerr << "  I: Number of iterations" << std::endl;
        std::cerr << "  B: Block size (default: 64)" << std::endl;
        return 1;
    }

    std::size_t n = std::stoull(argv[1]);
    int iterations = std::stoi(argv[2]);
    int block_size = (argc == 4) ? std::stoi(argv[3]) : 64;
    Matrix<double> A = matmul_generate(n);
    Matrix<double> B = matmul_generate(n);

    Matrix<double> C;
    for (int iter = 0; iter < iterations; iter++) {
        C = matmul_start(A, B, block_size);
    }

    return 0;
}
