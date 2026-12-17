#!/bin/sh
# Packages RightHere for the Mac App Store: the same two binaries as the direct build,
# signed again for the App Sandbox with no temporary exceptions. The app and its Finder
# extension find the app group this script writes into their Info.plists and switch to
# the store edition's behaviour, so no second compile is needed.
#
#   build-app-store.sh [--from APP] [--output DIR]
#
# Without --from it runs build-app.sh first. Everything that names an account comes
# from the environment and is never written to the repository:
#
#   RIGHTHERE_APP_STORE_IDENTITY            signing identity for the app (default: ad hoc)
#   RIGHTHERE_APP_STORE_INSTALLER_IDENTITY  installer identity; set it to get a .pkg
#   RIGHTHERE_APP_STORE_TEAM_ID             team identifier: names the app group and adds
#                                           the application and team identifiers
#   RIGHTHERE_APP_STORE_PROFILE             provisioning profile to embed in the app
#   RIGHTHERE_APP_STORE_FINDER_PROFILE      provisioning profile to embed in the extension
#
# An ad-hoc result proves the bundle's structure and entitlements only. Its app group has
# a placeholder team, it cannot be uploaded, and it should not be run: see docs/APP_STORE.md.
set -eu

PROJECT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
ENTITLEMENTS_DIR="$PROJECT_DIR/AppStore"
# The store edition's own identifier. It must match StoreEdition.bundleIdentifier, and it
# cannot change once a build has been uploaded. The extension's must begin with the app's.
STORE_IDENTIFIER=dev.blumhardt.righthere
PLACEHOLDER_TEAM=0000000000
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

IDENTITY=${RIGHTHERE_APP_STORE_IDENTITY:--}
INSTALLER_IDENTITY=${RIGHTHERE_APP_STORE_INSTALLER_IDENTITY:-}
TEAM_ID=${RIGHTHERE_APP_STORE_TEAM_ID:-}
APP_PROFILE=${RIGHTHERE_APP_STORE_PROFILE:-}
FINDER_PROFILE=${RIGHTHERE_APP_STORE_FINDER_PROFILE:-}

if [ "$IDENTITY" = "-" ] && [ -n "$INSTALLER_IDENTITY" ]; then
    echo "An installer package needs RIGHTHERE_APP_STORE_IDENTITY as well; an ad-hoc app cannot be uploaded." >&2
    exit 64
fi
case "$TEAM_ID" in
    *[!A-Z0-9]*)
        echo "RIGHTHERE_APP_STORE_TEAM_ID must be the ten-character team identifier." >&2
        exit 64
        ;;
esac
# The app and the extension only meet in the app group, and a group macOS accepts
# without registration starts with the team identifier. A real signature needs the real one.
if [ "$IDENTITY" != "-" ] && [ -z "$TEAM_ID" ]; then
    echo "A signed store build needs RIGHTHERE_APP_STORE_TEAM_ID: it names the app group the app and the extension share." >&2
    exit 64
fi
for profile in "$APP_PROFILE" "$FINDER_PROFILE"; do
    if [ -n "$profile" ] && [ ! -f "$profile" ]; then
        echo "Provisioning profile not found: $profile" >&2
        exit 66
    fi
done

if [ -z "$SOURCE_APP" ]; then
    "$PROJECT_DIR/build-app.sh" >/dev/null
    SOURCE_APP="$PROJECT_DIR/dist/RightHere.app"
fi
if [ ! -d "$SOURCE_APP" ]; then
    echo "RightHere.app not found: $SOURCE_APP" >&2
    exit 66
fi
codesign --verify --deep --strict "$SOURCE_APP"

mkdir -p "$OUTPUT_DIR"
STAGING_DIR=$(mktemp -d "$OUTPUT_DIR/.righthere-app-store.XXXXXX")
trap 'rm -rf "$STAGING_DIR"' EXIT INT TERM

