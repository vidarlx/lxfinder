#!/bin/sh
# Builds lxplore.app next to this script. Needs only Apple's command line tools.
set -e
cd "$(dirname "$0")"
A=lxplore.app/Contents
rm -rf lxplore.app   # a fresh bundle, so macOS doesn't keep showing an old icon
mkdir -p $A/MacOS $A/Resources
cp Icon/AppIcon.icns $A/Resources/
swiftc -swift-version 5 -O Sources/*.swift -o $A/MacOS/lxplore
cat > $A/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>lxplore</string>
<key>CFBundleExecutable</key><string>lxplore</string>
<key>CFBundleIdentifier</key><string>local.lxplore</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M%S)</string>
<key>CFBundleShortVersionString</key><string>0.2</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
codesign --force --sign - lxplore.app 2>/dev/null
echo "Built lxplore.app"
