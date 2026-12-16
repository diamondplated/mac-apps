# LinkRoutes on the Mac App Store

Status: packaging and code are in place. Nothing here has been run inside the App Sandbox, signed with a distribution identity or uploaded. The list under "Prove before the first upload" is the work that remains, and its first three items decide whether this edition is possible at all.

## What differs from the direct build

The store edition routes web links by site and by the app they were clicked in. It has no browser profiles and no file rules, and it is its own compile.

Profiles are the reason. LinkRoutes picks a Chromium profile by launching the browser with `--profile-directory=`, and Apple's documentation for `NSWorkspace.OpenConfiguration.arguments` says the system ignores that property when the calling process is sandboxed. The list of profiles comes from the browser's own `Local State` file, which is outside the container. So `build-app-store.sh` compiles LinkRoutes with `LINKROUTES_STORE`, and the profile launch, the profile folders and the Mac Tools page are left out of the binary rather than switched off. The script then looks at what it built: it fails if the binary holds `--profile-directory=`, `BraveSoftware/Brave-Browser` or `mactools://app/linkRoutes`. `verify.sh` runs the same search against the direct build first and requires each to be found there, so a check that looks for the wrong text cannot pass quietly.

| | Direct build | App Store edition |
| --- | --- | --- |
| Compile | Default | `-DLINKROUTES_STORE` |
| Bundle identifier | `com.andrew.linkroutes` | `dev.blumhardt.linkroutes` |
| Rules by website | Yes | The same |
| Rules by the app a link was clicked in | Yes | The same; the app is chosen from the apps that are open |
| Link cleaning | Tracking parameters, wrapped links | The same |
| Browser profiles | Chrome, Edge and Brave | Not in the binary. Every browser opens in whatever profile it picks itself, and a rule that names a profile is refused |
| File rules | By extension and folder | None. The file types are removed from `Info.plist`, `fileRules` and `stopRoutingFiles` are refused, and a file handed to it is refused with an alert |
| Settings | LinkRoutes' page in Mac Tools | Its own window (**Settings…**, ⌘,): default browser, fallback browser, rules, link cleaning and **Open at login** |
| Settings bridge (`--mac-tools-settings`) | Answers Mac Tools | Refused; the key that advertises it is removed |
| Distributed notifications | Settings changes | None posted, none observed |
| First launch | Offers to become the default browser | Shows its settings window once, which has the same button |
| Opening it again | Offers to become the default browser | Shows its settings window |
| Updates | Mac Tools | The App Store |

The file-rule logic is still compiled in as pure code that nothing reaches: the store copy declares no file types, so macOS never sends it a file, and the patch refuses the two settings that would take a type over.

Its own identifier gives the store edition its own preferences and login item. Mac Tools finds apps by identifier and leaves a copy with another identifier alone. Both editions are named `LinkRoutes.app`, so they cannot share a folder, and only one of them can be the default browser at a time.

The rules editor in the settings window adds a rule from a website (a pasted link is cut down to its site), an optional app and a browser, and can remove a rule or move it up and down. The first matching rule wins, so a new rule goes last. Every edit is sent as the whole rule list through the same validated patch the settings bridge takes; a refused edit changes nothing and the window says why.

The tests and `LinkRoutes --self-check` run as the direct build. The store edition's rules (the refused file settings, the refused profile rule, the rule edits, the settings window's layout) are ordinary code tested there for both editions. The store binary itself is checked by the packaging script, which also runs its `--self-check`: that run repeats the refusals under the store compile.

## Entitlements

`AppStore/LinkRoutes.entitlements`:

- `com.apple.security.app-sandbox`

That is the whole list. No file, network, device or Apple Events entitlement and no temporary exception. LinkRoutes hands a link to a browser and never fetches it, so it needs no network entitlement. The packaging script fails if the signed app carries any of them, or `get-task-allow`, and `verify.sh` requires the signed entitlements to be exactly the sandbox.

## Building

```sh
LinkRoutes/build-app-store.sh                   # ad hoc: structure, entitlements and the binary scan
LINKROUTES_APP_STORE_IDENTITY="…" \
LINKROUTES_APP_STORE_INSTALLER_IDENTITY="…" \
LINKROUTES_APP_STORE_TEAM_ID="…" \
LINKROUTES_APP_STORE_PROFILE=/path/to/profile \
LinkRoutes/build-app-store.sh                   # signed app and installer package
```

