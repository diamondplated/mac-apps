#!/bin/sh
# Builds StayLit for the Mac App Store. Unlike the other tools this is its own compile:
# STAYLIT_STORE leaves the display-key half out of the binary, because that half needs a
# private display interface and an event tap. What is left keeps the Mac awake, runs in
# the App Sandbox with no other entitlement, and has its own settings window.
#
#   build-app-store.sh [--output DIR]
#
# Everything that names an account comes from the environment and is never written to
# the repository:
#
#   STAYLIT_APP_STORE_IDENTITY            signing identity for the app (default: ad hoc)
#   STAYLIT_APP_STORE_INSTALLER_IDENTITY  installer identity; set it to get a .pkg
#   STAYLIT_APP_STORE_TEAM_ID             adds the application and team identifiers
#   STAYLIT_APP_STORE_PROFILE             provisioning profile to embed in the app
#
# An ad-hoc result proves the bundle's structure, its entitlements and what the binary
# leaves out. It cannot be uploaded, and it should not be run: see docs/APP_STORE.md.
set -eu

PROJECT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
# The store edition's own identifier. It must match Edition.store.bundleIdentifier, and
# it cannot change once a build has been uploaded.
STORE_IDENTIFIER=dev.blumhardt.staylit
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

IDENTITY=${STAYLIT_APP_STORE_IDENTITY:--}
INSTALLER_IDENTITY=${STAYLIT_APP_STORE_INSTALLER_IDENTITY:-}
TEAM_ID=${STAYLIT_APP_STORE_TEAM_ID:-}
APP_PROFILE=${STAYLIT_APP_STORE_PROFILE:-}

if [ "$IDENTITY" = "-" ] && [ -n "$INSTALLER_IDENTITY" ]; then
    echo "An installer package needs STAYLIT_APP_STORE_IDENTITY as well; an ad-hoc app cannot be uploaded." >&2
    exit 64
fi
case "$TEAM_ID" in
    *[!A-Z0-9]*)
        echo "STAYLIT_APP_STORE_TEAM_ID must be the ten-character team identifier." >&2
        exit 64
        ;;
esac
if [ -n "$APP_PROFILE" ] && [ ! -f "$APP_PROFILE" ]; then
    echo "Provisioning profile not found: $APP_PROFILE" >&2
    exit 66
fi

mkdir -p "$OUTPUT_DIR"
STAGING_DIR=$(mktemp -d "$OUTPUT_DIR/.staylit-app-store.XXXXXX")
trap 'rm -rf "$STAGING_DIR"' EXIT INT TERM

# The compiler's own output goes to stderr: stdout carries only the paths printed at the end.
for architecture in arm64 x86_64; do
    swift build --package-path "$PROJECT_DIR" --scratch-path "$STAGING_DIR/$architecture" --configuration release \
        --triple "$architecture-apple-macosx14.0" -Xswiftc -DSTAYLIT_STORE >&2
    bin=$(swift build --package-path "$PROJECT_DIR" --scratch-path "$STAGING_DIR/$architecture" --configuration release \
        --triple "$architecture-apple-macosx14.0" -Xswiftc -DSTAYLIT_STORE --show-bin-path)
    cp "$bin/StayLit" "$STAGING_DIR/StayLit-$architecture"
done
BINARY="$STAGING_DIR/StayLit"
lipo -create "$STAGING_DIR/StayLit-arm64" "$STAGING_DIR/StayLit-x86_64" -output "$BINARY"
chmod 755 "$BINARY"
lipo "$BINARY" -verify_arch arm64
lipo "$BINARY" -verify_arch x86_64

# The reason for the separate compile: nothing of the display keys may be in this binary.
# The private display interface is looked up by name, so its names would be here as text;
# the event tap and the Accessibility check would be here as imported symbols.
for name in IOAVService DCPAVServiceProxy; do
    if LC_ALL=C grep -aqF "$name" "$BINARY"; then
        echo "The store binary still names $name: the display keys were compiled in." >&2
        exit 1
    fi
done
IMPORTS=$(nm -u "$BINARY")
for symbol in _CGEventTapCreate _AXIsProcessTrusted; do
    case "$IMPORTS" in
        *"$symbol"*)
            echo "The store binary still imports $symbol: the display keys were compiled in." >&2
            exit 1
            ;;
    esac
done

# Both checks run the bare binary before it is signed for the sandbox, so neither
# creates a container. Apple silicon runs nothing unsigned, hence the plain ad-hoc seal. The self-check names its edition from the core library, and the
# settings bridge must be gone: the store copy answers to no manager.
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

STAGING_APP="$STAGING_DIR/StayLit.app"
PLIST="$STAGING_APP/Contents/Info.plist"
mkdir -p "$STAGING_APP/Contents/MacOS" "$STAGING_APP/Contents/Resources"
mv "$BINARY" "$STAGING_APP/Contents/MacOS/StayLit"
cp "$PROJECT_DIR/Info.plist" "$PLIST"
cp "$PROJECT_DIR/Resources/StayLit.icns" "$STAGING_APP/Contents/Resources/StayLit.icns"

# Its own identifier gives the store edition its own preferences and login item, and
# keeps Mac Tools from treating it as the copy it manages.
grep -qF "\"$STORE_IDENTIFIER\"" "$PROJECT_DIR/Sources/StayLitCore/AppEdition.swift"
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
# App Store Connect refuses a Mac app without a category.
plutil -extract LSApplicationCategoryType raw "$PLIST" >/dev/null
plutil -lint "$PLIST" >/dev/null

if [ -n "$APP_PROFILE" ]; then
    install -m 644 "$APP_PROFILE" "$STAGING_APP/Contents/embedded.provisionprofile"
fi

# The committed entitlements name no account. A team identifier, when given, is added
# to a staged copy so the signature carries the identifiers a provisioning profile expects.
ENTITLEMENTS="$STAGING_DIR/StayLit.entitlements"
cp "$PROJECT_DIR/AppStore/StayLit.entitlements" "$ENTITLEMENTS"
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
# Keeping the Mac awake reads and writes no user files, talks to no server, uses no
# device and sends no Apple Events. The sandbox alone is the whole entitlement list.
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

APP_PATH="$OUTPUT_DIR/StayLit.app"
PACKAGE_PATH="$OUTPUT_DIR/StayLit-$VERSION.pkg"
rm -rf "$APP_PATH"
rm -f "$PACKAGE_PATH"

if [ -n "$INSTALLER_IDENTITY" ]; then
    STAGING_PACKAGE="$STAGING_DIR/StayLit-$VERSION.pkg"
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
