#!/bin/bash
set -euo pipefail

PROJECT_DIR=$(cd -- "$(dirname -- "$0")" && pwd)
BUILD=1
case "${1:-}" in
    '') [ "$#" -eq 0 ] || exit 64 ;;
    --no-build) [ "$#" -eq 1 ] || exit 64; BUILD=0 ;;
    *) echo "Usage: $0 [--no-build]" >&2; exit 64 ;;
esac
for script in build-app.sh install-app.sh verify.sh DockPeek/build_app.sh ScrollSplit/build-app.sh LinkRoutes/build-app.sh StayLit/build-app.sh MixBar/build-app.sh RightHere/build-app.sh Latent/scripts/build_app.sh Sift/build-app.sh Sift/scripts/fetch-duckdb.sh scripts/release.sh scripts/check-signing.sh; do
    bash -n "$PROJECT_DIR/$script"
done
for script in build-app.sh build-app-store.sh install-app.sh qa.sh; do
    sh -n "$PROJECT_DIR/ScreenWren/$script"
done
sh -n "$PROJECT_DIR/scripts/verify-login.sh" "$PROJECT_DIR/scripts/install-login-check.sh"
"$PROJECT_DIR/scripts/verify-login.sh" --self-test
python3 "$PROJECT_DIR/scripts/compare-bundles.py" --self-test
"$PROJECT_DIR/scripts/check-signing.sh" --self-test
python3 "$PROJECT_DIR/scripts/verify-release-draft.py" --self-test
for package in "$PROJECT_DIR/DockPeek" "$PROJECT_DIR/ScreenWren" "$PROJECT_DIR/ScrollSplit" "$PROJECT_DIR/LinkRoutes" "$PROJECT_DIR/StayLit" "$PROJECT_DIR/MixBar" "$PROJECT_DIR/RightHere" "$PROJECT_DIR/MacTools"; do
    swift test --package-path "$package" --parallel
done
if [ "$BUILD" = 1 ]; then "$PROJECT_DIR/build-app.sh"; fi

APP="$PROJECT_DIR/dist/Mac Tools.app"
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
for component in "$SPARKLE" "$SPARKLE/Versions/B/Updater.app" "$SPARKLE/Versions/B/XPCServices/Installer.xpc" "$SPARKLE/Versions/B/XPCServices/Downloader.xpc" "$SPARKLE/Versions/B/Autoupdate"; do
    codesign --verify --deep --strict "$component"
done
for binary in "$SPARKLE/Sparkle" "$SPARKLE/Versions/B/Autoupdate" "$SPARKLE/Versions/B/Updater.app/Contents/MacOS/Updater" "$SPARKLE/Versions/B/XPCServices/Installer.xpc/Contents/MacOS/Installer" "$SPARKLE/Versions/B/XPCServices/Downloader.xpc/Contents/MacOS/Downloader"; do
    for architecture in arm64 x86_64; do lipo "$binary" -verify_arch "$architecture"; done
