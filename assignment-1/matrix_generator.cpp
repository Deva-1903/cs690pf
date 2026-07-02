#include <random>
#include "matrix_generator.h"

/**
 * Generates a n×n matrix filled with random double values
 *
 * TODO: Implement this function.
 *
 * @param n The size of the matrix (n × n)
 * @return A Matrix<double> of size n×n filled with random values in range [0.0, 1.0)
 */
Matrix<double> matmul_generate(std::size_t n) {
    Matrix<double> matrix(n);
    static thread_local std::mt19937_64 rng(0x5eed1234ULL);
    std::uniform_real_distribution<double> dist(0.0, 1.0);

    for (std::size_t i = 0; i < n; ++i) {
        for (std::size_t j = 0; j < n; ++j) {
            matrix(i, j) = dist(rng);
        }
    }

    return matrix;
}