STAGING_APP="$STAGING_DIR/RightHere.app"
FINDER_APPEX="$STAGING_APP/Contents/PlugIns/RightHereFinder.appex"
MAIN_PLIST="$STAGING_APP/Contents/Info.plist"
FINDER_PLIST="$FINDER_APPEX/Contents/Info.plist"
ditto "$SOURCE_APP" "$STAGING_APP"
test -d "$FINDER_APPEX"

# Its own identifier gives the store edition its own container, preferences and Finder
# extension, and keeps Mac Tools from treating it as the copy it manages.
grep -qF "\"$STORE_IDENTIFIER\"" "$PROJECT_DIR/Sources/RightHereCore/StoreEdition.swift"
plutil -replace CFBundleIdentifier -string "$STORE_IDENTIFIER" "$MAIN_PLIST"
plutil -replace CFBundleIdentifier -string "$STORE_IDENTIFIER.finder" "$FINDER_PLIST"
MAIN_IDENTIFIER=$(plutil -extract CFBundleIdentifier raw "$MAIN_PLIST")
FINDER_IDENTIFIER=$(plutil -extract CFBundleIdentifier raw "$FINDER_PLIST")
test "$MAIN_IDENTIFIER" = "$STORE_IDENTIFIER"
test "$FINDER_IDENTIFIER" = "$MAIN_IDENTIFIER.finder"
MAIN_VERSION=$(plutil -extract CFBundleShortVersionString raw "$MAIN_PLIST")
case "$MAIN_VERSION" in
    *[!A-Za-z0-9._-]*)
        echo "Unsupported version for package filename: $MAIN_VERSION" >&2
        exit 1
        ;;
esac
# App Store Connect refuses an extension whose version differs from its app's.
test "$(plutil -extract CFBundleShortVersionString raw "$FINDER_PLIST")" = "$MAIN_VERSION"
test "$(plutil -extract CFBundleVersion raw "$FINDER_PLIST")" = "$(plutil -extract CFBundleVersion raw "$MAIN_PLIST")"

# The app group is the store edition's switch: both processes read this key, keep the
# settings and the folder list in the group, and the extension stops registering "/".
APP_GROUP="${TEAM_ID:-$PLACEHOLDER_TEAM}.$STORE_IDENTIFIER"
grep -qF '"RightHereAppGroup"' "$PROJECT_DIR/Sources/RightHereCore/StoreEdition.swift"
plutil -replace RightHereAppGroup -string "$APP_GROUP" "$MAIN_PLIST"
plutil -replace RightHereAppGroup -string "$APP_GROUP" "$FINDER_PLIST"

# The store copy stands alone. Without this key Mac Tools does not start its settings
# helper, which the store copy refuses anyway.
if plutil -extract MacToolsSettingsProtocolVersion raw "$MAIN_PLIST" >/dev/null 2>&1; then
    plutil -remove MacToolsSettingsProtocolVersion "$MAIN_PLIST"
fi
# The direct build is a window without a Dock icon. The store edition is where the user
# chooses folders and settings, so it is an ordinary app.
if plutil -extract LSUIElement raw "$MAIN_PLIST" >/dev/null 2>&1; then
    plutil -remove LSUIElement "$MAIN_PLIST"
fi
# App Store Connect refuses a Mac app without a category.
plutil -extract LSApplicationCategoryType raw "$MAIN_PLIST" >/dev/null
plutil -lint "$MAIN_PLIST" "$FINDER_PLIST" >/dev/null

if [ -n "$APP_PROFILE" ]; then
    install -m 644 "$APP_PROFILE" "$STAGING_APP/Contents/embedded.provisionprofile"
fi
if [ -n "$FINDER_PROFILE" ]; then
    install -m 644 "$FINDER_PROFILE" "$FINDER_APPEX/Contents/embedded.provisionprofile"
fi

