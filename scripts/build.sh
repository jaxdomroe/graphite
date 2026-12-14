#!/usr/bin/env bash
# Configures, builds and tests Graphite.
#   scripts/build.sh            debug build in build/
#   scripts/build.sh release    optimized build in build-release/
set -euo pipefail
cd "$(dirname "$0")/.."

config=Debug
dir=build
if [[ "${1:-}" == "release" ]]; then
    config=Release
    dir=build-release
fi

if [[ ! -d agent-bridge/node_modules ]]; then
    echo "Installing agent runtime packages..."
    (cd agent-bridge && npm ci --no-audit --no-fund)
fi

cmake -S . -B "$dir" -G Ninja -DCMAKE_BUILD_TYPE="$config"
cmake --build "$dir"
(cd "$dir" && ctest --output-on-failure)
echo "Built $dir/src/app/Graphite.app"
