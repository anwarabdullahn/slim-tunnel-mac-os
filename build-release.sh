#!/bin/bash
set -e

EXECUTABLE="SlimMenuBarApp"
BUNDLE="Slim Tunnel.app"
OUTPUT="release"

echo "→ Building release binary..."
swift build -c release

echo "→ Packaging app bundle..."
rm -rf "$OUTPUT/$BUNDLE"
mkdir -p "$OUTPUT/$BUNDLE/Contents/MacOS"
mkdir -p "$OUTPUT/$BUNDLE/Contents/Resources"

cp ".build/release/$EXECUTABLE" "$OUTPUT/$BUNDLE/Contents/MacOS/$EXECUTABLE"
cp "Info.plist" "$OUTPUT/$BUNDLE/Contents/Info.plist"

echo ""
echo "✓ Built: $OUTPUT/$BUNDLE"
echo ""
echo "To install: drag '$BUNDLE' from the '$OUTPUT' folder into /Applications"
echo "First launch: right-click → Open to bypass Gatekeeper (unsigned build)"
