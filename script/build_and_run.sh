#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p work outputs
app="$PWD/outputs/Petrova.app"
helper=work/dist/PetrovaRemote
if [[ ! -x "$helper/PetrovaRemote" || remote.py -nt "$helper/PetrovaRemote" || requirements.txt -nt "$helper/PetrovaRemote" ]]; then ./script/helper.sh; fi
stage=$(mktemp -d "$PWD/work/build.XXXXXXXX")
bundle="$stage/Petrova.app"
mkdir -p "$bundle/Contents/"{MacOS,Resources}
ditto "$helper" "$bundle/Contents/Resources/PetrovaRemote"
cp App/Info.plist "$bundle/Contents/"
cp App/Petrova.icns "$bundle/Contents/Resources/"
swiftc -parse-as-library App/*.swift Models/*.swift Views/*.swift Services/*.swift -o "$bundle/Contents/MacOS/Petrova"
codesign -s - --force "$bundle"
codesign --verify "$bundle"
pkill -f "^$app/Contents/MacOS/Petrova$" || true
if [ -d "$app" ]; then mv "$app" "$stage/previous.app"; fi
mv "$bundle" "$app"
open -n "$app"
if [[ ${1:-} == --verify ]]; then sleep 2; pgrep -x Petrova; fi
