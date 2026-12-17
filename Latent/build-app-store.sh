#!/bin/sh
# Packages Latent for the Mac App Store: the same binary as the direct build, signed
# again for the App Sandbox. The app notices the sandbox at launch and switches to
# security-scoped bookmarks and a permission prompt for folders it was not given, so no
# second compile is needed.
#
#   build-app-store.sh [--from APP] [--output DIR]
#
# Without --from it runs scripts/build_app.sh --mac-tools-payload first: Apple silicon,
# no model weights. Everything that names an account comes from the environment and is
# never written to the repository:
#
#   LATENT_APP_STORE_IDENTITY            signing identity for the app (default: ad hoc)
#   LATENT_APP_STORE_INSTALLER_IDENTITY  installer identity; set it to get a .pkg
#   LATENT_APP_STORE_TEAM_ID             team identifier: adds the application and team
#                                        identifiers a provisioning profile expects
#   LATENT_APP_STORE_PROFILE             provisioning profile to embed in the app
#   LATENT_APP_STORE_PREVIEW_PROFILE     provisioning profile to embed in the Quick Look
#                                        extension
#
# An ad-hoc result proves the bundle's structure and entitlements only. It cannot be
# uploaded and it should not be run: see docs/APP_STORE.md.
set -eu

PROJECT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
# The store edition's own identifier. It cannot change once a build has been uploaded.
# The extension's must begin with the app's.
STORE_IDENTIFIER=dev.blumhardt.latent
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

IDENTITY=${LATENT_APP_STORE_IDENTITY:--}
INSTALLER_IDENTITY=${LATENT_APP_STORE_INSTALLER_IDENTITY:-}
TEAM_ID=${LATENT_APP_STORE_TEAM_ID:-}
APP_PROFILE=${LATENT_APP_STORE_PROFILE:-}
PREVIEW_PROFILE=${LATENT_APP_STORE_PREVIEW_PROFILE:-}

if [ "$IDENTITY" = "-" ] && [ -n "$INSTALLER_IDENTITY" ]; then
    echo "An installer package needs LATENT_APP_STORE_IDENTITY as well; an ad-hoc app cannot be uploaded." >&2
    exit 64
fi
case "$TEAM_ID" in
    *[!A-Z0-9]*)
        echo "LATENT_APP_STORE_TEAM_ID must be the ten-character team identifier." >&2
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
    "$PROJECT_DIR/scripts/build_app.sh" --mac-tools-payload >/dev/null
    SOURCE_APP="$PROJECT_DIR/dist/Latent.app"
fi
if [ ! -d "$SOURCE_APP" ]; then
    echo "Latent.app not found: $SOURCE_APP" >&2
    exit 66
fi
# Model weights are third-party, and which of them may be sold inside an app is not
# settled: see docs/APP_STORE.md. Until it is, a build that carries any is refused
# rather than packaged by accident from a developer's own models folder.
for resource in Models Tokenizer; do
    if [ -e "$SOURCE_APP/Contents/Resources/$resource" ]; then
        echo "$SOURCE_APP bundles $resource. The store edition ships no model weights; build with scripts/build_app.sh --mac-tools-payload." >&2
        exit 65
    fi
done
codesign --verify --deep --strict "$SOURCE_APP"

mkdir -p "$OUTPUT_DIR"
STAGING_DIR=$(mktemp -d "$OUTPUT_DIR/.latent-app-store.XXXXXX")
trap 'rm -rf "$STAGING_DIR"' EXIT INT TERM

STAGING_APP="$STAGING_DIR/Latent.app"
PREVIEW_APPEX="$STAGING_APP/Contents/PlugIns/LatentPreview.appex"
MAIN_PLIST="$STAGING_APP/Contents/Info.plist"
PREVIEW_PLIST="$PREVIEW_APPEX/Contents/Info.plist"
ditto "$SOURCE_APP" "$STAGING_APP"
test -d "$PREVIEW_APPEX"

# Its own identifier gives the store edition its own container, preferences and Quick
# Look extension, and keeps Mac Tools from treating it as the copy it manages.
plutil -replace CFBundleIdentifier -string "$STORE_IDENTIFIER" "$MAIN_PLIST"
plutil -replace CFBundleIdentifier -string "$STORE_IDENTIFIER.preview" "$PREVIEW_PLIST"
MAIN_IDENTIFIER=$(plutil -extract CFBundleIdentifier raw "$MAIN_PLIST")
PREVIEW_IDENTIFIER=$(plutil -extract CFBundleIdentifier raw "$PREVIEW_PLIST")
test "$MAIN_IDENTIFIER" = "$STORE_IDENTIFIER"
test "$PREVIEW_IDENTIFIER" = "$MAIN_IDENTIFIER.preview"
MAIN_VERSION=$(plutil -extract CFBundleShortVersionString raw "$MAIN_PLIST")
case "$MAIN_VERSION" in
    *[!A-Za-z0-9._-]*)
        echo "Unsupported version for package filename: $MAIN_VERSION" >&2
        exit 1
        ;;
esac
# App Store Connect refuses an extension whose version differs from its app's.
test "$(plutil -extract CFBundleShortVersionString raw "$PREVIEW_PLIST")" = "$MAIN_VERSION"
test "$(plutil -extract CFBundleVersion raw "$PREVIEW_PLIST")" = "$(plutil -extract CFBundleVersion raw "$MAIN_PLIST")"

