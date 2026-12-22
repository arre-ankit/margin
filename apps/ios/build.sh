#!/bin/bash
# Makes the Xcode project and builds for the simulator. Debug is Margin Local, Release is the real one.
set -euo pipefail
cd "$(dirname "$0")"
xcodegen --quiet
xcodebuild -project Margin.xcodeproj -scheme Margin -configuration "${1:-Debug}" -destination 'generic/platform=iOS Simulator' \
	-derivedDataPath build ARCHS=arm64 build -quiet 2>&1 | grep -E "error:|\.swift.*warning:" | sort -u || true
app="build/Build/Products/${1:-Debug}-iphonesimulator/Margin.app"
[ -d "$app" ] && echo "Built apps/ios/$app"