done
otool -L "$APP/Contents/MacOS/MacTools" | grep -F '@rpath/Sparkle.framework/' >/dev/null
otool -l "$APP/Contents/MacOS/MacTools" | grep -F '@executable_path/../Frameworks' >/dev/null
PLIST="$APP/Contents/Info.plist"
plutil -lint "$PLIST" >/dev/null
test "$(plutil -extract CFBundleIdentifier raw "$PLIST")" = com.andrew.mactools
test "$(plutil -extract CFBundleExecutable raw "$PLIST")" = MacTools
test "$(plutil -extract LSMinimumSystemVersion raw "$PLIST")" = 14.0
codesign --verify --deep --strict "$APP"
for name in MacTools DockPeek ScreenWren ScreenWrenLoginItem ScrollSplit LinkRoutes StayLit MixBar RightHere Latent Sift; do
    # Latent is Apple silicon only (Float16 pipeline); Mac Tools refuses it on Intel.
    architectures="arm64 x86_64"
    case "$name" in
        MacTools) bundle="$APP"; identifier=com.andrew.mactools; minimum=14.0 ;;
        DockPeek) bundle="$APP/Contents/Resources/Applications/DockPeek.app"; identifier=com.andrew.dockpeek; minimum=14.0 ;;
        ScreenWren) bundle="$APP/Contents/Resources/Applications/ScreenWren.app"; identifier=io.github.diamondplated.ScreenWren; minimum=26.0 ;;
        ScrollSplit) bundle="$APP/Contents/Resources/Applications/ScrollSplit.app"; identifier=com.andrew.scrollsplit; minimum=14.0 ;;
        LinkRoutes) bundle="$APP/Contents/Resources/Applications/LinkRoutes.app"; identifier=com.andrew.linkroutes; minimum=14.0 ;;
        StayLit) bundle="$APP/Contents/Resources/Applications/StayLit.app"; identifier=com.andrew.staylit; minimum=14.0 ;;
        MixBar) bundle="$APP/Contents/Resources/Applications/MixBar.app"; identifier=com.andrew.mixbar; minimum=14.0 ;;
        RightHere) bundle="$APP/Contents/Resources/Applications/RightHere.app"; identifier=com.andrew.righthere; minimum=14.0 ;;
        Latent) bundle="$APP/Contents/Resources/Applications/Latent.app"; identifier=com.diamondplated.latent; minimum=14.0; architectures=arm64 ;;
        Sift) bundle="$APP/Contents/Resources/Applications/Sift.app"; identifier=io.github.diamondplated.sift; minimum=14.0 ;;
        ScreenWrenLoginItem) bundle="$APP/Contents/Resources/Applications/ScreenWren.app/Contents/Library/LoginItems/ScreenWrenLoginItem.app"; identifier=io.github.diamondplated.ScreenWren.LoginItem; minimum=26.0 ;;
    esac
    test -x "$bundle/Contents/MacOS/$name"
    test "$(plutil -extract CFBundleIdentifier raw "$bundle/Contents/Info.plist")" = "$identifier"
    test "$(plutil -extract LSMinimumSystemVersion raw "$bundle/Contents/Info.plist")" = "$minimum"
    codesign --verify --deep --strict "$bundle"
    "$PROJECT_DIR/scripts/check-signing.sh" "$bundle"
    for architecture in $architectures; do
        lipo "$bundle/Contents/MacOS/$name" -verify_arch "$architecture"
        binary_minimum=$(xcrun vtool -arch "$architecture" -show-build "$bundle/Contents/MacOS/$name" | awk '$1 == "minos" { print $2 }')
        test "$binary_minimum" = "$minimum"
    done
done
for name in ScreenWren ScrollSplit LinkRoutes StayLit MixBar RightHere; do
    "$APP/Contents/Resources/Applications/$name.app/Contents/MacOS/$name" --self-check
