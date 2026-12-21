#!/bin/zsh
set -eu
cd "${0:A:h}"
report=build/preview-check.txt
out=$(mktemp -t LecturePanel)
open -g -n -W --stdout "$out" "$PWD/build/MangoFrame.app" --args --isolated --check-panel
python3 - "$out" <<'PY'
from pathlib import Path
import base64,sys
for line in Path(sys.argv[1]).read_text().splitlines():
    if line.startswith('PANELPNG'):
        tag,b=line.split()
        width=tag[8:]
        assert width.removesuffix("-cap").isdigit()
        Path(f'build/synthetic-panel-{width}.png').write_bytes(base64.b64decode(b))
PY
grep -v '^PANELPNG' "$out" > "$report"
rm -f "$out"
cat "$report"
grep -q '^PANEL RESULT 0 failures' "$report"
