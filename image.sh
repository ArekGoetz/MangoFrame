#!/bin/zsh
# image.sh APP [FOLDER]: makes FOLDER/MangoFrame.dmg out of a finished app (release/ if no folder is named), looks into it once,
# and puts the notes for GitHub and a checksum beside it.
set -eu
cd "${0:A:h}"
app="${1:A}"; out="${2:-release}"
codesign --verify --strict "$app"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
mkdir -p "$out"
work=$(mktemp -d); mnt="$work/mnt"
trap 'hdiutil detach -quiet "$mnt" 2>/dev/null || true; rm -rf "$work"' EXIT
mkdir -p "$work/stage" "$mnt"
ditto "$app" "$work/stage/MangoFrame.app"
xattr -cr "$work/stage/MangoFrame.app"
ln -s /Applications "$work/stage/Applications"
hdiutil create -quiet -volname "MangoFrame $version" -srcfolder "$work/stage" -fs HFS+ -format UDZO -ov "$work/MangoFrame.dmg"
hdiutil verify -quiet "$work/MangoFrame.dmg"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mnt" "$work/MangoFrame.dmg"
codesign --verify --strict "$mnt/MangoFrame.app"
[[ -L "$mnt/Applications" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$mnt/MangoFrame.app/Contents/Info.plist")" == "$version" ]]
helper=without; [[ -x "$mnt/MangoFrame.app/Contents/MacOS/ffmpeg" ]] && helper=with
kind=$(lipo -archs "$mnt/MangoFrame.app/Contents/MacOS/MangoFrame")
hdiutil detach -quiet "$mnt"
mv "$work/MangoFrame.dmg" "$out/MangoFrame.dmg"
[[ -f RELEASE.md ]] && cp RELEASE.md "$out/RELEASE.md"
(cd "$out"; shasum -a 256 MangoFrame.dmg > SHA256.txt)
echo "IMAGE OK MangoFrame $version, $kind, $helper ffmpeg, $(stat -f %z "$out/MangoFrame.dmg") bytes: $out/MangoFrame.dmg"