done
# RightHere's Finder extension keeps its own signature and its sandbox inside Mac Tools,
# and MixBar keeps the entitlement its audio taps need. Embedding must not strip either.
APPEX="$APP/Contents/Resources/Applications/RightHere.app/Contents/PlugIns/RightHereFinder.appex"
test "$(plutil -extract CFBundleIdentifier raw "$APPEX/Contents/Info.plist")" = com.andrew.righthere.finder
codesign --verify --strict "$APPEX"
"$PROJECT_DIR/scripts/check-signing.sh" "$APPEX"
for architecture in arm64 x86_64; do lipo "$APPEX/Contents/MacOS/RightHereFinder" -verify_arch "$architecture"; done
require_entitlement() {
    local entitlements
    entitlements=$(codesign --display --entitlements - --xml "$1" 2>/dev/null | plutil -convert json -o - - 2>/dev/null || true)
    case "$entitlements" in
        *"\"$2\":true"*) ;;
        *) echo "$1 is missing the $2 entitlement." >&2; exit 1 ;;
    esac
}
require_entitlement "$APPEX" com.apple.security.app-sandbox
require_entitlement "$APP/Contents/Resources/Applications/MixBar.app" com.apple.security.device.audio-input
# MixBar's App Store edition is the same binary signed again for the sandbox. Check its
# structure only: running an ad-hoc sandboxed copy here would create MixBar's container
# and ask for audio access under a throwaway signature.
sh -n "$PROJECT_DIR/MixBar/build-app-store.sh"
MIXBAR_STORE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/mixbar-store.XXXXXX")
"$PROJECT_DIR/MixBar/build-app-store.sh" --from "$APP/Contents/Resources/Applications/MixBar.app" --output "$MIXBAR_STORE_DIR" >/dev/null
MIXBAR_STORE_APP="$MIXBAR_STORE_DIR/MixBar.app"
codesign --verify --strict "$MIXBAR_STORE_APP"
"$PROJECT_DIR/scripts/check-signing.sh" "$MIXBAR_STORE_APP"
require_entitlement "$MIXBAR_STORE_APP" com.apple.security.app-sandbox
require_entitlement "$MIXBAR_STORE_APP" com.apple.security.device.audio-input
test "$(plutil -extract CFBundleIdentifier raw "$MIXBAR_STORE_APP/Contents/Info.plist")" = dev.blumhardt.mixbar
test "$(plutil -extract LSMinimumSystemVersion raw "$MIXBAR_STORE_APP/Contents/Info.plist")" = 14.2
test "$(plutil -extract LSApplicationCategoryType raw "$MIXBAR_STORE_APP/Contents/Info.plist")" = public.app-category.music
if plutil -extract MacToolsSettingsProtocolVersion raw "$MIXBAR_STORE_APP/Contents/Info.plist" >/dev/null 2>&1; then
    echo "MixBar's App Store copy still asks Mac Tools to manage it." >&2
    exit 1
fi
rm -rf "$MIXBAR_STORE_DIR"
# RightHere's App Store edition is the same two binaries signed again without the
# extension's temporary exceptions. Check its structure only: running an ad-hoc sandboxed
# copy here would create its containers and register a second Finder extension.
sh -n "$PROJECT_DIR/RightHere/build-app-store.sh"
RIGHTHERE_STORE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/righthere-store.XXXXXX")
"$PROJECT_DIR/RightHere/build-app-store.sh" --from "$APP/Contents/Resources/Applications/RightHere.app" --output "$RIGHTHERE_STORE_DIR" >/dev/null
RIGHTHERE_STORE_APP="$RIGHTHERE_STORE_DIR/RightHere.app"
RIGHTHERE_STORE_APPEX="$RIGHTHERE_STORE_APP/Contents/PlugIns/RightHereFinder.appex"
RIGHTHERE_STORE_GROUP=0000000000.dev.blumhardt.righthere
codesign --verify --deep --strict "$RIGHTHERE_STORE_APP"
codesign --verify --strict "$RIGHTHERE_STORE_APPEX"
"$PROJECT_DIR/scripts/check-signing.sh" "$RIGHTHERE_STORE_APP" "$RIGHTHERE_STORE_APPEX"
test "$(plutil -extract CFBundleIdentifier raw "$RIGHTHERE_STORE_APP/Contents/Info.plist")" = dev.blumhardt.righthere
test "$(plutil -extract CFBundleIdentifier raw "$RIGHTHERE_STORE_APPEX/Contents/Info.plist")" = dev.blumhardt.righthere.finder
test "$(plutil -extract LSApplicationCategoryType raw "$RIGHTHERE_STORE_APP/Contents/Info.plist")" = public.app-category.utilities
for bundle in "$RIGHTHERE_STORE_APP" "$RIGHTHERE_STORE_APPEX"; do
    require_entitlement "$bundle" com.apple.security.app-sandbox
    require_entitlement "$bundle" com.apple.security.files.bookmarks.app-scope
    # Both halves must name the same app group, in the Info.plist the code reads and in
    # the signature the sandbox reads, or the extension never learns a folder.
    test "$(plutil -extract RightHereAppGroup raw "$bundle/Contents/Info.plist")" = "$RIGHTHERE_STORE_GROUP"
    entitlements=$(codesign --display --entitlements - --xml "$bundle" 2>/dev/null | plutil -convert json -o - - 2>/dev/null || true)
    case "$entitlements" in
        *"\"com.apple.security.application-groups\":[\"$RIGHTHERE_STORE_GROUP\"]"*) ;;
        *) echo "$bundle is not in the app group $RIGHTHERE_STORE_GROUP." >&2; exit 1 ;;
    esac
    case "$entitlements" in
        *temporary-exception*) echo "$bundle still carries a temporary exception entitlement." >&2; exit 1 ;;
    esac
