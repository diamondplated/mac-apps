#!/bin/sh
# Packages MixBar for the Mac App Store: the same binary as the direct build, signed
# again with the App Sandbox. MixBar notices the sandbox when it runs and shows its own
# settings window, so no second compile is needed.
#
#   build-app-store.sh [--from APP] [--output DIR]
#
# Without --from it runs build-app.sh first. Everything that names an account comes
# from the environment and is never written to the repository:
#
#   MIXBAR_APP_STORE_IDENTITY            signing identity for the app (default: ad hoc)
#   MIXBAR_APP_STORE_INSTALLER_IDENTITY  installer identity; set it to get a .pkg
#   MIXBAR_APP_STORE_TEAM_ID             adds the application and team identifiers
#   MIXBAR_APP_STORE_PROFILE             provisioning profile to embed in the app
#
# An ad-hoc result proves the bundle's structure and entitlements only. It cannot be
# uploaded, and it should not be run: see docs/APP_STORE.md.
set -eu

PROJECT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
# The store edition's own identifier. It must match AppIdentity.storeBundleIdentifier,
# and it cannot change once a build has been uploaded.
STORE_IDENTIFIER=dev.blumhardt.mixbar
# Per-app volume needs process taps, which arrived in macOS 14.2. The direct build
# explains that on 14.0 and 14.1; nobody should be able to buy a mixer that cannot mix.
STORE_MINIMUM=14.2
SOURCE_APP=
OUTPUT_DIR="$PROJECT_DIR/dist/app-store"

usage() {
    echo "Usage: $0 [--from APP] [--output DIR]" >&2
    exit 64
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --from) [ "$#" -ge 2 ] || usage; SOURCE_APP=$2; shift 2 ;;
        --output) [ "$#" -ge 2 ] || usage; OUTPUT_DIR=$2; shift 2 ;;
        *) usage ;;
    esac
done

IDENTITY=${MIXBAR_APP_STORE_IDENTITY:--}
INSTALLER_IDENTITY=${MIXBAR_APP_STORE_INSTALLER_IDENTITY:-}
TEAM_ID=${MIXBAR_APP_STORE_TEAM_ID:-}
APP_PROFILE=${MIXBAR_APP_STORE_PROFILE:-}

if [ "$IDENTITY" = "-" ] && [ -n "$INSTALLER_IDENTITY" ]; then
    echo "An installer package needs MIXBAR_APP_STORE_IDENTITY as well; an ad-hoc app cannot be uploaded." >&2
    exit 64
fi
case "$TEAM_ID" in
    *[!A-Z0-9]*)
        echo "MIXBAR_APP_STORE_TEAM_ID must be the ten-character team identifier." >&2
        exit 64
        ;;
esac
if [ -n "$APP_PROFILE" ] && [ ! -f "$APP_PROFILE" ]; then
    echo "Provisioning profile not found: $APP_PROFILE" >&2
    exit 66
fi

if [ -z "$SOURCE_APP" ]; then
    "$PROJECT_DIR/build-app.sh" >/dev/null
    SOURCE_APP="$PROJECT_DIR/dist/MixBar.app"
fi
if [ ! -d "$SOURCE_APP" ]; then
    echo "MixBar.app not found: $SOURCE_APP" >&2
    exit 66
fi
codesign --verify --strict "$SOURCE_APP"

mkdir -p "$OUTPUT_DIR"
STAGING_DIR=$(mktemp -d "$OUTPUT_DIR/.mixbar-app-store.XXXXXX")
trap 'rm -rf "$STAGING_DIR"' EXIT INT TERM

STAGING_APP="$STAGING_DIR/MixBar.app"
PLIST="$STAGING_APP/Contents/Info.plist"
ditto "$SOURCE_APP" "$STAGING_APP"

# Its own identifier gives the store edition its own preferences, audio permission and
# login item, and keeps Mac Tools from treating it as the copy it manages.
grep -qF "\"$STORE_IDENTIFIER\"" "$PROJECT_DIR/Sources/MixBarCore/AppEdition.swift"
plutil -replace CFBundleIdentifier -string "$STORE_IDENTIFIER" "$PLIST"
plutil -replace LSMinimumSystemVersion -string "$STORE_MINIMUM" "$PLIST"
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
# helper, which the sandboxed copy refuses anyway.
if plutil -extract MacToolsSettingsProtocolVersion raw "$PLIST" >/dev/null 2>&1; then
    plutil -remove MacToolsSettingsProtocolVersion "$PLIST"
fi
# App Store Connect refuses a Mac app without a category, and macOS shows this text
# when it asks for audio access.
plutil -extract LSApplicationCategoryType raw "$PLIST" >/dev/null
plutil -extract NSAudioCaptureUsageDescription raw "$PLIST" >/dev/null
plutil -lint "$PLIST" >/dev/null

if [ -n "$APP_PROFILE" ]; then
    install -m 644 "$APP_PROFILE" "$STAGING_APP/Contents/embedded.provisionprofile"
fi

# The committed entitlements name no account. A team identifier, when given, is added
# to a staged copy so the signature carries the identifiers a provisioning profile expects.
ENTITLEMENTS="$STAGING_DIR/MixBar.entitlements"
cp "$PROJECT_DIR/AppStore/MixBar.entitlements" "$ENTITLEMENTS"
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
        *"\"$2\""*)
            echo "$1 must not carry the $2 entitlement." >&2
            exit 1
            ;;
    esac
}

codesign --verify --strict --verbose=2 "$STAGING_APP"
test "$(codesign -dv --verbose=4 "$STAGING_APP" 2>&1 | sed -n 's/^Identifier=//p')" = "$IDENTIFIER"
require_entitlement "$STAGING_APP" com.apple.security.app-sandbox
# Without this the sandbox refuses the tap's input stream and every app with its own
# volume goes silent.
require_entitlement "$STAGING_APP" com.apple.security.device.audio-input
# MixBar reads and writes no user files and talks to no server.
refuse_entitlement "$STAGING_APP" com.apple.security.files.user-selected.read-write
refuse_entitlement "$STAGING_APP" com.apple.security.network.client
# Review refuses a store build that can attach a debugger to itself.
refuse_entitlement "$STAGING_APP" com.apple.security.get-task-allow
test "$(plutil -extract LSMinimumSystemVersion raw "$PLIST")" = "$STORE_MINIMUM"
if plutil -extract MacToolsSettingsProtocolVersion raw "$PLIST" >/dev/null 2>&1; then
    echo "The store copy still asks Mac Tools to manage it." >&2
    exit 1
fi

APP_PATH="$OUTPUT_DIR/MixBar.app"
PACKAGE_PATH="$OUTPUT_DIR/MixBar-$VERSION.pkg"
rm -rf "$APP_PATH"
rm -f "$PACKAGE_PATH"

if [ -n "$INSTALLER_IDENTITY" ]; then
    STAGING_PACKAGE="$STAGING_DIR/MixBar-$VERSION.pkg"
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
