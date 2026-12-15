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
`APP_SANDBOX_CONTAINER_ID` in every sandboxed process) and changes four things:

| Area | Direct build | Sandboxed copy |
| --- | --- | --- |
| **Settings…** | Opens ScreenWren's page in Mac Tools | Opens ScreenWren's own settings window |
| Mac Tools bridge | `--mac-tools-settings`, distributed notifications | Refused and not observed |
| **Quit & Reopen ScreenWren** | Login helper waits, then reopens the app | The system opens a new instance, then this one quits |
| Info.plist | `MacToolsSettingsProtocolVersion` = 1 | Key removed by the packaging script |

The settings window writes through `MacToolsSettingsBridge.write`, the same
validated path Mac Tools uses, so both editions keep one set of preference keys
and one set of rules. Shortcuts and launch at login stay in
**Permissions & Shortcuts…** in both.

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
the sandbox entitlement on both bundles, the category, and that the Mac Tools key
is gone. It never starts the sandboxed copy.

### Do not run an ad-hoc sandboxed copy

The first launch of a sandboxed app creates
`~/Library/Containers/io.github.diamondplated.ScreenWren`, owned by the signature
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
- Register both bundle identifiers and create their Mac App Store profiles.
- Create the app record, pick the category and price, set the age rating, and
  answer the privacy and export-compliance questions. `PRIVACY.md` is the source
  for the privacy policy page the listing must link to.
- Upload the package and submit it for review.

## Decisions still open

- **Bundle identifier.** The store copy uses the direct build's identifier and
  installs to the same place, so one Mac can hold only one of them. Mac Tools
  reads a copy without the settings key as an older ScreenWren that needs an
  update, and updating from Mac Tools would replace the store copy with the
  direct build. A separate identifier for the store edition would let them
  coexist, at the cost of separate preferences and a second Screen Recording
  grant. Settle this before the first upload: the identifier cannot change after.
- **Category.** `Info.plist` says Utilities. It must match the listing.
- **Version.** The store would show the current pre-1.0 version as it is.
- **macOS 26 only.** The listing will say so.
