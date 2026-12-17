#!/bin/sh
# Builds LinkRoutes for the Mac App Store. Unlike most of the tools this is its own
# compile: LINKROUTES_STORE leaves browser profiles and the Mac Tools settings bridge out
# of the binary. The App Sandbox drops the launch argument that selects a profile and
# cannot read another browser's profile list. What is left routes web links by site and
# by the app they were clicked in, runs in the sandbox with no other entitlement, routes
# no files, and has its own settings window.
#
#   build-app-store.sh [--output DIR]
#
# Everything that names an account comes from the environment and is never written to
# the repository:
#
#   LINKROUTES_APP_STORE_IDENTITY            signing identity for the app (default: ad hoc)
#   LINKROUTES_APP_STORE_INSTALLER_IDENTITY  installer identity; set it to get a .pkg
#   LINKROUTES_APP_STORE_TEAM_ID             adds the application and team identifiers
#   LINKROUTES_APP_STORE_PROFILE             provisioning profile to embed in the app
#
# An ad-hoc result proves the bundle's structure, its entitlements and what the binary
# leaves out. It cannot be uploaded, and it should not be run: see docs/APP_STORE.md.
set -eu

PROJECT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
# The store edition's own identifier. It must match Edition.store.bundleIdentifier, and
# it cannot change once a build has been uploaded.
STORE_IDENTIFIER=dev.blumhardt.linkroutes
OUTPUT_DIR="$PROJECT_DIR/dist/app-store"

usage() {
    echo "Usage: $0 [--output DIR]" >&2
    exit 64
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --output) [ "$#" -ge 2 ] || usage; OUTPUT_DIR=$2; shift 2 ;;
        *) usage ;;
    esac
done

IDENTITY=${LINKROUTES_APP_STORE_IDENTITY:--}
INSTALLER_IDENTITY=${LINKROUTES_APP_STORE_INSTALLER_IDENTITY:-}
TEAM_ID=${LINKROUTES_APP_STORE_TEAM_ID:-}
APP_PROFILE=${LINKROUTES_APP_STORE_PROFILE:-}

if [ "$IDENTITY" = "-" ] && [ -n "$INSTALLER_IDENTITY" ]; then
    echo "An installer package needs LINKROUTES_APP_STORE_IDENTITY as well; an ad-hoc app cannot be uploaded." >&2
    exit 64
fi
case "$TEAM_ID" in
    *[!A-Z0-9]*)
        echo "LINKROUTES_APP_STORE_TEAM_ID must be the ten-character team identifier." >&2
        exit 64
        ;;
esac
if [ -n "$APP_PROFILE" ] && [ ! -f "$APP_PROFILE" ]; then
    echo "Provisioning profile not found: $APP_PROFILE" >&2
    exit 66
fi

mkdir -p "$OUTPUT_DIR"
STAGING_DIR=$(mktemp -d "$OUTPUT_DIR/.linkroutes-app-store.XXXXXX")
trap 'rm -rf "$STAGING_DIR"' EXIT INT TERM

# The compiler's own output goes to stderr: stdout carries only the paths printed at the end.
for architecture in arm64 x86_64; do
    swift build --package-path "$PROJECT_DIR" --scratch-path "$STAGING_DIR/$architecture" --configuration release \
        --triple "$architecture-apple-macosx14.0" -Xswiftc -DLINKROUTES_STORE >&2
    bin=$(swift build --package-path "$PROJECT_DIR" --scratch-path "$STAGING_DIR/$architecture" --configuration release \
        --triple "$architecture-apple-macosx14.0" -Xswiftc -DLINKROUTES_STORE --show-bin-path)
    cp "$bin/LinkRoutes" "$STAGING_DIR/LinkRoutes-$architecture"
done
BINARY="$STAGING_DIR/LinkRoutes"
lipo -create "$STAGING_DIR/LinkRoutes-arm64" "$STAGING_DIR/LinkRoutes-x86_64" -output "$BINARY"
chmod 755 "$BINARY"
lipo "$BINARY" -verify_arch arm64
lipo "$BINARY" -verify_arch x86_64

