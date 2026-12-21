#!/bin/zsh
set -eu
cd "${0:A:h}"
app="$PWD/build/MangoFrame.app"
mkdir -p "$app/Contents/MacOS"
mkdir -p build/MangoFrame.iconset "$app/Contents/Resources"
cp icon.swift.in build/icon.swift
xcrun swift build/icon.swift
iconutil -c icns build/MangoFrame.iconset -o "$app/Contents/Resources/MangoFrame.icns"
cp Info.plist "$app/Contents/Info.plist"
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -O -whole-module-optimization *.swift -o "$app/Contents/MacOS/MangoFrame"
codesign --force --sign "${SIGN_IDENTITY:--}" --identifier local.arekgoetz.MangoFrame "$app"
codesign --verify --strict "$app"
echo "$app"
