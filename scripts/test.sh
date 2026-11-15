#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/module-cache"
mkdir -p evidence .test-data/unit
swift test --disable-sandbox --build-system native --cache-path .build/cache --config-path .build/config --security-path .build/security --scratch-path .build "$@" 2>&1 | tee "${MODELSHELF_TEST_LOG:-evidence/unit-tests.log}"
