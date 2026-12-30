#!/bin/zsh
set -eu
cd "${0:A:h}"
app="$PWD/build/MangoFrame.app"
mkdir -p "$app/Contents/MacOS"
mkdir -p build/MangoFrame.iconset "$app/Contents/Resources"
# The icon uses the same drawing as the app.
cat Logo.swift icon.swift.in > build/icon.swift
xcrun swift build/icon.swift
iconutil -c icns build/MangoFrame.iconset -o "$app/Contents/Resources/MangoFrame.icns"
cp Info.plist "$app/Contents/Info.plist"
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -O -whole-module-optimization *.swift -o "$app/Contents/MacOS/MangoFrame"
chain=()
if [[ -n "${SIGN_KEYCHAIN:-}" ]]; then chain=(--keychain "$SIGN_KEYCHAIN"); fi
# ffmpeg makes the small copies for uploading (see tools/README.md). Without it the app works, but makes none.
rm -f "$app/Contents/MacOS/ffmpeg"
if [[ -f tools/ffmpeg ]]; then
  cp tools/ffmpeg "$app/Contents/MacOS/ffmpeg"; chmod 755 "$app/Contents/MacOS/ffmpeg"
  codesign --force --sign "${SIGN_IDENTITY:--}" "${chain[@]}" --identifier local.arekgoetz.MangoFrame.ffmpeg "$app/Contents/MacOS/ffmpeg"
fi
cp tools/README.md "$app/Contents/Resources/About ffmpeg.txt"
codesign --force --sign "${SIGN_IDENTITY:--}" "${chain[@]}" --identifier local.arekgoetz.MangoFrame "$app"
codesign --verify --strict "$app"
echo "$app"
