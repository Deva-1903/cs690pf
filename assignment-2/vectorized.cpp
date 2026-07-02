// ============================================================================
// PART 2: VECTORIZATION IMPLEMENTATION
// ============================================================================

#include <immintrin.h>
#include <iostream>
#include <algorithm>
#include "matrix_generator.h"

/**
 * Matrix multiplication with AVX2+FMA vectorization implemented on top of loop reordering and tiling.
 *
 * @param A Input matrix A
 * @param B Input matrix B
 * @param block_size Tile size for blocking (default: 64)
 */
Matrix<double> matmul_vectorized(const Matrix<double>& A,
                            const Matrix<double>& B,
                            int block_size)
{
    const std::size_t n = A.size();
    Matrix<double> C(n);
    const double* a = A.get_data();
    const double* b = B.get_data();
    double* c = C.get_data();
    const std::size_t bs = static_cast<std::size_t>(block_size);

    for (std::size_t ii = 0; ii < n; ii += bs) {
        const std::size_t i_end = std::min(ii + bs, n);
        for (std::size_t kk = 0; kk < n; kk += bs) {
            const std::size_t k_end = std::min(kk + bs, n);
            for (std::size_t jj = 0; jj < n; jj += bs) {
                const std::size_t j_end = std::min(jj + bs, n);
                for (std::size_t i = ii; i < i_end; ++i) {
                    for (std::size_t k = kk; k < k_end; ++k) {
                        const __m256d a_ik = _mm256_set1_pd(a[i * n + k]);
                        std::size_t j = jj;
                        for (; j + 4 <= j_end; j += 4) {
                            __m256d c_ij = _mm256_loadu_pd(c + i * n + j);
                            const __m256d b_kj = _mm256_loadu_pd(b + k * n + j);
                            c_ij = _mm256_fmadd_pd(a_ik, b_kj, c_ij);
                            _mm256_storeu_pd(c + i * n + j, c_ij);
                        }
                        for (; j < j_end; ++j) {
                            c[i * n + j] += a[i * n + k] * b[k * n + j];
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
        C = matmul_vectorized(A, B, block_size);
    }

    return 0;
}
