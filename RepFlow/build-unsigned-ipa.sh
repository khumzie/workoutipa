#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
DERIVED="$ROOT/build/DerivedData"
APP="$DERIVED/Build/Products/Release-iphoneos/RepFlow.app"
PAYLOAD="$ROOT/build/Payload"
IPA="$ROOT/build/RepFlow-unsigned.ipa"

xcodebuild -project "$ROOT/RepFlow.xcodeproj" -scheme RepFlow -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' build

test -d "$APP" || { echo "Device app bundle not found: $APP" >&2; exit 1; }
rm -rf "$PAYLOAD"
mkdir -p "$PAYLOAD"
ditto "$APP" "$PAYLOAD/RepFlow.app"
ditto -c -k --sequesterRsrc --keepParent "$PAYLOAD" "$IPA"
echo "Created $IPA"
echo "This is an unsigned device IPA. It has not been installed or tested in LiveContainer."
