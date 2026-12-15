#!/bin/bash
# Builds the app and packs it into build/Space-Glide-<version>.dmg, with an
# Applications shortcut so people can drag it in. Prints the SHA-256 that the
# Homebrew cask needs.
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="Space Glide"
VERSION="$(tr -d '[:space:]' < VERSION)"
DMG="build/Space-Glide-$VERSION.dmg"

scripts/build.sh

# Stage outside the project folder: iCloud adds extended attributes.
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
STAGE_DIR="$WORK_DIR/stage"
mkdir "$STAGE_DIR"
ditto --norsrc --noextattr "build/$APP_NAME.app" "$STAGE_DIR/$APP_NAME.app"
xattr -cr "$STAGE_DIR/$APP_NAME.app"
codesign --verify --strict "$STAGE_DIR/$APP_NAME.app"
ln -s /Applications "$STAGE_DIR/Applications"

rm -f "$DMG"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE_DIR" -fs HFS+ \
    -format UDZO -ov "$WORK_DIR/out.dmg" >/dev/null 2>&1
ditto --norsrc --noextattr "$WORK_DIR/out.dmg" "$DMG"

echo "Built $DMG"
shasum -a 256 "$DMG"
