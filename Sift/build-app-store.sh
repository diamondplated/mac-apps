#!/bin/sh
# Packages Sift for the Mac App Store: the same binaries as the direct build, signed
# again with the App Sandbox. Sift notices the sandbox when it runs (SiftCore's
# Distribution) and becomes the local-files edition, so no second compile is needed.
#
#   build-app-store.sh [--from APP] [--output DIR]
#
# Without --from it runs `build-app.sh --mac-tools-payload` first, which is the
# universal build. Everything that names an account comes from the environment and is
# never written to the repository:
#
#   SIFT_APP_STORE_IDENTITY            signing identity for the app (default: ad hoc)
#   SIFT_APP_STORE_INSTALLER_IDENTITY  installer identity; set it to get a .pkg
#   SIFT_APP_STORE_TEAM_ID             adds the application and team identifiers
#   SIFT_APP_STORE_PROFILE             provisioning profile to embed in the app
#   SIFT_APP_STORE_PREVIEW_PROFILE     provisioning profile to embed in the Quick Look extension
#
# An ad-hoc result proves the bundle's structure and entitlements only. It cannot be
# uploaded, and it should not be run: see docs/APP_STORE.md.
set -eu

PROJECT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
ENTITLEMENTS_DIR="$PROJECT_DIR/AppStore"
PB=/usr/libexec/PlistBuddy
# The store edition's own identifier. It cannot change once a build has been uploaded.
# The Quick Look extension's identifier has to begin with the app's.
STORE_IDENTIFIER=dev.blumhardt.sift
PREVIEW_IDENTIFIER=$STORE_IDENTIFIER.preview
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

IDENTITY=${SIFT_APP_STORE_IDENTITY:--}
INSTALLER_IDENTITY=${SIFT_APP_STORE_INSTALLER_IDENTITY:-}
TEAM_ID=${SIFT_APP_STORE_TEAM_ID:-}
APP_PROFILE=${SIFT_APP_STORE_PROFILE:-}
PREVIEW_PROFILE=${SIFT_APP_STORE_PREVIEW_PROFILE:-}

if [ "$IDENTITY" = "-" ] && [ -n "$INSTALLER_IDENTITY" ]; then
    echo "An installer package needs SIFT_APP_STORE_IDENTITY as well; an ad-hoc app cannot be uploaded." >&2
    exit 64
fi
case "$TEAM_ID" in
    *[!A-Z0-9]*)
        echo "SIFT_APP_STORE_TEAM_ID must be the ten-character team identifier." >&2
        exit 64
        ;;
esac
for profile in "$APP_PROFILE" "$PREVIEW_PROFILE"; do
    if [ -n "$profile" ] && [ ! -f "$profile" ]; then
        echo "Provisioning profile not found: $profile" >&2
        exit 66
    fi
done

if [ -z "$SOURCE_APP" ]; then
    "$PROJECT_DIR/build-app.sh" --mac-tools-payload >/dev/null
    SOURCE_APP="$PROJECT_DIR/dist/Sift.app"
fi
if [ ! -d "$SOURCE_APP" ]; then
    echo "Sift.app not found: $SOURCE_APP" >&2
    exit 66
fi
codesign --verify --deep --strict "$SOURCE_APP"

mkdir -p "$OUTPUT_DIR"
STAGING_DIR=$(mktemp -d "$OUTPUT_DIR/.sift-app-store.XXXXXX")
trap 'rm -rf "$STAGING_DIR"' EXIT INT TERM

STAGING_APP="$STAGING_DIR/Sift.app"
PREVIEW_APPEX="$STAGING_APP/Contents/PlugIns/SiftPreview.appex"
ENGINE_DYLIB="$STAGING_APP/Contents/Frameworks/libduckdb.dylib"
MAIN_PLIST="$STAGING_APP/Contents/Info.plist"
PREVIEW_PLIST="$PREVIEW_APPEX/Contents/Info.plist"
ditto "$SOURCE_APP" "$STAGING_APP"
test -d "$PREVIEW_APPEX"
test -f "$ENGINE_DYLIB"