done
for key in MacToolsSettingsProtocolVersion LSUIElement; do
    if plutil -extract "$key" raw "$RIGHTHERE_STORE_APP/Contents/Info.plist" >/dev/null 2>&1; then
        echo "RightHere's App Store copy still has $key." >&2
        exit 1
    fi
done
# The copy Mac Tools ships must not name an app group: that key alone is what makes a store edition.
if plutil -extract RightHereAppGroup raw "$APP/Contents/Resources/Applications/RightHere.app/Contents/Info.plist" >/dev/null 2>&1 \
    || plutil -extract RightHereAppGroup raw "$APPEX/Contents/Info.plist" >/dev/null 2>&1; then
    echo "The direct RightHere build must not name an app group." >&2
    exit 1
fi
rm -rf "$RIGHTHERE_STORE_DIR"
# StayLit's App Store edition is its own compile, without the display keys: they need a
# private display interface and an event tap. Check the bundle's structure and what its
# binary leaves out. The script already ran the bare binary's self-check; the sandboxed
# bundle is not run here, which would create its container.
sh -n "$PROJECT_DIR/StayLit/build-app-store.sh"
STAYLIT_DIRECT_BINARY="$APP/Contents/Resources/Applications/StayLit.app/Contents/MacOS/StayLit"
# The leave-out checks only mean something if they can fail: the direct build must trip
# each one, or the names being looked for are the wrong names.
for name in IOAVService DCPAVServiceProxy; do
    LC_ALL=C grep -aF "$name" "$STAYLIT_DIRECT_BINARY" >/dev/null
done
STAYLIT_DIRECT_IMPORTS=$(nm -u "$STAYLIT_DIRECT_BINARY")
for symbol in _CGEventTapCreate _AXIsProcessTrusted; do
    case "$STAYLIT_DIRECT_IMPORTS" in
        *"$symbol"*) ;;
        *) echo "The direct StayLit build does not import $symbol, so the store check for it proves nothing." >&2; exit 1 ;;
    esac
done
STAYLIT_STORE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/staylit-store.XXXXXX")
"$PROJECT_DIR/StayLit/build-app-store.sh" --output "$STAYLIT_STORE_DIR" >/dev/null
STAYLIT_STORE_APP="$STAYLIT_STORE_DIR/StayLit.app"
STAYLIT_STORE_BINARY="$STAYLIT_STORE_APP/Contents/MacOS/StayLit"
codesign --verify --strict "$STAYLIT_STORE_APP"
"$PROJECT_DIR/scripts/check-signing.sh" "$STAYLIT_STORE_APP"
require_entitlement "$STAYLIT_STORE_APP" com.apple.security.app-sandbox
# The sandbox is the whole list: no files, network, devices, Apple Events or exceptions.
staylit_entitlements=$(codesign --display --entitlements - --xml "$STAYLIT_STORE_APP" 2>/dev/null | plutil -convert json -o - - 2>/dev/null || true)
test "$staylit_entitlements" = '{"com.apple.security.app-sandbox":true}'
test "$(plutil -extract CFBundleIdentifier raw "$STAYLIT_STORE_APP/Contents/Info.plist")" = dev.blumhardt.staylit
test "$(plutil -extract LSMinimumSystemVersion raw "$STAYLIT_STORE_APP/Contents/Info.plist")" = 14.0
test "$(plutil -extract LSApplicationCategoryType raw "$STAYLIT_STORE_APP/Contents/Info.plist")" = public.app-category.utilities
if plutil -extract MacToolsSettingsProtocolVersion raw "$STAYLIT_STORE_APP/Contents/Info.plist" >/dev/null 2>&1; then
    echo "StayLit's App Store copy still asks Mac Tools to manage it." >&2
    exit 1
