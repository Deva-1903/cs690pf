// ============================================================================
// PART 4: REGISTER-OPTIMIZED IMPLEMENTATION
// ============================================================================

#include <immintrin.h>
#include <algorithm>
#include <iostream>
#include "matrix_generator.h"

static const std::size_t Kc = 256;
static const std::size_t Mc = 64;
static const std::size_t Nc = 64;
static const std::size_t Mr = 8;
static const std::size_t Nr = 4;

static void micro_kernel_scalar_reg(std::size_t ir_end, std::size_t jr_end,
                                     std::size_t ir, std::size_t jr,
                                     std::size_t pc, std::size_t k_end,
                                     const double* a, const double* b, double* c,
                                     std::size_t n)
{
    for (std::size_t i = ir; i < ir_end; ++i) {
        for (std::size_t k = pc; k < k_end; ++k) {
            const double a_ik = a[i * n + k];
            for (std::size_t j = jr; j < jr_end; ++j) {
                c[i * n + j] += a_ik * b[k * n + j];
            }
        }
    }
}

/**
 * Matrix multiplication with register-aware optimizations implemented on top of cache-aware optimizations.
 *
 * @param A Input matrix A
 * @param B Input matrix B
 */
Matrix<double> matmul_reg(const Matrix<double>& A, const Matrix<double>& B)
{
    const std::size_t n = A.size();
    Matrix<double> C(n);
    const double* a = A.get_data();
    const double* b = B.get_data();
    double* c = C.get_data();

    for (std::size_t jc = 0; jc < n; jc += Nc) {
        const std::size_t j_end = std::min(jc + Nc, n);
        for (std::size_t pc = 0; pc < n; pc += Kc) {
            const std::size_t k_end = std::min(pc + Kc, n);
            for (std::size_t ic = 0; ic < n; ic += Mc) {
                const std::size_t i_end = std::min(ic + Mc, n);
                for (std::size_t jr = jc; jr < j_end; jr += Nr) {
                    const bool j_full = (jr + Nr <= j_end);
                    for (std::size_t ir = ic; ir < i_end; ir += Mr) {
                        const bool i_full = (ir + Mr <= i_end);

                        if (i_full && j_full) {
                            __m256d c0 = _mm256_loadu_pd(c + ir * n + jr);
                            __m256d c1 = _mm256_loadu_pd(c + (ir + 1) * n + jr);
                            __m256d c2 = _mm256_loadu_pd(c + (ir + 2) * n + jr);
                            __m256d c3 = _mm256_loadu_pd(c + (ir + 3) * n + jr);
                            __m256d c4 = _mm256_loadu_pd(c + (ir + 4) * n + jr);
                            __m256d c5 = _mm256_loadu_pd(c + (ir + 5) * n + jr);
                            __m256d c6 = _mm256_loadu_pd(c + (ir + 6) * n + jr);
                            __m256d c7 = _mm256_loadu_pd(c + (ir + 7) * n + jr);

                            for (std::size_t k = pc; k < k_end; ++k) {
                                const __m256d bvec = _mm256_loadu_pd(b + k * n + jr);
                                c0 = _mm256_fmadd_pd(_mm256_broadcast_sd(a + ir * n + k),       bvec, c0);
                                c1 = _mm256_fmadd_pd(_mm256_broadcast_sd(a + (ir + 1) * n + k), bvec, c1);
                                c2 = _mm256_fmadd_pd(_mm256_broadcast_sd(a + (ir + 2) * n + k), bvec, c2);
                                c3 = _mm256_fmadd_pd(_mm256_broadcast_sd(a + (ir + 3) * n + k), bvec, c3);
                                c4 = _mm256_fmadd_pd(_mm256_broadcast_sd(a + (ir + 4) * n + k), bvec, c4);
                                c5 = _mm256_fmadd_pd(_mm256_broadcast_sd(a + (ir + 5) * n + k), bvec, c5);
                                c6 = _mm256_fmadd_pd(_mm256_broadcast_sd(a + (ir + 6) * n + k), bvec, c6);
                                c7 = _mm256_fmadd_pd(_mm256_broadcast_sd(a + (ir + 7) * n + k), bvec, c7);
                            }

                            _mm256_storeu_pd(c + ir * n + jr,       c0);
                            _mm256_storeu_pd(c + (ir + 1) * n + jr, c1);
                            _mm256_storeu_pd(c + (ir + 2) * n + jr, c2);
                            _mm256_storeu_pd(c + (ir + 3) * n + jr, c3);
                            _mm256_storeu_pd(c + (ir + 4) * n + jr, c4);
                            _mm256_storeu_pd(c + (ir + 5) * n + jr, c5);
                            _mm256_storeu_pd(c + (ir + 6) * n + jr, c6);
                            _mm256_storeu_pd(c + (ir + 7) * n + jr, c7);
                        } else {
                            micro_kernel_scalar_reg(std::min(ir + Mr, i_end),
                                                    std::min(jr + Nr, j_end),
                                                    ir, jr, pc, k_end, a, b, c, n);
                        }
                    }
                }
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

    for (int iter = 0; iter < iterations; iter++) {
        Matrix<double> C = matmul_reg(A, B);
    }

    return 0;
}