# The reason for the separate compile: nothing of browser profiles or of Mac Tools may be
# in this binary. Each would be here as text: the launch argument that selects a profile,
# a browser's profile folder, and the address of LinkRoutes' page in Mac Tools.
for name in '--profile-directory=' 'BraveSoftware/Brave-Browser' 'mactools://app/linkRoutes'; do
    if LC_ALL=C grep -aqF -e "$name" "$BINARY"; then
        echo "The store binary still holds $name: profiles or the Mac Tools page were compiled in." >&2
        exit 1
    fi
done

# Both checks run the bare binary before it is signed for the sandbox, so neither
# creates a container. Apple silicon runs nothing unsigned, hence the plain ad-hoc seal.
# The self-check names its edition, and the settings bridge must be gone: the store copy
# answers to no manager.
codesign --force --sign - --timestamp=none "$BINARY"
SELF_CHECK=$("$BINARY" --self-check)
case "$SELF_CHECK" in
    *"App Store edition"*) ;;
    *)
        echo "The store binary does not report itself as the App Store edition." >&2
        exit 1
        ;;
esac
if "$BINARY" --mac-tools-settings read >/dev/null 2>&1; then
    echo "The store binary still answers Mac Tools." >&2
    exit 1
fi

STAGING_APP="$STAGING_DIR/LinkRoutes.app"
PLIST="$STAGING_APP/Contents/Info.plist"
mkdir -p "$STAGING_APP/Contents/MacOS" "$STAGING_APP/Contents/Resources"
mv "$BINARY" "$STAGING_APP/Contents/MacOS/LinkRoutes"
cp "$PROJECT_DIR/Info.plist" "$PLIST"
cp "$PROJECT_DIR/Resources/LinkRoutes.icns" "$STAGING_APP/Contents/Resources/LinkRoutes.icns"

# Its own identifier gives the store edition its own preferences and login item, and
# keeps Mac Tools from treating it as the copy it manages.
grep -qF "\"$STORE_IDENTIFIER\"" "$PROJECT_DIR/Sources/LinkRoutes/AppEdition.swift"
plutil -replace CFBundleIdentifier -string "$STORE_IDENTIFIER" "$PLIST"
IDENTIFIER=$(plutil -extract CFBundleIdentifier raw "$PLIST")
VERSION=$(plutil -extract CFBundleShortVersionString raw "$PLIST")
test "$IDENTIFIER" = "$STORE_IDENTIFIER"
case "$VERSION" in
    *[!A-Za-z0-9._-]*)
        echo "Unsupported version for package filename: $VERSION" >&2
        exit 1
        ;;
esac

# The store copy stands alone. Without this key Mac Tools does not start its settings
# helper, which the store binary no longer has.
if plutil -extract MacToolsSettingsProtocolVersion raw "$PLIST" >/dev/null 2>&1; then
    plutil -remove MacToolsSettingsProtocolVersion "$PLIST"
fi
# This edition routes web links only: it must not offer itself as an app that opens files.
if plutil -extract CFBundleDocumentTypes xml1 -o - "$PLIST" >/dev/null 2>&1; then
    plutil -remove CFBundleDocumentTypes "$PLIST"
fi
# Being a browser to macOS is the whole point: the web link schemes must still be declared.
URL_SCHEMES=$(plutil -extract CFBundleURLTypes xml1 -o - "$PLIST")
case "$URL_SCHEMES" in
    *'<string>http</string>'*'<string>https</string>'*) ;;
    *)
        echo "The store copy does not declare the http and https schemes." >&2
        exit 1
        ;;
esac
# App Store Connect refuses a Mac app without a category.
plutil -extract LSApplicationCategoryType raw "$PLIST" >/dev/null
plutil -lint "$PLIST" >/dev/null

if [ -n "$APP_PROFILE" ]; then
    install -m 644 "$APP_PROFILE" "$STAGING_APP/Contents/embedded.provisionprofile"
fi