fi
lipo "$STAYLIT_STORE_BINARY" -verify_arch arm64
lipo "$STAYLIT_STORE_BINARY" -verify_arch x86_64
for name in IOAVService DCPAVServiceProxy; do
    if LC_ALL=C grep -aF "$name" "$STAYLIT_STORE_BINARY" >/dev/null; then
        echo "StayLit's App Store binary names $name." >&2
        exit 1
    fi
done
STAYLIT_STORE_IMPORTS=$(nm -u "$STAYLIT_STORE_BINARY")
for symbol in _CGEventTapCreate _AXIsProcessTrusted; do
    case "$STAYLIT_STORE_IMPORTS" in
        *"$symbol"*) echo "StayLit's App Store binary imports $symbol." >&2; exit 1 ;;
    esac
done
rm -rf "$STAYLIT_STORE_DIR"
# Latent's App Store edition is the same binary signed again for the App Sandbox, with
# its Quick Look extension. Check its structure only: running an ad-hoc sandboxed copy
# here would create its container and register a second Quick Look extension.
sh -n "$PROJECT_DIR/Latent/build-app-store.sh"
LATENT_DIRECT_APP="$APP/Contents/Resources/Applications/Latent.app"
LATENT_STORE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/latent-store.XXXXXX")
"$PROJECT_DIR/Latent/build-app-store.sh" --from "$LATENT_DIRECT_APP" --output "$LATENT_STORE_DIR/out" >/dev/null
LATENT_STORE_APP="$LATENT_STORE_DIR/out/Latent.app"
LATENT_STORE_APPEX="$LATENT_STORE_APP/Contents/PlugIns/LatentPreview.appex"
codesign --verify --deep --strict "$LATENT_STORE_APP"
codesign --verify --strict "$LATENT_STORE_APPEX"
"$PROJECT_DIR/scripts/check-signing.sh" "$LATENT_STORE_APP" "$LATENT_STORE_APPEX"
test "$(plutil -extract CFBundleIdentifier raw "$LATENT_STORE_APP/Contents/Info.plist")" = dev.blumhardt.latent
test "$(plutil -extract CFBundleIdentifier raw "$LATENT_STORE_APPEX/Contents/Info.plist")" = dev.blumhardt.latent.preview
test "$(plutil -extract LSApplicationCategoryType raw "$LATENT_STORE_APP/Contents/Info.plist")" = public.app-category.photography
lipo "$LATENT_STORE_APP/Contents/MacOS/Latent" -verify_arch arm64
for entitlement in app-sandbox files.user-selected.read-write files.bookmarks.app-scope network.server network.client; do
    require_entitlement "$LATENT_STORE_APP" "com.apple.security.$entitlement"
done
# Those five and nothing else: a sixth entitlement is a new claim review has to accept.
test "$(codesign --display --entitlements - --xml "$LATENT_STORE_APP" 2>/dev/null | plutil -convert xml1 -o - - | grep -c '<key>')" = 5
require_entitlement "$LATENT_STORE_APPEX" com.apple.security.app-sandbox
require_entitlement "$LATENT_STORE_APPEX" com.apple.security.files.user-selected.read-only
test "$(codesign --display --entitlements - --xml "$LATENT_STORE_APPEX" 2>/dev/null | plutil -convert xml1 -o - - | grep -c '<key>')" = 2
for resource in Models Tokenizer; do
    test ! -e "$LATENT_STORE_APP/Contents/Resources/$resource"
done
# The sandbox is the store edition's only switch, so the copy Mac Tools ships must stay
# outside it. This is also what shows the entitlement checks above can fail.
case "$(codesign --display --entitlements - --xml "$LATENT_DIRECT_APP" 2>/dev/null | plutil -convert json -o - - 2>/dev/null || true)" in
    *app-sandbox*) echo "The direct Latent build must not be sandboxed." >&2; exit 1 ;;
esac
# A build that carries model weights must be refused, and for that reason.
mkdir "$LATENT_STORE_DIR/probe"
ditto "$LATENT_DIRECT_APP" "$LATENT_STORE_DIR/probe/Latent.app"
mkdir "$LATENT_STORE_DIR/probe/Latent.app/Contents/Resources/Models"
if "$PROJECT_DIR/Latent/build-app-store.sh" --from "$LATENT_STORE_DIR/probe/Latent.app" --output "$LATENT_STORE_DIR/probe-out" >/dev/null 2>"$LATENT_STORE_DIR/probe.log"; then
    echo "Latent's App Store script packaged a build that carries model weights." >&2
    exit 1
