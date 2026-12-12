#!/bin/sh
# Build "XMB Wallpaper.app" into ./build and install it to ~/Applications.
set -e
cd "$(dirname "$0")"
app="build/XMB Wallpaper.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc -O -swift-version 5 -target arm64-apple-macos13.0 main.swift -o "$app/Contents/MacOS/XMBWallpaper"
cp Info.plist "$app/Contents/"
cp Resources/* "$app/Contents/Resources/"
codesign --force --sign - "$app"
if [ "$1" = "--install" ]; then
	pkill -x XMBWallpaper 2>/dev/null || true
	rm -rf "$HOME/Applications/XMB Wallpaper.app"
	cp -R "$app" "$HOME/Applications/"
	echo "Installed to ~/Applications/XMB Wallpaper.app"
fi
