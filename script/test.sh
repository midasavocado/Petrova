#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
swiftc Models/*.swift Tests/Timing.swift -o work/timing-tests
work/timing-tests
work/env/bin/python -B -m unittest discover -s Tests
swiftc -parse-as-library Models/*.swift Services/*.swift Views/*.swift Tests/Library.swift -o work/library-tests
work/library-tests
swiftc -parse-as-library Models/*.swift Services/*.swift Views/*.swift Tests/Window.swift -o work/window-tests
work/window-tests