fi
grep -F "bundles Models" "$LATENT_STORE_DIR/probe.log" >/dev/null
rm -rf "$LATENT_STORE_DIR"
# LinkRoutes' App Store edition is its own compile, without browser profiles, file rules
# and the Mac Tools bridge: the sandbox drops the launch argument that selects a profile.
# Check the bundle's structure and what its binary leaves out. The script already ran the
# bare binary's self-check; the sandboxed bundle is not run here, which would create its
# container.
sh -n "$PROJECT_DIR/LinkRoutes/build-app-store.sh"
LINKROUTES_DIRECT_APP="$APP/Contents/Resources/Applications/LinkRoutes.app"
LINKROUTES_DIRECT_BINARY="$LINKROUTES_DIRECT_APP/Contents/MacOS/LinkRoutes"
# The leave-out checks only mean something if they can fail: the direct build must trip
# each one, or the text being looked for is the wrong text.
for name in '--profile-directory=' 'BraveSoftware/Brave-Browser' 'mactools://app/linkRoutes'; do
    if ! LC_ALL=C grep -aF -e "$name" "$LINKROUTES_DIRECT_BINARY" >/dev/null; then
        echo "The direct LinkRoutes build does not hold $name, so the store check for it proves nothing." >&2
        exit 1
    fi
done
# The same goes for the file types: the direct copy must still declare them.
plutil -extract CFBundleDocumentTypes xml1 -o - "$LINKROUTES_DIRECT_APP/Contents/Info.plist" >/dev/null
LINKROUTES_STORE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/linkroutes-store.XXXXXX")
"$PROJECT_DIR/LinkRoutes/build-app-store.sh" --output "$LINKROUTES_STORE_DIR" >/dev/null
LINKROUTES_STORE_APP="$LINKROUTES_STORE_DIR/LinkRoutes.app"
LINKROUTES_STORE_BINARY="$LINKROUTES_STORE_APP/Contents/MacOS/LinkRoutes"
LINKROUTES_STORE_PLIST="$LINKROUTES_STORE_APP/Contents/Info.plist"
codesign --verify --strict "$LINKROUTES_STORE_APP"
"$PROJECT_DIR/scripts/check-signing.sh" "$LINKROUTES_STORE_APP"
require_entitlement "$LINKROUTES_STORE_APP" com.apple.security.app-sandbox
# The sandbox and nothing else: any other entitlement is a new claim review has to accept.
linkroutes_entitlements=$(codesign --display --entitlements - --xml "$LINKROUTES_STORE_APP" 2>/dev/null | plutil -convert json -o - - 2>/dev/null || true)
test "$linkroutes_entitlements" = '{"com.apple.security.app-sandbox":true}'
test "$(plutil -extract CFBundleIdentifier raw "$LINKROUTES_STORE_PLIST")" = dev.blumhardt.linkroutes
test "$(plutil -extract LSMinimumSystemVersion raw "$LINKROUTES_STORE_PLIST")" = 14.0
test "$(plutil -extract LSApplicationCategoryType raw "$LINKROUTES_STORE_PLIST")" = public.app-category.utilities
if plutil -extract MacToolsSettingsProtocolVersion raw "$LINKROUTES_STORE_PLIST" >/dev/null 2>&1; then
    echo "LinkRoutes' App Store copy still asks Mac Tools to manage it." >&2
    exit 1
fi
if plutil -extract CFBundleDocumentTypes xml1 -o - "$LINKROUTES_STORE_PLIST" >/dev/null 2>&1; then
    echo "LinkRoutes' App Store copy still offers to open files." >&2
    exit 1
fi
case "$(plutil -extract CFBundleURLTypes xml1 -o - "$LINKROUTES_STORE_PLIST")" in
    *'<string>http</string>'*'<string>https</string>'*) ;;
    *) echo "LinkRoutes' App Store copy does not declare the web link schemes." >&2; exit 1 ;;