# The committed entitlements name no account. A team identifier, when given, is added
# to a staged copy so the signature carries the identifiers a provisioning profile expects.
ENTITLEMENTS="$STAGING_DIR/LinkRoutes.entitlements"
cp "$PROJECT_DIR/AppStore/LinkRoutes.entitlements" "$ENTITLEMENTS"
if [ -n "$TEAM_ID" ]; then
    /usr/libexec/PlistBuddy \
        -c "Add :com.apple.application-identifier string $TEAM_ID.$IDENTIFIER" \
        -c "Add :com.apple.developer.team-identifier string $TEAM_ID" \
        "$ENTITLEMENTS" >/dev/null
fi
plutil -lint "$ENTITLEMENTS" >/dev/null

if [ "$IDENTITY" = "-" ]; then
    codesign --force --options runtime --entitlements "$ENTITLEMENTS" --sign - --timestamp=none "$STAGING_APP"
else
    codesign --force --options runtime --entitlements "$ENTITLEMENTS" --sign "$IDENTITY" --timestamp "$STAGING_APP"
fi

signed_entitlements() {
    codesign --display --entitlements - --xml "$1" 2>/dev/null | plutil -convert json -o - - 2>/dev/null || true
}

require_entitlement() {
    case "$(signed_entitlements "$1")" in
        *"\"$2\":true"*) ;;
        *)
            echo "$1 is missing the $2 entitlement." >&2
            exit 1
            ;;
    esac
}

refuse_entitlement() {
    case "$(signed_entitlements "$1")" in
        *"$2"*)
            echo "$1 must not carry a $2 entitlement." >&2
            exit 1
            ;;
    esac
}

codesign --verify --strict --verbose=2 "$STAGING_APP"
test "$(codesign -dv --verbose=4 "$STAGING_APP" 2>&1 | sed -n 's/^Identifier=//p')" = "$IDENTIFIER"
require_entitlement "$STAGING_APP" com.apple.security.app-sandbox
# Handing a link to a browser reads and writes no user files, talks to no server, uses
# no device and sends no Apple Events. The sandbox alone is the whole entitlement list.
refuse_entitlement "$STAGING_APP" com.apple.security.files
refuse_entitlement "$STAGING_APP" com.apple.security.network
refuse_entitlement "$STAGING_APP" com.apple.security.device
refuse_entitlement "$STAGING_APP" com.apple.security.automation
refuse_entitlement "$STAGING_APP" temporary-exception
# Review refuses a store build that can attach a debugger to itself.
refuse_entitlement "$STAGING_APP" com.apple.security.get-task-allow
if plutil -extract MacToolsSettingsProtocolVersion raw "$PLIST" >/dev/null 2>&1; then
    echo "The store copy still asks Mac Tools to manage it." >&2
    exit 1
fi
if plutil -extract CFBundleDocumentTypes xml1 -o - "$PLIST" >/dev/null 2>&1; then
    echo "The store copy still offers to open files." >&2
    exit 1
fi

APP_PATH="$OUTPUT_DIR/LinkRoutes.app"
PACKAGE_PATH="$OUTPUT_DIR/LinkRoutes-$VERSION.pkg"
rm -rf "$APP_PATH"
rm -f "$PACKAGE_PATH"

if [ -n "$INSTALLER_IDENTITY" ]; then
    STAGING_PACKAGE="$STAGING_DIR/LinkRoutes-$VERSION.pkg"
    productbuild \
        --component "$STAGING_APP" /Applications \
        --sign "$INSTALLER_IDENTITY" \
        "$STAGING_PACKAGE" >/dev/null
    pkgutil --check-signature "$STAGING_PACKAGE" >/dev/null
    mv "$STAGING_PACKAGE" "$PACKAGE_PATH"
fi
mv "$STAGING_APP" "$APP_PATH"

if [ "$IDENTITY" = "-" ]; then
    echo "Ad-hoc store build: structure and entitlements only. It cannot be uploaded; do not run it." >&2
fi
echo "$APP_PATH"
if [ -n "$INSTALLER_IDENTITY" ]; then echo "$PACKAGE_PATH"; fi
