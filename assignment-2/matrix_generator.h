#ifndef MATRIX_GENERATOR_H
#define MATRIX_GENERATOR_H

#include "SquareMatrix.h"

// Type definition for matrix
template<typename T>
using Matrix = SquareMatrix<T>;

/**
 * Generates a n×n matrix filled with random double values
 * @param n The size of the matrix (n × n)
 * @return A Matrix<double> of size n×n filled with random values
 */
Matrix<double> matmul_generate(std::size_t n);

#endif // MATRIX_GENERATOR_H
