#!/bin/sh
# Packages ScreenWren for the Mac App Store: the same binaries as the direct build,
# signed again with the App Sandbox. ScreenWren notices the sandbox when it runs and
# shows its own settings window, so no second compile is needed.
#
#   build-app-store.sh [--from APP] [--output DIR]
#
# Without --from it runs build-app.sh first. Everything that names an account comes
# from the environment and is never written to the repository:
#
#   SCREENWREN_APP_STORE_IDENTITY            signing identity for the app (default: ad hoc)
#   SCREENWREN_APP_STORE_INSTALLER_IDENTITY  installer identity; set it to get a .pkg
#   SCREENWREN_APP_STORE_TEAM_ID             adds the application and team identifiers
#   SCREENWREN_APP_STORE_PROFILE             provisioning profile to embed in the app
#   SCREENWREN_APP_STORE_LOGIN_ITEM_PROFILE  provisioning profile to embed in the helper
#
# An ad-hoc result proves the bundle's structure and entitlements only. It cannot be
# uploaded, and it should not be run: see docs/APP_STORE.md.
set -eu

PROJECT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
ENTITLEMENTS_DIR="$PROJECT_DIR/AppStore"
# The store edition's own identifier. It must match AppIdentity.storeBundleIdentifier,
# and it cannot change once a build has been uploaded.
STORE_IDENTIFIER=dev.blumhardt.screenwren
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

IDENTITY=${SCREENWREN_APP_STORE_IDENTITY:--}
INSTALLER_IDENTITY=${SCREENWREN_APP_STORE_INSTALLER_IDENTITY:-}
TEAM_ID=${SCREENWREN_APP_STORE_TEAM_ID:-}
APP_PROFILE=${SCREENWREN_APP_STORE_PROFILE:-}
HELPER_PROFILE=${SCREENWREN_APP_STORE_LOGIN_ITEM_PROFILE:-}

if [ "$IDENTITY" = "-" ] && [ -n "$INSTALLER_IDENTITY" ]; then
    echo "An installer package needs SCREENWREN_APP_STORE_IDENTITY as well; an ad-hoc app cannot be uploaded." >&2
    exit 64
fi
case "$TEAM_ID" in
    *[!A-Z0-9]*)
        echo "SCREENWREN_APP_STORE_TEAM_ID must be the ten-character team identifier." >&2
        exit 64
        ;;
esac
for profile in "$APP_PROFILE" "$HELPER_PROFILE"; do
    if [ -n "$profile" ] && [ ! -f "$profile" ]; then
        echo "Provisioning profile not found: $profile" >&2
        exit 66
    fi
done

if [ -z "$SOURCE_APP" ]; then
    "$PROJECT_DIR/build-app.sh" >/dev/null
    SOURCE_APP="$PROJECT_DIR/dist/ScreenWren.app"
fi
if [ ! -d "$SOURCE_APP" ]; then
    echo "ScreenWren.app not found: $SOURCE_APP" >&2
    exit 66
fi
codesign --verify --deep --strict "$SOURCE_APP"

mkdir -p "$OUTPUT_DIR"
STAGING_DIR=$(mktemp -d "$OUTPUT_DIR/.screenwren-app-store.XXXXXX")
trap 'rm -rf "$STAGING_DIR"' EXIT INT TERM

STAGING_APP="$STAGING_DIR/ScreenWren.app"
HELPER_APP="$STAGING_APP/Contents/Library/LoginItems/ScreenWrenLoginItem.app"
MAIN_PLIST="$STAGING_APP/Contents/Info.plist"
HELPER_PLIST="$HELPER_APP/Contents/Info.plist"
ditto "$SOURCE_APP" "$STAGING_APP"
test -d "$HELPER_APP"

# Its own identifier gives the store edition its own preferences, permissions and login
# item, and keeps Mac Tools from treating it as the copy it manages.
grep -qF "\"$STORE_IDENTIFIER\"" "$PROJECT_DIR/Sources/ScreenWren/AppSandbox.swift"
plutil -replace CFBundleIdentifier -string "$STORE_IDENTIFIER" "$MAIN_PLIST"
plutil -replace CFBundleIdentifier -string "$STORE_IDENTIFIER.LoginItem" "$HELPER_PLIST"
MAIN_IDENTIFIER=$(plutil -extract CFBundleIdentifier raw "$MAIN_PLIST")
HELPER_IDENTIFIER=$(plutil -extract CFBundleIdentifier raw "$HELPER_PLIST")
test "$MAIN_IDENTIFIER" = "$STORE_IDENTIFIER"
MAIN_VERSION=$(plutil -extract CFBundleShortVersionString raw "$MAIN_PLIST")
test "$HELPER_IDENTIFIER" = "$MAIN_IDENTIFIER.LoginItem"
case "$MAIN_VERSION" in
    *[!A-Za-z0-9._-]*)
        echo "Unsupported version for package filename: $MAIN_VERSION" >&2
        exit 1
        ;;
