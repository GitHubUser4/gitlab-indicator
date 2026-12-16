#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

bash Scripts/build-app.sh

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" GitLabIndicator.app/Contents/Info.plist)
DMG="GitLabIndicator-${VERSION}-macOS.dmg"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

cp -R GitLabIndicator.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
hdiutil create -volname "GitLab Indicator" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
echo "Built $DMG"
