#!/bin/zsh
# Builds the app and puts release/MangoFrame.dmg together: open it, then drag MangoFrame to Applications.
set -eu
cd "${0:A:h}"
./build.sh
./image.sh build/MangoFrame.app
