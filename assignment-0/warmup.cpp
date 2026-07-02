#include <iostream>
#include <cstdlib>
#include <cstring>
#include <vector>
#include <algorithm>
#include <random>

// Pattern 1: Sequential access
void sequential_access(long* array, size_t size, int iterations) {
    long sum = 0;

    for (int iter = 0; iter < iterations; iter++) {
        for (size_t i = 0; i < size; i++) {
            sum += array[i];
        }
    }

    // Prevent compiler from optimizing away the computation
    volatile long result = sum;
    (void)result;
}

// Pattern 2: Strided access (stride in elements, 8 bytes each)
void strided_access(long* array, size_t size, size_t stride, int iterations) {
    long sum = 0;

    for (int iter = 0; iter < iterations; iter++) {
        for (size_t i = 0; i * stride < size; i++) {
            sum += array[i * stride];
        }
    }

    // Prevent compiler from optimizing away the computation
    volatile long result = sum;
    (void)result;
}

// Pattern 3: Random access using shuffled index vector
void random_access(long* array, size_t size, int iterations) {
    long sum = 0;

    // Create a vector of indices and shuffle it once
    std::vector<size_t> indices(size);
    for (size_t i = 0; i < size; i++) {
        indices[i] = i;
    }
    std::mt19937 rng(42);
    std::shuffle(indices.begin(), indices.end(), rng);

    // Access the array using the shuffled indices for all iterations
    for (int iter = 0; iter < iterations; iter++) {
        for (size_t i = 0; i < size; i++) {
            sum += array[indices[i]];
        }
    }

    // Prevent compiler from optimizing away the computation
    volatile long result = sum;
    (void)result;
}

int main(int argc, char* argv[]) {
    if (argc < 4 || argc > 5) {
        std::cerr << "Usage: " << argv[0] << " <size> <pattern> <iterations> [stride]\n";
        std::cerr << "  size: array size in elements\n";
        std::cerr << "  pattern: sequential, strided, or random\n";
        std::cerr << "  iterations: number of times to run the access pattern\n";
        std::cerr << "  stride: (optional) stride size in elements for strided access (default: 16)\n";
        return 1;
    }

    size_t array_size = atoll(argv[1]);
    if (array_size == 0) {
        std::cerr << "Error: size must be a positive integer\n";
        return 1;
    }

    std::string pattern = argv[2];

    int iterations = atoi(argv[3]);
    if (iterations <= 0) {
        std::cerr << "Error: iterations must be a positive integer\n";
        return 1;
    }

    size_t stride = 16; // Default stride

    if (argc == 5) {
        stride = atoi(argv[4]);
        if (stride == 0) {
            std::cerr << "Error: stride must be a positive integer\n";
            return 1;
        }
    }

    // Allocate and initialize array
    long* array = new long[array_size];
    memset(array, 1, array_size * sizeof(long));

    // Run the chosen access pattern with specified iterations
    if (pattern == "sequential") {
        sequential_access(array, array_size, iterations);
    } else if (pattern == "strided") {
        strided_access(array, array_size, stride, iterations);
    } else if (pattern == "random") {
        random_access(array, array_size, iterations);
    } else {
        std::cerr << "Invalid pattern: " << pattern << "\n";
        delete[] array;
        return 1;
    }

    delete[] array;
    return 0;
}