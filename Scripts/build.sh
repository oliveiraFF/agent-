#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/build/个人控制台.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources/Web" build/Console.iconset
rm -rf "$contents/Resources/Web"
if [[ ! -f build/Console.icns || Scripts/icon.swift -nt build/Console.icns ]]; then
  swift Scripts/icon.swift build/Console.iconset
  iconutil -c icns build/Console.iconset -o build/Console.icns
fi
cp Info.plist "$contents/"
cp build/Console.icns "$contents/Resources/"
mkdir -p "$contents/Resources/Web"
cp Web/* "$contents/Resources/Web/"
cp Scripts/console-cli "$contents/Resources/console-cli"
swiftc -swift-version 5 -target arm64-apple-macos14.0 -framework Cocoa -framework WebKit Sources/*.swift -o "$contents/MacOS/Console"
codesign --force --sign - --identifier org.agentconsole.desktop "$app"
codesign --verify --deep --strict "$app"
printf '%s\n' "$app"
