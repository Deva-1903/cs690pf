#pragma once

#include <cstddef>

template <class T>
class SquareMatrix {
private:
    std::size_t n;
    T* data;

public:
    SquareMatrix() : n(0), data(nullptr) {}

    SquareMatrix(std::size_t n)
        : n(n), data(new T[n * n]()) {}

    ~SquareMatrix() { delete[] data; }

    SquareMatrix(const SquareMatrix&) = delete;
    SquareMatrix& operator=(const SquareMatrix&) = delete;

    SquareMatrix(SquareMatrix&& other) noexcept : n(other.n), data(other.data) {
        other.n = 0;
        other.data = nullptr;
    }

    SquareMatrix& operator=(SquareMatrix&& other) noexcept {
        if (this != &other) {
            delete[] data;
            n = other.n;
            data = other.data;
            other.n = 0;
            other.data = nullptr;
        }
        return *this;
    }

    T& operator()(std::size_t r, std::size_t c) {
        return data[r * n + c];
    }

    const T& operator()(std::size_t r, std::size_t c) const {
        return data[r * n + c];
    }

    std::size_t size() const {
        return n;
    }

    T* get_data() { return data; }
    const T* get_data() const { return data; }
};
