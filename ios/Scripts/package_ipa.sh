#!/bin/bash
# Validates a built Cature.app (device build) and packages it as an unsigned .ipa named
# Silver-<version>-build<build>[-<tag>].ipa, e.g. Silver-1.0.0-build57-478c553.ipa.
# Usage: package_ipa.sh <path/to/Cature.app> <output directory> [tag, e.g. the short commit]
# Writes the file name (without .ipa) to <output directory>/ipa-name.txt.
set -euo pipefail
APP="$1"; OUT="$2"; TAG="${3:-}"
fail() { echo "::error::$1"; exit 1; }

[ -d "$APP" ] || fail "App bundle not found at $APP"
PLIST="$APP/Info.plist"
[ -f "$PLIST" ] || fail "Info.plist missing from app bundle"
EXEC_NAME=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$PLIST")
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$PLIST")
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$PLIST")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST")
MIN_OS=$(/usr/libexec/PlistBuddy -c "Print :MinimumOSVersion" "$PLIST")
PLATFORM=$(/usr/libexec/PlistBuddy -c "Print :CFBundleSupportedPlatforms:0" "$PLIST")
BIN="$APP/$EXEC_NAME"
[ -f "$BIN" ] || fail "Executable $EXEC_NAME missing"
ARCHS=$(lipo -archs "$BIN")
echo "Bundle id:   $BUNDLE_ID"
echo "Version:     $VERSION ($BUILD)"
echo "Minimum iOS: $MIN_OS"
echo "Platform:    $PLATFORM"
echo "Archs:       $ARCHS"
[ "$PLATFORM" = "iPhoneOS" ] || fail "Not a physical-device build (platform is $PLATFORM)"
[ "$ARCHS" = "arm64" ] || fail "Expected a single arm64 slice, found: $ARCHS"
xcrun vtool -show-build "$BIN" | grep -q "platform IOS$" || xcrun vtool -show-build "$BIN" | grep -qi "platform ios" || fail "Mach-O is not built for iOS devices"
if xcrun vtool -show-build "$BIN" | grep -qi "simulator"; then fail "Mach-O is a simulator build"; fi
/usr/libexec/PlistBuddy -c "Print :NSCameraUsageDescription" "$PLIST" >/dev/null || fail "NSCameraUsageDescription missing"
/usr/libexec/PlistBuddy -c "Print :NSPhotoLibraryAddUsageDescription" "$PLIST" >/dev/null || fail "NSPhotoLibraryAddUsageDescription missing"
[ -f "$APP/default.metallib" ] || fail "default.metallib (Core Image kernels) missing"
[ -f "$APP/Assets.car" ] || fail "Assets.car missing"
if grep -aq "service_role" "$BIN"; then fail "A service-role marker was found in the binary"; fi

# The Lock Screen widget and control ship as an extension inside the app.
APPEX="$APP/PlugIns/SilverWidgets.appex"
[ -d "$APPEX" ] || fail "SilverWidgets.appex (Lock Screen launcher) missing from PlugIns"
[ "$(lipo -archs "$APPEX/SilverWidgets")" = "arm64" ] || fail "Lock Screen extension is not a single arm64 slice"
APPEX_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APPEX/Info.plist")
[ "$APPEX_ID" = "$BUNDLE_ID.widgets" ] || fail "Extension bundle id $APPEX_ID does not sit under $BUNDLE_ID"
echo "Extension:   $APPEX_ID"
APPEX_BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APPEX/Info.plist")
[ "$APPEX_BUILD" = "$BUILD" ] || fail "Extension build $APPEX_BUILD does not match the app's $BUILD"

NAME="Silver-$VERSION-build$BUILD${TAG:+-$TAG}"
echo "Package:     $NAME.ipa"

rm -rf "$OUT/Payload" "$OUT/$NAME.ipa"
mkdir -p "$OUT/Payload"
cp -R "$APP" "$OUT/Payload/Cature.app"
# Unsigned: remove any stray signature or provisioning so Sideloadly signs from a clean bundle.
rm -rf "$OUT/Payload/Cature.app/_CodeSignature" "$OUT/Payload/Cature.app/embedded.mobileprovision"
rm -rf "$OUT/Payload/Cature.app/PlugIns/SilverWidgets.appex/_CodeSignature" "$OUT/Payload/Cature.app/PlugIns/SilverWidgets.appex/embedded.mobileprovision"
(cd "$OUT" && zip -qry "$NAME.ipa" Payload && rm -rf Payload)
(cd "$OUT" && shasum -a 256 "$NAME.ipa" | tee "$NAME.ipa.sha256")
echo "$NAME" > "$OUT/ipa-name.txt"
ls -lh "$OUT/$NAME.ipa"