# The store copy stands alone.
if plutil -extract MacToolsSettingsProtocolVersion raw "$MAIN_PLIST" >/dev/null 2>&1; then
    plutil -remove MacToolsSettingsProtocolVersion "$MAIN_PLIST"
fi
# App Store Connect refuses a Mac app without a category, and the phone companion's
# local network prompt needs its explanation.
plutil -extract LSApplicationCategoryType raw "$MAIN_PLIST" >/dev/null
test -n "$(plutil -extract NSLocalNetworkUsageDescription raw "$MAIN_PLIST")"
plutil -lint "$MAIN_PLIST" "$PREVIEW_PLIST" >/dev/null

# The Float16 pipeline is Apple silicon only. An upload that is not universal is
# reported to need macOS 12 or later as its minimum; the first upload will confirm it.
lipo "$STAGING_APP/Contents/MacOS/Latent" -verify_arch arm64
if ! lipo "$STAGING_APP/Contents/MacOS/Latent" -verify_arch x86_64 >/dev/null 2>&1; then
    MINIMUM_SYSTEM=$(plutil -extract LSMinimumSystemVersion raw "$MAIN_PLIST")
    if [ "${MINIMUM_SYSTEM%%.*}" -lt 12 ]; then
        echo "An Apple silicon only build needs LSMinimumSystemVersion 12 or later, not $MINIMUM_SYSTEM." >&2
        exit 1
    fi
fi

if [ -n "$APP_PROFILE" ]; then
    install -m 644 "$APP_PROFILE" "$STAGING_APP/Contents/embedded.provisionprofile"
fi
if [ -n "$PREVIEW_PROFILE" ]; then
    install -m 644 "$PREVIEW_PROFILE" "$PREVIEW_APPEX/Contents/embedded.provisionprofile"
fi

# The committed entitlements name no account. The identifiers a provisioning profile
# expects are added to staged copies when a team is given.
MAIN_ENTITLEMENTS="$STAGING_DIR/Latent.entitlements"
PREVIEW_ENTITLEMENTS="$STAGING_DIR/LatentPreview.entitlements"
cp "$PROJECT_DIR/AppStore/Latent.entitlements" "$MAIN_ENTITLEMENTS"
cp "$PROJECT_DIR/QuickLookExtension/LatentPreview.entitlements" "$PREVIEW_ENTITLEMENTS"
if [ -n "$TEAM_ID" ]; then
    /usr/libexec/PlistBuddy \
        -c "Add :com.apple.application-identifier string $TEAM_ID.$MAIN_IDENTIFIER" \
        -c "Add :com.apple.developer.team-identifier string $TEAM_ID" \
        "$MAIN_ENTITLEMENTS" >/dev/null
    /usr/libexec/PlistBuddy \
        -c "Add :com.apple.application-identifier string $TEAM_ID.$PREVIEW_IDENTIFIER" \
        -c "Add :com.apple.developer.team-identifier string $TEAM_ID" \
        "$PREVIEW_ENTITLEMENTS" >/dev/null
fi
plutil -lint "$MAIN_ENTITLEMENTS" "$PREVIEW_ENTITLEMENTS" >/dev/null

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
# the extension carries its own, narrower entitlements.
sign_bundle "$PREVIEW_APPEX" "$PREVIEW_ENTITLEMENTS"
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

codesign --verify --strict --verbose=2 "$PREVIEW_APPEX"
codesign --verify --deep --strict --verbose=2 "$STAGING_APP"
test "$(codesign -dv --verbose=4 "$STAGING_APP" 2>&1 | sed -n 's/^Identifier=//p')" = \
    "$MAIN_IDENTIFIER"
test "$(codesign -dv --verbose=4 "$PREVIEW_APPEX" 2>&1 | sed -n 's/^Identifier=//p')" = \
    "$PREVIEW_IDENTIFIER"
require_entitlement "$STAGING_APP" com.apple.security.app-sandbox
require_entitlement "$STAGING_APP" com.apple.security.files.user-selected.read-write
require_entitlement "$STAGING_APP" com.apple.security.files.bookmarks.app-scope
require_entitlement "$STAGING_APP" com.apple.security.network.server
require_entitlement "$STAGING_APP" com.apple.security.network.client
require_entitlement "$PREVIEW_APPEX" com.apple.security.app-sandbox
require_entitlement "$PREVIEW_APPEX" com.apple.security.files.user-selected.read-only
# The extension previews a file and nothing more: no writing, no network.
refuse_entitlement "$PREVIEW_APPEX" com.apple.security.files.user-selected.read-write
refuse_entitlement "$PREVIEW_APPEX" com.apple.security.network
for bundle in "$STAGING_APP" "$PREVIEW_APPEX"; do
    # Review refuses temporary exceptions, and a store build that can attach a
    # debugger to itself.
    refuse_entitlement "$bundle" temporary-exception
    refuse_entitlement "$bundle" com.apple.security.get-task-allow
done
for resource in Models Tokenizer; do
    test ! -e "$STAGING_APP/Contents/Resources/$resource"
done

APP_PATH="$OUTPUT_DIR/Latent.app"
PACKAGE_PATH="$OUTPUT_DIR/Latent-$MAIN_VERSION.pkg"
rm -rf "$APP_PATH"
rm -f "$PACKAGE_PATH"

if [ -n "$INSTALLER_IDENTITY" ]; then
    STAGING_PACKAGE="$STAGING_DIR/Latent-$MAIN_VERSION.pkg"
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
