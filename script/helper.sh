#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
if [ ! -x work/env/bin/python ]; then uv venv work/env --python 3.13; fi
uv pip install --python work/env/bin/python -r requirements.txt
work/env/bin/pyinstaller --clean --noconfirm --onedir --collect-all pyatv --name PetrovaRemote --distpath work/dist --workpath work/build --specpath work remote.py >work/helper.log 2>&1 || { tail -30 work/helper.log; exit 1; }
