#!/bin/zsh
set -eu
cd "${0:A:h}"
if [[ ! -x build/MangoFrame.app/Contents/MacOS/MangoFrame ]]; then ./build.sh; fi
report=build/verification.txt
out=$(mktemp -t LectureTest)
open -g -n -W --stdout "$out" "$PWD/build/MangoFrame.app" --args --isolated --verify
mv "$out" "$report"
cat "$report"
grep -q '^RESULT .* 0 failures$' "$report"
