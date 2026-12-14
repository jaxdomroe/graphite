#!/usr/bin/env bash
# Builds a release app with the agent runtime inside it and zips it to dist/.
# The app is signed ad hoc; sign with a Developer ID for distribution.
set -euo pipefail
cd "$(dirname "$0")/.."

scripts/build.sh release
app=build-release/src/app/Graphite.app
resources="$app/Contents/Resources/agent-bridge"

echo "Bundling the agent runtime..."
rm -rf "$resources"
mkdir -p "$resources"
cp agent-bridge/package.json agent-bridge/package-lock.json agent-bridge/bridge.mjs "$resources/"
cp -R agent-bridge/src "$resources/src"
# The packages installed for development are the ones that ship.
cp -R agent-bridge/node_modules "$resources/node_modules"

cp LICENSE "$app/Contents/Resources/LICENSE"

codesign --force --deep --sign - "$app"

version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$app/Contents/Info.plist")
mkdir -p dist
ditto -c -k --keepParent "$app" "dist/Graphite-$version.zip"
echo "Wrote dist/Graphite-$version.zip"