# Its own identifier gives the store edition its own container and preferences, and keeps
# Mac Tools from treating it as the copy it manages.
plutil -replace CFBundleIdentifier -string "$STORE_IDENTIFIER" "$MAIN_PLIST"
plutil -replace CFBundleIdentifier -string "$PREVIEW_IDENTIFIER" "$PREVIEW_PLIST"
MAIN_IDENTIFIER=$(plutil -extract CFBundleIdentifier raw "$MAIN_PLIST")
PREVIEW_BUNDLE_IDENTIFIER=$(plutil -extract CFBundleIdentifier raw "$PREVIEW_PLIST")
test "$MAIN_IDENTIFIER" = "$STORE_IDENTIFIER"
test "$PREVIEW_BUNDLE_IDENTIFIER" = "$MAIN_IDENTIFIER.preview"
MAIN_VERSION=$(plutil -extract CFBundleShortVersionString raw "$MAIN_PLIST")
case "$MAIN_VERSION" in
    *[!A-Za-z0-9._-]*)
        echo "Unsupported version for package filename: $MAIN_VERSION" >&2
        exit 1
        ;;
esac

# The store edition cannot read a workbook: that goes through a DuckDB extension, and a
# Mac App Store app may not download one. So it must not offer itself in Finder's
# "Open With" for a file it is certain to refuse.
document_type_declared() {
    case "$(plutil -extract CFBundleDocumentTypes json -o - "$MAIN_PLIST")" in
        *"\"$1\""*) return 0 ;;
        *) return 1 ;;
    esac
}
drop_document_type() {
    group=0
    while "$PB" -c "Print :CFBundleDocumentTypes:$group:LSItemContentTypes" "$MAIN_PLIST" >/dev/null 2>&1; do
        index=0
        while value=$("$PB" -c "Print :CFBundleDocumentTypes:$group:LSItemContentTypes:$index" "$MAIN_PLIST" 2>/dev/null); do
            if [ "$value" = "$1" ]; then
                "$PB" -c "Delete :CFBundleDocumentTypes:$group:LSItemContentTypes:$index" "$MAIN_PLIST"
                return 0
            fi
            index=$((index + 1))
        done
        group=$((group + 1))
    done
    echo "The direct build no longer declares $1; update build-app-store.sh." >&2
    exit 1
}
for uti in org.openxmlformats.spreadsheetml.sheet.macroenabled org.openxmlformats.spreadsheetml.sheet; do
    drop_document_type "$uti"
    if document_type_declared "$uti"; then
        echo "The store copy still offers to open $uti." >&2
        exit 1
    fi
done

# App Store Connect refuses a Mac app without a category.
plutil -extract LSApplicationCategoryType raw "$MAIN_PLIST" >/dev/null
# What the app reads that Apple asks a reason for, and the statement that it collects nothing.
cp "$ENTITLEMENTS_DIR/PrivacyInfo.xcprivacy" "$STAGING_APP/Contents/Resources/PrivacyInfo.xcprivacy"
plutil -lint "$MAIN_PLIST" "$PREVIEW_PLIST" "$STAGING_APP/Contents/Resources/PrivacyInfo.xcprivacy" >/dev/null
# App Store Connect refuses a bundle inside the app that has no display name (90360).
for plist in "$MAIN_PLIST" "$PREVIEW_PLIST"; do
    if ! plutil -extract CFBundleDisplayName raw "$plist" >/dev/null 2>&1; then
        echo "$plist has no CFBundleDisplayName." >&2
        exit 1
    fi
done

# A profile kept private on this Mac must not stay private in the app: the installer
# hands every file to root, and a file only root can read stops the signature being
# checked when someone else runs the app (90255).
if [ -n "$APP_PROFILE" ]; then
    install -m 644 "$APP_PROFILE" "$STAGING_APP/Contents/embedded.provisionprofile"
fi
if [ -n "$PREVIEW_PROFILE" ]; then
    install -m 644 "$PREVIEW_PROFILE" "$PREVIEW_APPEX/Contents/embedded.provisionprofile"
fi
UNREADABLE=$(find "$STAGING_APP" ! -perm -o+r)
if [ -n "$UNREADABLE" ]; then
    echo "Files in the app that only their owner can read:" >&2
    echo "$UNREADABLE" >&2
    exit 1
fi

