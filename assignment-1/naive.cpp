// ============================================================================
// PART 1: NAIVE IMPLEMENTATION
// ============================================================================

#include <iostream>
#include "matrix_generator.h"

/**
 * TODO: Naive matrix multiplication with standard loop order
 *
 * @param A: Input matrix A (n x n)
 * @param B: Input matrix B (n x n)
 */
Matrix<double> matmul_naive(const Matrix<double> &A, const Matrix<double> &B) {
    const std::size_t n = A.size();
    Matrix<double> C(n);

    for (std::size_t i = 0; i < n; ++i) {
        for (std::size_t j = 0; j < n; ++j) {
            double sum = 0.0;
            for (std::size_t k = 0; k < n; ++k) {
                sum += A(i, k) * B(k, j);
            }
            C(i, j) = sum;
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
        Matrix<double> C = matmul_naive(A, B);
    }

    return 0;
}
