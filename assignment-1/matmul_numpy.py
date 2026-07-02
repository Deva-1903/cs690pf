# ============================================================================
# PART 2: NUMPY IMPLEMENTATION
# ============================================================================

import argparse
import sys
from pathlib import Path


def _import_real_numpy():
    script_dir = Path(__file__).resolve().parent
    original_path = sys.path[:]

    try:
        sys.path = [
            entry for entry in sys.path
            if Path(entry or ".").resolve() != script_dir
        ]
        import numpy as real_numpy
    finally:
        sys.path = original_path

    sys.modules["numpy"] = real_numpy
    return real_numpy


np = _import_real_numpy()


def matmul_numpy(n, i):
    """
    TODO: Generate two random matrices of size NxN and implement matrix multiplication using NumPy here
    """
    rng = np.random.default_rng(0x5EED)
    a = rng.random((n, n), dtype=np.float64)
    b = rng.random((n, n), dtype=np.float64)
    c = None

    for _ in range(i):
        c = a @ b

    return c

def main():
    parser = argparse.ArgumentParser(description='Generate and multiply matrices using NumPy')
    parser.add_argument('N', type=int, help='Size of the matrices (N x N)')
    parser.add_argument('I', type=int, help='Number of times to multiply the matrices')

    args = parser.parse_args()

    matmul_numpy(args.N, args.I)

if __name__ == "__main__":
    main()
