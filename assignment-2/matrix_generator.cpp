#include <random>
#include "matrix_generator.h"

/**
 * Generates a n×n matrix filled with random double values
 *
 * TODO: Implement this function
 *
 * @param n The size of the matrix (n × n)
 * @return A Matrix<double> of size n×n filled with random values
 */
Matrix<double> matmul_generate(std::size_t n) {

    // Initialize random number generator
    std::random_device rd;
    std::mt19937 gen(rd());
    std::uniform_real_distribution<double> dis(0.0, 1.0);

    // Create n×n matrix
    Matrix<double> matrix(n);

    // Fill matrix with random values
    for (std::size_t i = 0; i < n; ++i) {
        for (std::size_t j = 0; j < n; ++j) {
            matrix(i, j) = dis(gen);
        }
    }

    return matrix;

}
