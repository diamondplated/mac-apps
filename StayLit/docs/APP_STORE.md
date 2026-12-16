# StayLit on the Mac App Store

Status: packaging and code are in place. Nothing here has been run inside the App Sandbox, signed with a distribution identity or uploaded. The list under "Prove before the first upload" is the work that remains.

## What differs from the direct build

The store edition is keep-awake only, and it is its own compile. The display keys use the private `IOAVService` interface, an event tap and Accessibility, none of which belongs in a store binary, so `build-app-store.sh` compiles StayLit with `STAYLIT_STORE` and that half is left out of the binary rather than switched off. The script then looks at what it built: it fails if the binary names `IOAVService` or `DCPAVServiceProxy`, or imports `CGEventTapCreate` or `AXIsProcessTrusted`. `verify.sh` runs the same checks against the direct build first and requires them to trip there, so a check that looks for the wrong name cannot pass quietly.

| | Direct build | App Store edition |
| --- | --- | --- |
| Compile | Default | `-DSTAYLIT_STORE` |
| Bundle identifier | `com.andrew.staylit` | `dev.blumhardt.staylit` |
| Keep awake | Switch, timer, app list, low-battery cutoff | The same |
| Brightness and volume keys | Two switches, off by default | Not in the binary. Both switches read off, and a patch that names them is refused |
| Accessibility | Asked for while a display-key switch is on | Never asked for |
| Settings | StayLit's page in Mac Tools | Its own window (**Settings…**, ⌘,) with the keep-awake settings and **Open at login** |
| Settings bridge (`--mac-tools-settings`) | Answers Mac Tools | Refused; the key that advertises it is removed |
| Distributed notifications | Settings changes and status replies | None posted, none observed |
| First launch | Offers Accessibility only when a switch needs it | Shows its settings window once, so a menu bar app does not open to nothing |
| Updates | Mac Tools | The App Store |

What is still compiled in from the display keys is the pure arithmetic in the core library (DDC/CI message bytes, key routing, the indicator's drawing). It calls nothing and the self-check exercises it; there is no code left that could reach a display, tap the keyboard or ask for a permission.

Its own identifier gives the store edition its own preferences and login item. Mac Tools finds apps by identifier and leaves a copy with another identifier alone. Both editions are named `StayLit.app`, so they cannot share a folder. Running both at once is harmless but pointless: each would hold its own assertion and show its own cup.

The tests and `StayLit --self-check` run as the direct build. The store edition's rules (no key tap whatever the preferences hold, the refused patch keys, the list edits, the settings window's layout) are in the core library and tested there for both editions; the store binary itself is checked by the packaging script.

## Entitlements

`AppStore/StayLit.entitlements`:

- `com.apple.security.app-sandbox`

That is the whole list. No file, network, device or Apple Events entitlement and no temporary exception. The packaging script fails if the signed app carries any of them, or `get-task-allow`, and `verify.sh` requires the signed entitlements to be exactly the sandbox.

## Building

```sh
StayLit/build-app-store.sh                      # ad hoc: structure, entitlements and the binary scan
STAYLIT_APP_STORE_IDENTITY="…" \
STAYLIT_APP_STORE_INSTALLER_IDENTITY="…" \
STAYLIT_APP_STORE_TEAM_ID="…" \
STAYLIT_APP_STORE_PROFILE=/path/to/profile \
StayLit/build-app-store.sh                      # signed app and installer package
```

Identities, the team identifier and the profile come from the environment only. None of them belongs in the repository. Output goes to `StayLit/dist/app-store/`. The script compiles both architectures itself, so it needs no earlier `build-app.sh` run.

Do not run an ad-hoc store build. Launching it creates the container `~/Library/Containers/dev.blumhardt.staylit` under a throwaway signature; a later, properly signed copy then finds a container it does not own. `verify.sh` builds the ad-hoc store bundle and checks it statically. The only thing that is run is the bare binary's `--self-check`, before it is signed for the sandbox.

## Prove before the first upload

Each item needs a development-signed sandboxed build on a real Mac. None has been tried.

1. **The power assertion inside the sandbox.** Turn on Keep Awake and confirm `pmset -g assertions` lists StayLit's `PreventUserIdleSystemSleep`, and `PreventUserIdleDisplaySleep` with **Keep the display on too**. This is the whole product; if the sandbox refuses `IOPMAssertionCreateWithName`, the store edition is not possible as built.
2. **The timer.** Keep Awake For 30 Minutes ends by itself and the assertion is gone.
3. **Awake while an app runs.** Add an open app in the settings window, quit it, open it again: the assertion follows. This rests on `NSWorkspace.runningApplications` reporting other apps to a sandboxed app, menu bar apps included.
4. **Low battery.** On battery below 20 percent Keep Awake turns itself off and the menu says so (`IOPSCopyPowerSourcesInfo` and its run-loop source inside the sandbox).
5. **Names in the settings window.** A listed app that is not running shows its name, not its identifier (`NSWorkspace.urlForApplication(withBundleIdentifier:)`).
6. **Settings window.** Each control saves and the menu follows at once, remove and **Add App** work, a list of more than eight apps scrolls, and the window opens once on the first launch and again when the app is opened from the Finder.
7. **Open at login.** Toggle it on, log out and in, and confirm StayLit starts without showing its window. If macOS asks for approval, the **Open Login Items** button opens the right pane.
8. **Never stuck.** Quit StayLit with Keep Awake on, then force-quit it: the assertion is gone both times.
9. **Validation.** `xcrun altool --validate-app` or Transporter accepts the package. Whether the upload needs the provisioning profile or more `Info.plist` keys is not known yet.

## Only the account holder can do

- Register the identifier `dev.blumhardt.staylit`.
- Create the Apple Distribution and Mac Installer Distribution certificates, and a provisioning profile if validation asks for one.
- Create the app record, answer the privacy, age rating and export questions, set the price, upload and submit.

## Decisions still open

- **Identifier.** `dev.blumhardt.staylit` follows the namespace chosen for ScreenWren. It cannot change after the first upload.
- **Name.** Whether "StayLit" is free on the Mac App Store has not been checked in App Store Connect, which is the only place that can say.
- **Category.** `public.app-category.utilities` is set in `Info.plist`.
- **Version.** The store edition takes the direct build's version and build number.
- **Review risk 4.3.** Keep-awake utilities are a crowded shelf. What sets this one apart is the app list (awake only while chosen apps run), the low-battery cutoff and holding nothing when no reason is active. The listing should lead with those and must not mention the display keys, which the store edition does not have.