# The committed entitlements name no account. A team identifier, when given, is added
# to a staged copy so the signature carries the identifiers a provisioning profile expects.
MAIN_ENTITLEMENTS="$STAGING_DIR/Sift.entitlements"
PREVIEW_ENTITLEMENTS="$STAGING_DIR/SiftPreview.entitlements"
cp "$ENTITLEMENTS_DIR/Sift.entitlements" "$MAIN_ENTITLEMENTS"
cp "$ENTITLEMENTS_DIR/SiftPreview.entitlements" "$PREVIEW_ENTITLEMENTS"
if [ -n "$TEAM_ID" ]; then
    "$PB" \
        -c "Add :com.apple.application-identifier string $TEAM_ID.$MAIN_IDENTIFIER" \
        -c "Add :com.apple.developer.team-identifier string $TEAM_ID" \
        "$MAIN_ENTITLEMENTS" >/dev/null
    "$PB" \
        -c "Add :com.apple.application-identifier string $TEAM_ID.$PREVIEW_BUNDLE_IDENTIFIER" \
        -c "Add :com.apple.developer.team-identifier string $TEAM_ID" \
        "$PREVIEW_ENTITLEMENTS" >/dev/null
fi
plutil -lint "$MAIN_ENTITLEMENTS" "$PREVIEW_ENTITLEMENTS" >/dev/null

# With no second argument the code is signed without entitlements, which is right for a
# library: it runs with the entitlements of whatever loads it.
sign_code() {
    target=$1
    entitlements=${2:-}

    if [ "$IDENTITY" = "-" ]; then
        set -- --force --options runtime --sign - --timestamp=none
    else
        set -- --force --options runtime --sign "$IDENTITY" --timestamp
    fi
    if [ -n "$entitlements" ]; then
        set -- "$@" --entitlements "$entitlements"
    fi
    codesign "$@" "$target"
}

# Inside out, and never with --deep: the engine library first, then the extension with
# its own entitlements, then the app. The direct build turns library validation off for
# the extension because its engine is signed by nobody in particular. Here all three
# carry one identity, so validation stays on and nothing asks for an exception.
sign_code "$ENGINE_DYLIB"
sign_code "$PREVIEW_APPEX" "$PREVIEW_ENTITLEMENTS"
sign_code "$STAGING_APP" "$MAIN_ENTITLEMENTS"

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

codesign --verify --strict --verbose=2 "$PREVIEW_APPEX"
codesign --verify --deep --strict --verbose=2 "$STAGING_APP"
test "$(codesign -dv --verbose=4 "$STAGING_APP" 2>&1 | sed -n 's/^Identifier=//p')" = \
    "$MAIN_IDENTIFIER"
test "$(codesign -dv --verbose=4 "$PREVIEW_APPEX" 2>&1 | sed -n 's/^Identifier=//p')" = \
    "$PREVIEW_BUNDLE_IDENTIFIER"
require_entitlement "$STAGING_APP" com.apple.security.app-sandbox
require_entitlement "$STAGING_APP" com.apple.security.files.user-selected.read-write
require_entitlement "$PREVIEW_APPEX" com.apple.security.app-sandbox
require_entitlement "$PREVIEW_APPEX" com.apple.security.files.user-selected.read-only
# A preview only ever reads the one file Finder hands it.
refuse_entitlement "$PREVIEW_APPEX" com.apple.security.files.user-selected.read-write
for bundle in "$STAGING_APP" "$PREVIEW_APPEX"; do
    # Review refuses a store build that can attach a debugger to itself.
    refuse_entitlement "$bundle" com.apple.security.get-task-allow
    # One identity signs everything, so nothing needs library validation switched off.
    refuse_entitlement "$bundle" com.apple.security.cs.disable-library-validation
    # The store edition opens files on this Mac only. Without these the system itself
    # refuses a connection, whatever the code above it tries.
    refuse_entitlement "$bundle" com.apple.security.network.client
    refuse_entitlement "$bundle" com.apple.security.network.server
done

APP_PATH="$OUTPUT_DIR/Sift.app"
PACKAGE_PATH="$OUTPUT_DIR/Sift-$MAIN_VERSION.pkg"
rm -rf "$APP_PATH"
rm -f "$PACKAGE_PATH"

if [ -n "$INSTALLER_IDENTITY" ]; then
    STAGING_PACKAGE="$STAGING_DIR/Sift-$MAIN_VERSION.pkg"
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
