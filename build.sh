#!/bin/sh
# Build Ds4Menu.app into ./build. Needs only Apple's command line tools.
set -eu
cd "$(dirname "$0")"

APP=build/Ds4Menu.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/"
cp AppIcon.icns "$APP/Contents/Resources/"
swiftc -O -o "$APP/Contents/MacOS/Ds4Menu" src/*.swift
codesign --force --sign - "$APP"
echo "Built $(pwd)/$APP"
