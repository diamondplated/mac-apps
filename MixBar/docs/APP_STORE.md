# MixBar on the Mac App Store

Status: packaging and code are in place. Nothing here has been run inside the App Sandbox, signed with a distribution identity or uploaded. The list under "Prove before the first upload" is the work that remains.

## What differs from the direct build

The store edition is the same universal binary. `build-app-store.sh` copies a built `MixBar.app`, changes its `Info.plist` and signs it again with the App Sandbox. MixBar checks for the sandbox when it runs (`AppSandbox.isActive()`), so there is one compile and one set of tests.

| | Direct build | App Store edition |
| --- | --- | --- |
| Bundle identifier | `com.andrew.mixbar` | `dev.blumhardt.mixbar` |
| Settings | MixBar's page in Mac Tools | Its own window (**Settings…**, ⌘,) with the same three settings |
| Settings bridge (`--mac-tools-settings`) | Answers Mac Tools | Refused; the key that advertises it is removed |
| Distributed notifications | Settings changes and status replies | None posted, none observed |
| Minimum macOS | 14.0 (the mixer explains itself on 14.0 and 14.1) | 14.2, where process taps exist |
| Updates | Mac Tools | The App Store |
| Open at login | `SMAppService.mainApp` | The same call |

Its own identifier gives the store edition its own preferences, audio permission and login item. Mac Tools finds apps by identifier and leaves a copy with another identifier alone. Both editions are named `MixBar.app`, so they cannot share a folder, and they must not run at the same time: each would tap the same apps.

## Entitlements

`AppStore/MixBar.entitlements`:

- `com.apple.security.app-sandbox`
- `com.apple.security.device.audio-input`: reads a process tap's input stream. MixBar never opens a microphone.

No file, network or Apple Events entitlement. The packaging script fails if the signed app carries file or network access, or `get-task-allow`.

## Building

```sh
MixBar/build-app-store.sh                       # ad hoc: structure and entitlements only
MIXBAR_APP_STORE_IDENTITY="…" \
MIXBAR_APP_STORE_INSTALLER_IDENTITY="…" \
MIXBAR_APP_STORE_TEAM_ID="…" \
MIXBAR_APP_STORE_PROFILE=/path/to/profile \
MixBar/build-app-store.sh                       # signed app and installer package
```

Identities, the team identifier and the profile come from the environment only. None of them belongs in the repository. Output goes to `MixBar/dist/app-store/`.

Do not run an ad-hoc store build. Launching it creates the container `~/Library/Containers/dev.blumhardt.mixbar` and asks for System Audio Recording access under a throwaway signature; a later, properly signed copy then finds a container and a permission record it does not own. `verify.sh` builds the ad-hoc store bundle and checks it statically; it never launches it.

## Prove before the first upload

Each item needs a development-signed sandboxed build on a real Mac. None has been tried.

1. **Process taps inside the sandbox.** Create a tap, the private aggregate device and the IO proc for one app at 50 percent. This is the whole product; if the sandbox refuses any of the three, the store edition is not possible as built.
2. **The audio permission prompt.** macOS asks for System Audio Recording access with the `NSAudioCaptureUsageDescription` text, and **Allow…** opens the right pane.
3. **Per-app output device.** Send one app to a second output.
4. **System output volume.** The slider at the bottom of the mixer sets the default output's volume.
5. **Icons and names.** Rows show other apps' icons and names (`NSWorkspace` lookups by bundle identifier).
6. **Fail-open.** Quit MixBar with a tap live, then force-quit it: the tapped app plays at its own volume both times.
7. **Settings window.** Each control saves, the mixer follows at once, **Forget** returns an app to normal, and a list of more than eight apps scrolls.
8. **Open at login.** Toggle it on, log out and in, and confirm MixBar starts without showing the setup alert.
9. **Sleep and wake, and an output unplugged mid-play**, as in the direct build's README.
10. **Validation.** `xcrun altool --validate-app` or Transporter accepts the package. Whether the upload needs the provisioning profile or more `Info.plist` keys is not known yet.

## Only the account holder can do

- Register the identifier `dev.blumhardt.mixbar`.
- Create the Apple Distribution and Mac Installer Distribution certificates, and a provisioning profile if validation asks for one.
- Create the app record, answer the privacy, age rating and export questions, set the price, upload and submit.

## Decisions still open

- **Identifier.** `dev.blumhardt.mixbar` follows the namespace chosen for ScreenWren. It cannot change after the first upload.
- **Category.** `public.app-category.music` is set in `Info.plist`; Utilities is the other candidate.
- **Version.** The store edition takes the direct build's version and build number.
- **Review risk 4.3.** Several per-app volume apps are already on the store. The 0 to 200 percent range with a limiter, per-app output device and fail-open behaviour are what the listing should lead with.