esac

# The store copy stands alone. Without this key Mac Tools does not start its settings
# helper, which the sandboxed copy refuses anyway.
if plutil -extract MacToolsSettingsProtocolVersion raw "$MAIN_PLIST" >/dev/null 2>&1; then
    plutil -remove MacToolsSettingsProtocolVersion "$MAIN_PLIST"
fi
# App Store Connect refuses a Mac app without a category.
plutil -extract LSApplicationCategoryType raw "$MAIN_PLIST" >/dev/null
plutil -lint "$MAIN_PLIST" "$HELPER_PLIST" >/dev/null

if [ -n "$APP_PROFILE" ]; then
    install -m 644 "$APP_PROFILE" "$STAGING_APP/Contents/embedded.provisionprofile"
fi
if [ -n "$HELPER_PROFILE" ]; then
    install -m 644 "$HELPER_PROFILE" "$HELPER_APP/Contents/embedded.provisionprofile"
fi

# The committed entitlements name no account. A team identifier, when given, is added
# to a staged copy so the signature carries the identifiers a provisioning profile expects.
MAIN_ENTITLEMENTS="$STAGING_DIR/ScreenWren.entitlements"
HELPER_ENTITLEMENTS="$STAGING_DIR/ScreenWrenLoginItem.entitlements"
cp "$ENTITLEMENTS_DIR/ScreenWren.entitlements" "$MAIN_ENTITLEMENTS"
cp "$ENTITLEMENTS_DIR/ScreenWrenLoginItem.entitlements" "$HELPER_ENTITLEMENTS"
if [ -n "$TEAM_ID" ]; then
    /usr/libexec/PlistBuddy \
        -c "Add :com.apple.application-identifier string $TEAM_ID.$MAIN_IDENTIFIER" \
        -c "Add :com.apple.developer.team-identifier string $TEAM_ID" \
        "$MAIN_ENTITLEMENTS" >/dev/null
    /usr/libexec/PlistBuddy \
        -c "Add :com.apple.application-identifier string $TEAM_ID.$HELPER_IDENTIFIER" \
        -c "Add :com.apple.developer.team-identifier string $TEAM_ID" \
        "$HELPER_ENTITLEMENTS" >/dev/null
fi
plutil -lint "$MAIN_ENTITLEMENTS" "$HELPER_ENTITLEMENTS" >/dev/null

sign_bundle() {
    bundle=$1
    entitlements=$2

    if [ "$IDENTITY" = "-" ]; then
        codesign \
            --force \
            --options runtime \
            --entitlements "$entitlements" \
            --sign - \
            --timestamp=none \
            "$bundle"
    else
        codesign \
            --force \
            --options runtime \
            --entitlements "$entitlements" \
            --sign "$IDENTITY" \
            --timestamp \
            "$bundle"
    fi
}

# Nested code must be signed before the containing app bundle, and never with --deep:
# the helper carries its own entitlements.
sign_bundle "$HELPER_APP" "$HELPER_ENTITLEMENTS"
sign_bundle "$STAGING_APP" "$MAIN_ENTITLEMENTS"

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

codesign --verify --strict --verbose=2 "$HELPER_APP"
codesign --verify --deep --strict --verbose=2 "$STAGING_APP"
test "$(codesign -dv --verbose=4 "$STAGING_APP" 2>&1 | sed -n 's/^Identifier=//p')" = \
    "$MAIN_IDENTIFIER"
test "$(codesign -dv --verbose=4 "$HELPER_APP" 2>&1 | sed -n 's/^Identifier=//p')" = \
    "$HELPER_IDENTIFIER"
require_entitlement "$STAGING_APP" com.apple.security.app-sandbox
require_entitlement "$STAGING_APP" com.apple.security.files.user-selected.read-write
require_entitlement "$HELPER_APP" com.apple.security.app-sandbox
# The helper only opens the main app. It gets no file access of its own.
refuse_entitlement "$HELPER_APP" com.apple.security.files.user-selected.read-write
# Review refuses a store build that can attach a debugger to itself.
refuse_entitlement "$STAGING_APP" com.apple.security.get-task-allow
refuse_entitlement "$HELPER_APP" com.apple.security.get-task-allow
if plutil -extract MacToolsSettingsProtocolVersion raw "$MAIN_PLIST" >/dev/null 2>&1; then
    echo "The store copy still asks Mac Tools to manage it." >&2
    exit 1
fi

APP_PATH="$OUTPUT_DIR/ScreenWren.app"
PACKAGE_PATH="$OUTPUT_DIR/ScreenWren-$MAIN_VERSION.pkg"
rm -rf "$APP_PATH"
rm -f "$PACKAGE_PATH"

if [ -n "$INSTALLER_IDENTITY" ]; then
    STAGING_PACKAGE="$STAGING_DIR/ScreenWren-$MAIN_VERSION.pkg"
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
