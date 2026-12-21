#!/bin/zsh
# Builds build/MangoFrame.dmg: open it, then drag MangoFrame to Applications.
set -eu
cd "${0:A:h}"
./build.sh
stage=$(mktemp -d)
ditto build/MangoFrame.app "$stage/MangoFrame.app"
ln -s /Applications "$stage/Applications"
rm -f build/MangoFrame.dmg
hdiutil create -volname MangoFrame -srcfolder "$stage" -fs HFS+ -format UDZO -ov build/MangoFrame.dmg
rm -rf "$stage"
hdiutil verify build/MangoFrame.dmg
echo "$PWD/build/MangoFrame.dmg"
