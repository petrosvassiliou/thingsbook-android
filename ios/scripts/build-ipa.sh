#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IOS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$IOS_DIR/.." && pwd)"

VERSION="$(python3 -c 'import json; print(json.load(open("'"$REPO_ROOT"'/macos/PARITY_MANIFEST.json"))["macosVersion"])')"
BUILD_NUM="$(python3 -c 'import json; print(json.load(open("'"$REPO_ROOT"'/macos/PARITY_MANIFEST.json"))["macosBuildNumber"])')"

echo "📱 Preparing Thingsbook for iOS v${VERSION} (Build ${BUILD_NUM})..."
python3 "$IOS_DIR/scripts/generate-xcodeproj.py"

DERIVED_DATA="$IOS_DIR/.build-ios"
DIST_DIR="$IOS_DIR/dist"
rm -rf "$DERIVED_DATA" "$DIST_DIR"
mkdir -p "$DIST_DIR/Payload"

echo "🔨 Building Release Thingsbook.app for iPhone & iPad (arm64 iphoneos)..."
xcodebuild build \
  -project "$IOS_DIR/ThingsbookIOS.xcodeproj" \
  -scheme ThingsbookIOS \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$DERIVED_DATA" \
  MARKETING_VERSION="$VERSION" \
  CURRENT_PROJECT_VERSION="$BUILD_NUM" \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  AD_HOC_CODE_SIGNING_ALLOWED=YES

APP_PATH="$DERIVED_DATA/Build/Products/Release-iphoneos/Thingsbook.app"
if [ ! -d "$APP_PATH" ]; then
  echo "❌ Expected app bundle not found at $APP_PATH" >&2
  exit 1
fi

cp -R "$APP_PATH" "$DIST_DIR/Payload/Thingsbook.app"
# Ensure strings.json is present at root of Thingsbook.app as direct fallback
cp -f "$REPO_ROOT/macos/Resources/Localization/strings.json" "$DIST_DIR/Payload/Thingsbook.app/strings.json"

# Apply clean ad-hoc bundle signature so AltStore / SideStore / Sideloadly / Feather can re-sign cleanly
codesign --force --sign - --timestamp=none "$DIST_DIR/Payload/Thingsbook.app"

(
  cd "$DIST_DIR"
  ditto -c -k --sequesterRsrc --keepParent Payload "Thingsbook-iOS-v${VERSION}.ipa"
  cp -f "Thingsbook-iOS-v${VERSION}.ipa" "Thingsbook-iOS.ipa"
  rm -rf Payload
)

ls -lh "$DIST_DIR"/*.ipa
echo "✅ Packaged Thingsbook-iOS-v${VERSION}.ipa & Thingsbook-iOS.ipa"
