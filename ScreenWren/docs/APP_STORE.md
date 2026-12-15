# Mac App Store edition

ScreenWren can be packaged for the Mac App Store from the same source and the
same binaries as the direct build. This page says what differs, how to build the
package, what has not been proven yet, and what only the account holder can do.

**Status:** the packaging and the sandbox code paths exist and are covered by
unit tests and a static bundle check. No sandboxed copy has been run, and nothing
has been uploaded. Treat the checklist under "Prove before the first upload" as
open until someone has run it on a Mac.

## What differs from the direct build

There is one binary. It asks at run time whether it is sandboxed (the system sets
`APP_SANDBOX_CONTAINER_ID` in every sandboxed process) and behaves differently in
three places. The packaging script changes the bundle in two more:

| Area | Direct build | Sandboxed copy |
| --- | --- | --- |
| **Settings…** | Opens ScreenWren's page in Mac Tools | Opens ScreenWren's own settings window |
| Mac Tools bridge | `--mac-tools-settings`, distributed notifications | Refused and not observed |
| **Quit & Reopen ScreenWren** | Login helper waits, then reopens the app | The system opens a new instance, then this one quits |
| Info.plist | `MacToolsSettingsProtocolVersion` = 1 | Key removed by the packaging script |
| Bundle identifier | `io.github.diamondplated.ScreenWren` | `dev.blumhardt.screenwren`, written by the packaging script |

The settings window writes through `MacToolsSettingsBridge.write`, the same
validated path Mac Tools uses, so both editions keep one set of preference keys
and one set of rules. Shortcuts and launch at login stay in
**Permissions & Shortcuts…** in both.

The store edition has its own bundle identifier, and its login helper is that
identifier plus `.LoginItem`. It therefore has its own preferences, its own
Screen Recording grant and its own login item, and nothing carries over from a
direct build on the same Mac. The identifier lives in two places that must agree:
`AppIdentity.storeBundleIdentifier` and `STORE_IDENTIFIER` in
`build-app-store.sh`, which refuses to package when they differ. It cannot change
after the first upload.

Entitlements are in `AppStore/`:

- `ScreenWren.entitlements`: App Sandbox, and read-write access to files the
  person picks in a save panel. Nothing else. No network, no Apple Events, no
  temporary exceptions.
- `ScreenWrenLoginItem.entitlements`: App Sandbox only.

Screen Recording is a privacy permission the person grants, not an entitlement.

## Build the package

```sh
# Structure check only. Ad hoc, cannot be uploaded, should not be run.
./build-app-store.sh

# Upload candidate.
SCREENWREN_APP_STORE_IDENTITY='<Apple Distribution identity>' \
SCREENWREN_APP_STORE_INSTALLER_IDENTITY='<Mac Installer Distribution identity>' \
SCREENWREN_APP_STORE_TEAM_ID='<team identifier>' \
SCREENWREN_APP_STORE_PROFILE=/path/to/ScreenWren.provisionprofile \
SCREENWREN_APP_STORE_LOGIN_ITEM_PROFILE=/path/to/ScreenWrenLoginItem.provisionprofile \
./build-app-store.sh
```

The result is `dist/app-store/ScreenWren.app` and, with an installer identity,
`dist/app-store/ScreenWren-<version>.pkg`. `--from APP` signs an existing direct
build instead of compiling, and `--output DIR` writes somewhere else.

Identities, the team identifier and profiles come from the environment only.
Never commit them. The team identifier and the profiles go together: the
identifiers the team adds to the signature are restricted, and macOS refuses to
start a copy that carries them without a matching profile.

`verify.sh` runs the ad-hoc variant into scratch space and checks the signature,
the sandbox entitlement and store identifier on both bundles, the category, and
that the Mac Tools key is gone. It never starts the sandboxed copy.

### Do not run an ad-hoc sandboxed copy

The first launch of a sandboxed app creates
`~/Library/Containers/dev.blumhardt.screenwren`, owned by the signature
that launched it. An ad-hoc signature changes with every build, so later builds
can be refused access to that container or raise a prompt. Test the sandbox with
a stable identity (an Apple Development identity is enough) and the same team
settings on every build.

## Prove before the first upload

None of these has been run. Each one is a behaviour the sandbox can change:

1. Global shortcuts register and fire (Carbon hot keys).
2. Window picking lists other apps' windows, and region, window and frozen
   captures match the direct build.
3. Recording writes its working files and exports MP4 and GIF, including saving
   over an existing file and the Desktop default in the save panel.
4. **Save…** on a still capture writes to a picked folder.
5. Launch at login turns on and off, and the helper opens the app at login.
6. **Quit & Reopen ScreenWren** after granting Screen Recording brings back one
   running copy with working shortcuts.
7. **Settings…** opens the new window, every control round-trips, and the menu
   and status item follow.
8. With Mac Tools installed on the same Mac, Mac Tools never starts the store
   copy's settings helper. (It reads the missing Info.plist key and stops, and
   the copy refuses the helper mode as a second guard.)
9. App Store Connect accepts the package. Unknown until tried: whether it wants
   the provisioning profiles, and whether a bundle assembled outside Xcode needs
   further Info.plist keys.

## Only the account holder can do

- Create the Apple Distribution and Mac Installer Distribution certificates.
- Register `dev.blumhardt.screenwren` and `dev.blumhardt.screenwren.LoginItem`
  and create their Mac App Store profiles.
- Create the app record, pick the category and price, set the age rating, and
  answer the privacy and export-compliance questions. `PRIVACY.md` is the source
  for the privacy policy page the listing must link to.
- Upload the package and submit it for review.

## Decisions still open

- **Install location.** Both editions are named `ScreenWren.app`, so they cannot
  sit in the same folder. With the store copy in `/Applications`, Mac Tools finds
  an app with a different identifier at the path it manages, reports that its
  identity does not match, and changes nothing. To run both on one Mac, Mac Tools
  has to install its copy for the current user only, or learn to step around the
  store copy. Neither is done here.
- **Category.** `Info.plist` says Utilities. It must match the listing.
- **Version.** The store would show the current pre-1.0 version as it is.
- **macOS 26 only.** The listing will say so.
