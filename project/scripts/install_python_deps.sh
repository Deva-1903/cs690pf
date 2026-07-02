#!/usr/bin/env bash
# One-time, no-sudo install of the Python packages the analyzers need.
# Safe to run repeatedly. Uses pip3 --user so nothing touches system dirs.
set -euo pipefail

PKGS="pandas matplotlib numpy"

if ! command -v python3 >/dev/null 2>&1; then
    printf 'python3 not found in PATH\n' >&2
    exit 1
fi

if ! command -v pip3 >/dev/null 2>&1 && ! python3 -m pip --version >/dev/null 2>&1; then
    printf 'pip is not available; cannot install Python packages.\n' >&2
    exit 1
fi

PIP_CMD=(python3 -m pip)
if command -v pip3 >/dev/null 2>&1; then
    PIP_CMD=(pip3)
fi

printf 'Installing %s for the current user (--user)...\n' "$PKGS"
"${PIP_CMD[@]}" install --user --upgrade $PKGS
printf '\nDone. Verifying imports:\n'
python3 - <<'PY'
import importlib, sys
for mod in ("pandas", "matplotlib", "numpy"):
    try:
        m = importlib.import_module(mod)
        print(f"  ok: {mod} {getattr(m, '__version__', '?')}")
    except Exception as e:
        print(f"  FAIL: {mod}: {e}")
        sys.exit(1)
PY
