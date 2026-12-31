#!/bin/bash
set -e
mkdir -p build
swiftc -O -o build/touch-core-tests Sources/TouchCore.swift Sources/EdgeCore.swift Sources/EdgeLayout.swift Tests/main.swift
./build/touch-core-tests
