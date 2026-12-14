#!/usr/bin/env bash
# Builds the debug app and opens it.
set -euo pipefail
cd "$(dirname "$0")/.."
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Debug >/dev/null
cmake --build build
open build/src/app/Graphite.app
