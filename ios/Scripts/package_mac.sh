#!/bin/bash
# Validates the built Silver for Mac app and zips it as Silver-Mac-<version>-build<build>[-<tag>].zip.
# Usage: package_mac.sh <path/to/Silver.app> <output directory> [tag, e.g. the short commit]
# Writes the file name (without .zip) to <output directory>/mac-name.txt.
set -euo pipefail
APP="$1"; OUT="$2"; TAG="${3:-}"
fail() { echo "::error::$1"; exit 1; }

[ -d "$APP" ] || fail "Mac app not found at $APP"
PLIST="$APP/Contents/Info.plist"
[ -f "$PLIST" ] || fail "Info.plist missing from the Mac app"
EXEC_NAME=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$PLIST")
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$PLIST")
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST")
MIN_OS=$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" "$PLIST")
BIN="$APP/Contents/MacOS/$EXEC_NAME"
[ -f "$BIN" ] || fail "Executable $EXEC_NAME missing"
ARCHS=$(lipo -archs "$BIN")
echo "Bundle id:     $BUNDLE_ID"
echo "Version:       $VERSION ($BUILD)"
echo "Minimum macOS: $MIN_OS"
echo "Archs:         $ARCHS"
[ "$BUNDLE_ID" = "com.cature.mac" ] || fail "Unexpected bundle id $BUNDLE_ID"
echo "$ARCHS" | grep -q arm64 || fail "No arm64 slice"
echo "$ARCHS" | grep -q x86_64 || fail "No x86_64 slice (Intel Macs)"
[ "$(/usr/libexec/PlistBuddy -c "Print :LSUIElement" "$PLIST")" = "true" ] || fail "LSUIElement is not set: it would show in the Dock"
/usr/libexec/PlistBuddy -c "Print :NSLocalNetworkUsageDescription" "$PLIST" >/dev/null || fail "NSLocalNetworkUsageDescription missing"
/usr/libexec/PlistBuddy -c "Print :NSBonjourServices:0" "$PLIST" | grep -q "_silversync._tcp" || fail "NSBonjourServices does not list _silversync._tcp"
codesign --verify --deep --strict "$APP" || fail "Code signature does not verify"
codesign -dv "$APP" 2>&1 | grep -E "Identifier|Signature" || true
if grep -aq "service_role" "$BIN"; then fail "A service-role marker was found in the binary"; fi

NAME="Silver-Mac-$VERSION-build$BUILD${TAG:+-$TAG}"
echo "Package:       $NAME.zip"
rm -f "$OUT/$NAME.zip"
ditto -c -k --keepParent "$APP" "$OUT/$NAME.zip"
(cd "$OUT" && shasum -a 256 "$NAME.zip" | tee "$NAME.zip.sha256")
echo "$NAME" > "$OUT/mac-name.txt"
ls -lh "$OUT/$NAME.zip"
