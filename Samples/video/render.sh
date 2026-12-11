#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
build=.build/release
work=.build/video
mkdir -p "$work" docs/media
python3 Samples/video/fixtures.py "$work" --audio
"$build/ore" notch-preview "$work/notch"
swiftc -O -I "$build/Modules" Samples/video/Launch.swift \
  "$build"/ORE{Agent,Scene,Render,Cursor}.build/*.swift.o -o "$build/ore-launch-compose"
"$build/ore-launch-compose" "$work" "$@"
