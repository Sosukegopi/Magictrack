#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

SCRATCH="${MAGICTRACK_SCRATCH:-.build.nosync/test}"
COVERAGE=0
RUNNER_ARGS=()

for arg in "$@"; do
    if [[ "$arg" == "--coverage" ]]; then
        COVERAGE=1
    else
        RUNNER_ARGS+=("$arg")
    fi
done

mkdir -p /tmp/magictrack-module-cache /tmp/magictrack-tmp
export TMPDIR=/tmp/magictrack-tmp
export CLANG_MODULE_CACHE_PATH=/tmp/magictrack-module-cache
export SWIFTPM_MODULECACHE_OVERRIDE=/tmp/magictrack-module-cache

BUILD_FLAGS=(--scratch-path "$SCRATCH" --disable-sandbox --product MagicTrackTestRunner)
if [[ "$COVERAGE" -eq 1 ]]; then
    BUILD_FLAGS+=(--enable-code-coverage)
fi

swift build "${BUILD_FLAGS[@]}"

BIN_PATH="$(swift build "${BUILD_FLAGS[@]}" --show-bin-path)"
RUNNER="$BIN_PATH/MagicTrackTestRunner"

if [[ "$COVERAGE" -eq 1 ]]; then
    PROFRAW="$SCRATCH/default.profraw"
    PROFDATA="$SCRATCH/default.profdata"
    rm -f "$PROFRAW" "$PROFDATA"
    LLVM_PROFILE_FILE="$PROFRAW" "$RUNNER" ${RUNNER_ARGS[@]+"${RUNNER_ARGS[@]}"}
    xcrun llvm-profdata merge -sparse "$PROFRAW" -o "$PROFDATA"
    xcrun llvm-cov report "$RUNNER" -instr-profile="$PROFDATA" \
        --ignore-filename-regex='Tests/|\.build\.nosync/'
else
    "$RUNNER" ${RUNNER_ARGS[@]+"${RUNNER_ARGS[@]}"}
fi
