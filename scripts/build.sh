#!/bin/bash
# Builds and signs build/Space Glide.app.
#
#   scripts/build.sh            release build
#   CONFIG=debug scripts/build.sh
#   SIGN_IDENTITY="..." scripts/build.sh
#
# Signing: uses SIGN_IDENTITY if set, otherwise "Space Glide Local Signing"
# if scripts/make-signing-cert.sh has created it, otherwise ad-hoc. Ad-hoc
# signatures change every build, so macOS asks for Accessibility again.
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="Space Glide"
LOCAL_IDENTITY="Space Glide Local Signing"
CONFIG="${CONFIG:-release}"
SCRATCH=".build.nosync"   # .nosync keeps iCloud from syncing build products
VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"

xcrun swift build -c "$CONFIG" --product SpaceGlide --scratch-path "$SCRATCH"
BIN="$(xcrun swift build -c "$CONFIG" --scratch-path "$SCRATCH" --show-bin-path)/SpaceGlide"

# Assemble and sign outside the project folder: iCloud adds extended
# attributes that codesign rejects.
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT
APP="$STAGE_DIR/$APP_NAME.app"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/SpaceGlide"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"
plutil -lint -s "$APP/Contents/Info.plist"

IDENTITY="${SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]] && security find-identity -v -p codesigning | grep -q "\"$LOCAL_IDENTITY\""; then
    IDENTITY="$LOCAL_IDENTITY"
fi
if [[ -z "$IDENTITY" ]]; then
    echo "warning: signing ad-hoc; run scripts/make-signing-cert.sh once to keep permissions across builds" >&2
    IDENTITY="-"
fi
codesign --force --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"

mkdir -p build
rm -rf "build/$APP_NAME.app"
ditto "$APP" "build/$APP_NAME.app"
echo "Built build/$APP_NAME.app $VERSION ($BUILD), signed with: $IDENTITY"