esac
lipo "$LINKROUTES_STORE_BINARY" -verify_arch arm64
lipo "$LINKROUTES_STORE_BINARY" -verify_arch x86_64
for name in '--profile-directory=' 'BraveSoftware/Brave-Browser' 'mactools://app/linkRoutes'; do
    if LC_ALL=C grep -aF -e "$name" "$LINKROUTES_STORE_BINARY" >/dev/null; then
        echo "LinkRoutes' App Store binary holds $name." >&2
        exit 1
    fi
done
rm -rf "$LINKROUTES_STORE_DIR"
# Latent's model weights are third-party and user-installed; Mac Tools must never redistribute them.
for resource in Models Tokenizer; do
    test ! -e "$APP/Contents/Resources/Applications/Latent.app/Contents/Resources/$resource"
done
# Sift ships its engine inside the bundle and must not search the build machine for it.
test -f "$APP/Contents/Resources/Applications/Sift.app/Contents/Frameworks/libduckdb.dylib"
if otool -l "$APP/Contents/Resources/Applications/Sift.app/Contents/MacOS/Sift" | grep -q 'Vendor/duckdb'; then
    echo "Sift still searches the source tree for libduckdb." >&2
    exit 1
fi
# Shipped ScreenWren must not contain the live QA capture path (its messages are long literals).
if grep -aqF -e '--qa-capture needs' -e 'ScreenWren QA:' "$APP/Contents/Resources/Applications/ScreenWren.app/Contents/MacOS/ScreenWren"; then
    echo "ScreenWren was built with SCREENWREN_LIVE_QA; --qa-capture must not ship." >&2
    exit 1
fi
VERSION=$(plutil -extract CFBundleShortVersionString raw "$PLIST")
ARCHIVE="$PROJECT_DIR/dist/Mac-Tools-$VERSION.zip"
test -s "$ARCHIVE"
unzip -tq "$ARCHIVE"
# Verify a fresh archive extraction, including nested signatures and resource bytes.
QA_DIR=$(mktemp -d "${TMPDIR:-/tmp}/mactools-verify.XXXXXX")
trap 'rm -rf "$QA_DIR"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
ditto -x -k "$ARCHIVE" "$QA_DIR"
codesign --verify --deep --strict "$QA_DIR/Mac Tools.app"
python3 "$PROJECT_DIR/scripts/compare-bundles.py" "$APP" "$QA_DIR/Mac Tools.app"
# ScreenWren's App Store edition is the same binaries signed again for the sandbox.
# Check its structure in scratch space only: running an ad-hoc sandboxed copy here
# would create ScreenWren's container under a throwaway signature.
"$PROJECT_DIR/ScreenWren/build-app-store.sh" --from "$APP/Contents/Resources/Applications/ScreenWren.app" --output "$QA_DIR/app-store" >/dev/null
STORE_APP="$QA_DIR/app-store/ScreenWren.app"
STORE_HELPER="$STORE_APP/Contents/Library/LoginItems/ScreenWrenLoginItem.app"
codesign --verify --deep --strict "$STORE_APP"
"$PROJECT_DIR/scripts/check-signing.sh" "$STORE_APP" "$STORE_HELPER"
require_entitlement "$STORE_APP" com.apple.security.app-sandbox
require_entitlement "$STORE_HELPER" com.apple.security.app-sandbox
test "$(plutil -extract CFBundleIdentifier raw "$STORE_APP/Contents/Info.plist")" = dev.blumhardt.screenwren
test "$(plutil -extract CFBundleIdentifier raw "$STORE_HELPER/Contents/Info.plist")" = dev.blumhardt.screenwren.LoginItem
test "$(plutil -extract LSApplicationCategoryType raw "$STORE_APP/Contents/Info.plist")" = public.app-category.utilities
if plutil -extract MacToolsSettingsProtocolVersion raw "$STORE_APP/Contents/Info.plist" >/dev/null 2>&1; then
    echo "ScreenWren's App Store copy still asks Mac Tools to manage it." >&2
    exit 1
fi
echo "Mac Tools verification passed."
