#!/bin/bash
# Unit tests for the pure logic in Sources/Core.swift.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
swiftc -swift-version 5 Sources/Core.swift Tests/main.swift -o build/unit-tests
./build/unit-tests