# The committed entitlements name no account. The app group, and the identifiers a
# provisioning profile expects when a team is given, are added to staged copies.
MAIN_ENTITLEMENTS="$STAGING_DIR/RightHere.entitlements"
FINDER_ENTITLEMENTS="$STAGING_DIR/RightHereFinder.entitlements"
cp "$ENTITLEMENTS_DIR/RightHere.entitlements" "$MAIN_ENTITLEMENTS"
cp "$ENTITLEMENTS_DIR/RightHereFinder.entitlements" "$FINDER_ENTITLEMENTS"
for entitlements in "$MAIN_ENTITLEMENTS" "$FINDER_ENTITLEMENTS"; do
    /usr/libexec/PlistBuddy \
        -c "Add :com.apple.security.application-groups array" \
        -c "Add :com.apple.security.application-groups:0 string $APP_GROUP" \
        "$entitlements" >/dev/null
done
if [ -n "$TEAM_ID" ]; then
    /usr/libexec/PlistBuddy \
        -c "Add :com.apple.application-identifier string $TEAM_ID.$MAIN_IDENTIFIER" \
        -c "Add :com.apple.developer.team-identifier string $TEAM_ID" \
        "$MAIN_ENTITLEMENTS" >/dev/null
    /usr/libexec/PlistBuddy \
        -c "Add :com.apple.application-identifier string $TEAM_ID.$FINDER_IDENTIFIER" \
        -c "Add :com.apple.developer.team-identifier string $TEAM_ID" \
        "$FINDER_ENTITLEMENTS" >/dev/null
fi
plutil -lint "$MAIN_ENTITLEMENTS" "$FINDER_ENTITLEMENTS" >/dev/null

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
# the extension carries its own entitlements.
sign_bundle "$FINDER_APPEX" "$FINDER_ENTITLEMENTS"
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
        *"$2"*)
            echo "$1 must not carry a $2 entitlement." >&2
            exit 1
            ;;
    esac
}

require_app_group() {
    case "$(signed_entitlements "$1")" in
        *"\"com.apple.security.application-groups\":[\"$APP_GROUP\"]"*) ;;
        *)
            echo "$1 is not in the app group $APP_GROUP alone." >&2
            exit 1
            ;;
    esac
}

codesign --verify --strict --verbose=2 "$FINDER_APPEX"
codesign --verify --deep --strict --verbose=2 "$STAGING_APP"
test "$(codesign -dv --verbose=4 "$STAGING_APP" 2>&1 | sed -n 's/^Identifier=//p')" = \
    "$MAIN_IDENTIFIER"
test "$(codesign -dv --verbose=4 "$FINDER_APPEX" 2>&1 | sed -n 's/^Identifier=//p')" = \
    "$FINDER_IDENTIFIER"
for bundle in "$STAGING_APP" "$FINDER_APPEX"; do
    require_entitlement "$bundle" com.apple.security.app-sandbox
    require_entitlement "$bundle" com.apple.security.files.user-selected.read-write
    require_entitlement "$bundle" com.apple.security.files.bookmarks.app-scope
    require_app_group "$bundle"
    # The direct build's extension reaches /Users and /Volumes through temporary
    # exceptions. Review refuses those, and a store build that can attach a debugger to itself.
    refuse_entitlement "$bundle" temporary-exception
    refuse_entitlement "$bundle" com.apple.security.get-task-allow
done
test "$(plutil -extract RightHereAppGroup raw "$MAIN_PLIST")" = "$APP_GROUP"
test "$(plutil -extract RightHereAppGroup raw "$FINDER_PLIST")" = "$APP_GROUP"
if plutil -extract MacToolsSettingsProtocolVersion raw "$MAIN_PLIST" >/dev/null 2>&1; then
    echo "The store copy still asks Mac Tools to manage it." >&2
    exit 1
fi

APP_PATH="$OUTPUT_DIR/RightHere.app"
PACKAGE_PATH="$OUTPUT_DIR/RightHere-$MAIN_VERSION.pkg"
rm -rf "$APP_PATH"
rm -f "$PACKAGE_PATH"

if [ -n "$INSTALLER_IDENTITY" ]; then
    STAGING_PACKAGE="$STAGING_DIR/RightHere-$MAIN_VERSION.pkg"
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
