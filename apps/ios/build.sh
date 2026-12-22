#!/bin/bash
# Makes the Xcode project and builds for the simulator. Debug is Margin Local, Release is the real one.
set -euo pipefail
cd "$(dirname "$0")"
xcodegen --quiet
mkdir -p build
xcodebuild -project Margin.xcodeproj -scheme Margin -configuration "${1:-Debug}" -destination 'generic/platform=iOS Simulator' \
	-derivedDataPath build ARCHS=arm64 build -quiet >build/simulator.log 2>&1 || { grep "error:" build/simulator.log | sort -u || tail -20 build/simulator.log; exit 1; }
grep -E "\.swift.*warning:" build/simulator.log | sort -u || true
app="build/Build/Products/${1:-Debug}-iphonesimulator/Margin.app"
echo "Built apps/ios/$app"