Identities, the team identifier and the profile come from the environment only. None of them belongs in the repository. Output goes to `LinkRoutes/dist/app-store/`. The script compiles both architectures itself, so it needs no earlier `build-app.sh` run.

Do not run an ad-hoc store build. Launching it creates the container `~/Library/Containers/dev.blumhardt.linkroutes` under a throwaway signature; a later, properly signed copy then finds a container it does not own. `verify.sh` builds the ad-hoc store bundle and checks it statically. The only thing that is run is the bare binary's `--self-check`, before it is signed for the sandbox.

## Prove before the first upload

Each item needs a development-signed sandboxed build on a real Mac. None has been tried.

1. **Becoming the default browser from the sandbox.** **Make Default Browser…** calls `NSWorkspace.setDefaultApplication(at:toOpenURLsWithScheme:)` for `http` and `https` and macOS shows its own confirmation. If the sandbox refuses the call, the store edition needs another way in (sending the user to System Settings) or is not possible as built.
2. **Opening a link in a chosen browser.** With LinkRoutes as the default, a link whose rule names a browser other than the fallback opens there (`NSWorkspace.open(_:withApplicationAt:configuration:)` from the sandbox). This is the whole product.
3. **Handing the default back.** **Restore Default Browser…** makes the fallback browser the default again. That is a sandboxed app naming another app as the handler, which may be refused even if item 1 works. If it is, the button has to send the user to System Settings instead, and the uninstall advice changes with it.
4. **The browser list.** Every installed browser shows in both pickers. Discovery reads each browser's `Info.plist`; one installed outside `/Applications` may be unreadable from the sandbox and drop off the list.
5. **Rules by source app.** A link clicked in Slack, Mail or Messages matches a rule for that app. This rests on the sender's process identifier in the Apple Event and on `NSRunningApplication` naming that process to a sandboxed app.
6. **Names in the settings window.** A rule's source app that is not running shows its name, not its identifier (`NSWorkspace.urlForApplication(withBundleIdentifier:)`).
7. **Settings window.** Each control saves and routing follows at once; add, remove and move work; a refused rule says why; more than six rules scroll; ⌘V pastes into the website field (a menu bar app has no Edit menu, so the window installs one that is never drawn); the window opens once on the first launch and again when the app is opened from the Finder.
8. **Link cleaning.** Tracking parameters are removed and a wrapped link opens its real destination, as in the direct build.
9. **Open at login.** Toggle it on, log out and in, and confirm LinkRoutes starts without showing its window. If macOS asks for approval, the **Open Login Items** button opens the right pane.
10. **A link that starts the app.** With LinkRoutes not running, clicking a link starts it and the link is routed, with no settings window on top.
11. **Validation.** `xcrun altool --validate-app` or Transporter accepts the package. Whether the upload needs the provisioning profile or more `Info.plist` keys is not known yet.

## Only the account holder can do

- Register the identifier `dev.blumhardt.linkroutes`.
- Create the Apple Distribution and Mac Installer Distribution certificates, and a provisioning profile if validation asks for one.
- Create the app record, answer the privacy, age rating and export questions, set the price, upload and submit.

## Decisions still open

- **Identifier.** `dev.blumhardt.linkroutes` follows the namespace chosen for ScreenWren. It cannot change after the first upload.
- **Name.** Whether "LinkRoutes" is free on the Mac App Store has not been checked in App Store Connect, which is the only place that can say.
- **Category.** `public.app-category.utilities` is set in `Info.plist`. Productivity is the other candidate.
- **Version.** The store edition takes the direct build's version and build number.
- **Profiles later.** Two routes might bring profiles back and neither has been tried: a script the user installs in `~/Library/Application Scripts`, run through `NSUserUnixTask`, to launch a browser with a profile; and a folder the user grants once, kept as a security-scoped bookmark, to read the profile names. Each adds an entitlement and a setup step, and review may refuse the script.
- **Review risk 4.3 and 2.4.5.** Browser choosers are an established shelf on the store. What sets this one apart is rules by the app a link was clicked in and link cleaning. The listing must not mention profiles or file rules, which the store edition does not have.
