#!/bin/sh
# Runs the file-operation and window tests. Uses temp folders only.
set -e
cd "$(dirname "$0")"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
swiftc -swift-version 5 -parse-as-library Sources/FileOps.swift Tests/ops.swift -o "$T/ops"
swiftc -swift-version 5 -parse-as-library $(ls Sources/*.swift | grep -v main.swift) Tests/ui.swift -o "$T/ui"
"$T/ops"
"$T/ui"
