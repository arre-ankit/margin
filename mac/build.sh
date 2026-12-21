#!/bin/bash
# Builds two separate apps in mac/build:
#   Margin.app        the real one, connected to the online library
#   Margin Local.app  for development, connected to `npm run dev` on this Mac
# Build just one with: ./build.sh prod   or   ./build.sh local
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --product MarginCapture
bin="$(swift build -c release --show-bin-path)/MarginCapture"
# macOS ties permissions to the signature. A real certificate keeps them across rebuilds; "-" doesn't.
id=$(security find-identity -v -p codesigning | awk 'NR==1 && /\)/ {print $2}')
[ -n "$id" ] || echo "No signing certificate found: you'll need to grant permissions again after each build."

bundle() { # name, identifier, server, icon
	local app="build/$1.app"
	rm -rf "$app"
	mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
	cp "$4" "$app/Contents/Resources/Icon.icns"
	cp "$bin" "$app/Contents/MacOS/$1"
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>CFBundleIdentifier</key><string>$2</string>
	<key>CFBundleName</key><string>$1</string>
	<key>CFBundleExecutable</key><string>$1</string>
	<key>CFBundleIconFile</key><string>Icon</string>
	<key>MarginServer</key><string>$3</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>2.0</string>
	<key>CFBundleVersion</key><string>2</string>
	<key>LSMinimumSystemVersion</key><string>14.0</string>
	<key>NSHighResolutionCapable</key><true/>
	<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
	<key>NSServices</key><array><dict>
		<key>NSMenuItem</key><dict><key>default</key><string>Save to $1</string></dict>
		<key>NSMessage</key><string>saveToMargin</string>
		<key>NSPortName</key><string>$1</string>
		<key>NSSendTypes</key><array><string>public.utf8-plain-text</string><string>public.html</string></array>
	</dict></array>
</dict></plist>
P
	codesign --force --options runtime -s "${id:--}" "$app"
	echo "Built mac/$app"
}

which="${1:-both}"
[ "$which" = local ] || bundle "Margin" app.margin.capture https://interview-prep.ankit992827.workers.dev Icon.icns
[ "$which" = prod ] || bundle "Margin Local" app.margin.capture.local http://localhost:5173 IconLocal.icns
