#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/module-cache"
# XCTest ships with Xcode, not the Command Line Tools. Use an installed Xcode
# for this run only; the system-wide xcode-select setting is left alone.
if [[ -z "${DEVELOPER_DIR:-}" && "$(xcode-select -p 2>/dev/null)" == */CommandLineTools && -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
mkdir -p evidence .test-data/unit
swift test --disable-sandbox --build-system native --cache-path .build/cache --config-path .build/config --security-path .build/security --scratch-path .build "$@" 2>&1 | tee "${MODELSHELF_TEST_LOG:-evidence/unit-tests.log}"
