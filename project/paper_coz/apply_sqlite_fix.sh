#!/usr/bin/env bash
# Stub for the SQLite indirect->direct call fix described in the Coz paper.
#
# Until a researcher on EdLab finalizes the call-site replacements per
# patches/PATCH_FINALIZATION_NOTES.txt, this script emits ONLY the notes file.
# It deliberately does NOT generate a code patch: an automatic injection is
# fragile across SQLite releases (it can land mid-comment-block and corrupt
# sqlite3.c, as happened on the first EdLab run). A real patch must come from
# a deliberate manual edit + diff.
#
# Effect of stub mode:
#   - paper_coz/patches/ contains only PATCH_FINALIZATION_NOTES.txt.
#   - build_sqlite_case_study.sh's patch loop has nothing to apply.
#   - The "after" SQLite build is byte-identical to "before".
#   - The before/after measurement reports ~0% speedup (honest signal).
#   - verify_edlab_outputs.py reports PRELIMINARY_NEEDS_RERUN.
#
# Build/setup only; produces no timing data. May run anywhere.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

PATCH_DIR="$SCRIPT_DIR/patches"
PATCH_FILE="$PATCH_DIR/sqlite_indirect_to_direct.patch"
NOTES_FILE="$PATCH_DIR/PATCH_FINALIZATION_NOTES.txt"
LOG="$ROOT/data/coz/sqlite_fix_log.txt"

mkdir -p "$PATCH_DIR" "$ROOT/data/coz"

{
    printf '=== apply_sqlite_fix.sh (stub mode) ===\n'
    printf 'started_at=%s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z' 2>/dev/null || date)"
    printf 'patch_dir=%s\n' "$PATCH_DIR"
} > "$LOG"

# If a previous (possibly broken) auto-generated patch is present, remove it.
# A finalized patch is the researcher's responsibility to commit; this script
# never creates one.
if [ -f "$PATCH_FILE" ]; then
    if grep -q 'COZ_DIRECT_CALLS_STUB_PRESENT' "$PATCH_FILE" 2>/dev/null; then
        printf 'removing previous auto-generated stub patch (it corrupts sqlite3.c)\n' | tee -a "$LOG"
        rm -f "$PATCH_FILE"
    else
        printf 'leaving existing patch in place: %s\n' "$PATCH_FILE" | tee -a "$LOG"
    fi
fi

cat >"$NOTES_FILE" <<'EOF'
COZ paper SQLite fix - finalization notes
=========================================

By default, paper_coz/patches/ contains only this notes file. Until a
finalized indirect->direct patch is committed here, the SQLite "after" build
is byte-identical to the SQLite "before" build, the measured before/after
speedup is ~0%, and verify_edlab_outputs.py reports PRELIMINARY_NEEDS_RERUN.
This is the honest signal: we do not fabricate a speedup.

To finalize on EdLab:

  1. cd third_party/src/sqlite/after
     (this tree is recreated on every build_sqlite_case_study.sh run; edit
     it AFTER that script has populated it but BEFORE the "after" build)

  2. Locate the three indirect-call sites Coz pointed at in the paper:
       grep -n 'sqlite3GlobalConfig\.pcache2\.xFetch'  sqlite3.c
       grep -n 'sqlite3GlobalConfig\.m\.xSize'         sqlite3.c
       grep -n 'sqlite3GlobalConfig\.mutex\.xLeave'    sqlite3.c
     The exact line numbers depend on the SQLite release.

  3. At each site that lies on the hot INSERT path, replace the indirect
     call with a direct call to the default concrete implementation:
       sqlite3GlobalConfig.pcache2.xFetch(p, sz, c)  -> pcache1Fetch(p, sz, c)
       sqlite3GlobalConfig.m.xSize(p)                -> sqlite3MemSize(p)
       sqlite3GlobalConfig.mutex.xLeave(m)           -> pthreadMutexLeave(m)
     Wrap each replacement in #ifdef COZ_DIRECT_CALLS / #else (original) /
     #endif so the patch can be toggled at build time.

  4. Generate a patch from the after tree against the before tree:
       cd third_party/src/sqlite
       diff -uN before/sqlite3.c after/sqlite3.c \
           > <repo>/paper_coz/patches/sqlite_indirect_to_direct.patch
     Inspect the patch by hand. The hunks must NOT land inside the
     leading multi-line comment block of sqlite3.c.

  5. Commit the patch and re-run on EdLab:
       ./paper_coz/build_sqlite_case_study.sh
       ./paper_coz/run_sqlite_before_after_edlab.sh
       python3 paper_coz/analyze_coz_sqlite.py
       python3 paper_coz/verify_edlab_outputs.py

Why this script does not auto-generate the patch:

  - SQLite call-expression syntax varies across releases. Auto-rewriting
    them is fragile.
  - We previously attempted an injection-based stub that landed inside
    sqlite3.c's leading comment block on EdLab and broke the build.
  - A patch we cannot mechanically verify must come from a deliberate
    manual edit. A stub + clear notes is honest.

Reference:
  Curtsinger and Berger, "Coz: Finding Code that Counts with Causal
  Profiling," SOSP 2015. The paper identifies the same three call sites.
EOF

{
    printf '\n=== fix summary ===\n'
    printf 'patch_file=%s\n' "$PATCH_FILE"
    printf 'patch_present=%s\n' "$( [ -f "$PATCH_FILE" ] && echo yes || echo no )"
    printf 'notes_file=%s\n' "$NOTES_FILE"
} | tee -a "$LOG"

if [ -f "$PATCH_FILE" ]; then
    printf 'PATCH_FOUND_LEAVING_AS_IS: %s\n' "$PATCH_FILE"
else
    printf 'PATCH_NOT_GENERATED (stub mode); see %s\n' "$NOTES_FILE"
fi
exit 0
