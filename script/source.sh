#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p outputs
python3 - <<'PY'
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED
files = ['.gitignore','.codex/environments/environment.toml','README.md','Tests/benchmark_timer.py','LICENSE','remote.py','requirements.txt','App/Info.plist','App/Petrova.icns','script/icon.swift','Docs/Preview.png','Docs/Guide.md','Docs/Demo.mp4','Docs/Demo.gif','Docs/Icon.png']
for pattern in ('App/*.swift','Views/*.swift','Models/*.swift','Services/*.swift','Tests/*.swift','Tests/test_*.py','script/*.sh'):
    files.extend(str(p) for p in Path('.').glob(pattern))
with ZipFile('outputs/Petrova-Source.zip','w',ZIP_DEFLATED) as z:
    for path in sorted(files):
        z.write(path,'Petrova/'+path)
PY
