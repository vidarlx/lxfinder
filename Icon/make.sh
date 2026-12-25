#!/bin/sh
# Redraws Icon/AppIcon.icns.
set -e
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; mkdir "$T/AppIcon.iconset"
swiftc -swift-version 5 -parse-as-library $(ls Sources/*.swift | grep -v main.swift) Icon/make.swift -o "$T/make"
"$T/make" "$T/AppIcon.iconset"
iconutil -c icns "$T/AppIcon.iconset" -o Icon/AppIcon.icns
