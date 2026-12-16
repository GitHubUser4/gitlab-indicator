#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Universal binary: build both architectures and merge with lipo.
# (`swift build --arch arm64 --arch x86_64` needs full Xcode's
# xcbuild; explicit triples work with CommandLineTools alone.)
swift build -c release --triple arm64-apple-macosx13.0
swift build -c release --triple x86_64-apple-macosx13.0

APP="GitLabIndicator.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
lipo -create \
    ".build/arm64-apple-macosx/release/GitLabIndicator" \
    ".build/x86_64-apple-macosx/release/GitLabIndicator" \
    -output "$APP/Contents/MacOS/GitLabIndicator"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>GitLabIndicator</string>
    <key>CFBundleDisplayName</key>
    <string>GitLab Indicator</string>
    <key>CFBundleIdentifier</key>
    <string>com.sergey.gitlabindicator</string>
    <key>CFBundleVersion</key>
    <string>0.5.3</string>
    <key>CFBundleShortVersionString</key>
    <string>0.5.3</string>
    <key>CFBundleExecutable</key>
    <string>GitLabIndicator</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP"
echo "Built $APP"
