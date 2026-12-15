# RightHere on the Mac App Store

Status: packaging and code are in place. Nothing here has been run inside the App Sandbox, signed with a distribution identity or uploaded. The folder handoff between the app and the Finder extension is tested against a fake of the bookmark calls only; no real sandbox has run it. The list under "Prove before the first upload" is the work that remains.

## What differs from the direct build

The store edition is the same two universal binaries. `build-app-store.sh` copies a built `RightHere.app`, changes both `Info.plist` files and signs the extension and the app again. It writes the key `RightHereAppGroup` into both; each process reads that key when it starts (`StoreEdition.appGroup()`) and switches behaviour, so there is one compile and one set of tests.

| | Direct build | App Store edition |
| --- | --- | --- |
| Bundle identifiers | `com.andrew.righthere`, `com.andrew.righthere.finder` | `dev.blumhardt.righthere`, `dev.blumhardt.righthere.finder` |
| Where the Finder items appear | Everywhere (`/`) | In the folders chosen in the app, and everything inside them |
| How the extension may write there | Temporary exception for `/Users/` and `/Volumes/` | Access the user granted in a file panel, handed over by the app |
| Settings | RightHere's page in Mac Tools | Its own window, with the same settings |
| Where settings live | Preference domain `com.andrew.righthere` | The app group both halves share |
| Settings bridge (`--mac-tools-settings`) | Answers Mac Tools | Refused; the key that advertises it is removed |
| App | A window with no Dock icon | A regular app with a Dock icon and an Edit menu |
| Updates | Mac Tools | The App Store |

Its own identifiers give the store edition its own containers, preferences and Finder extension. Mac Tools finds apps by identifier and leaves a copy with another identifier alone. Both editions are named `RightHere.app`, so they cannot share a folder. With both switched on, Finder shows each item twice inside a chosen folder.

## How a folder reaches the extension

A sandboxed Finder extension can only create a file where the user granted access, and only an app can show the file panel. The route follows what Apple's engineers describe for Finder Sync extensions:

1. The app shows the panel and keeps a security-scoped bookmark for each folder in its own preferences.
2. While it has the folder open, the app writes a plain bookmark for it into the app group and posts a notification named after the group.
3. The extension resolves the plain bookmark, which extends its sandbox to the folder, makes a security-scoped bookmark of its own at once and saves it in its own preferences. It registers the folder with Finder and reports which folders are live.
4. After a restart the extension opens its own bookmark. The plain one from the app is not expected to survive a restart, which is why the extension does not rely on it twice.

A scoped bookmark only works in the process that made it, so the two halves never share one. If the extension first runs after a restart and before it has ever seen a folder, that folder waits until the app is opened once; the window shows it as "Waiting for Finder". Adding a folder that contains others replaces them. Removing a folder closes it in both processes and drops both bookmarks.

## Entitlements

`AppStore/RightHere.entitlements` and `AppStore/RightHereFinder.entitlements` carry the same three:

- `com.apple.security.app-sandbox`
- `com.apple.security.files.user-selected.read-write`: the file panel in the app. On the extension it is there on the belief that a handed-over folder needs it to stay writable; that is not verified and it may prove unnecessary.
- `com.apple.security.files.bookmarks.app-scope`: each process keeps its own bookmarks.

The packaging script adds `com.apple.security.application-groups` with one group, `<team>.dev.blumhardt.righthere`. No temporary exception, no network, no Apple Events. The script fails if either signed bundle carries a temporary exception or `get-task-allow`, or lacks the group.

## Building

```sh
RightHere/build-app-store.sh                    # ad hoc: structure and entitlements only
RIGHTHERE_APP_STORE_IDENTITY="…" \
RIGHTHERE_APP_STORE_INSTALLER_IDENTITY="…" \
RIGHTHERE_APP_STORE_TEAM_ID="…" \
RIGHTHERE_APP_STORE_PROFILE=/path/to/app-profile \
RIGHTHERE_APP_STORE_FINDER_PROFILE=/path/to/extension-profile \
RightHere/build-app-store.sh                    # signed app and installer package
```

Identities, the team identifier and the profiles come from the environment only. None of them belongs in the repository. A signed build refuses to start without the team identifier, because the app group is named after it. Output goes to `RightHere/dist/app-store/`.

Do not run an ad-hoc store build. Its app group has a placeholder team, so the two halves cannot share anything, and launching it creates containers and registers a second Finder extension under a throwaway signature. `verify.sh` builds the ad-hoc store bundle and checks it statically; it never launches it.

## Prove before the first upload

Each item needs a development-signed sandboxed build on a real Mac. None has been tried.

1. **The handoff.** Add a folder in the app. The window shows it as "On in Finder" and the three items appear on a right-click inside it. This is the whole product; if the extension cannot resolve the app's plain bookmark, the store edition is not possible as built.
2. **After a restart.** Restart the Mac and right-click in the folder without opening RightHere. The items still appear and New File still creates a file. Then the same after signing out and in.
3. **New File.** Creates the file, selects it, never overwrites, and beeps in a read-only folder.
4. **Quarantine.** A file created by a sandboxed process may carry the quarantine attribute. Create a `sh` file, make it executable and run it; if Gatekeeper objects, New File needs a second look.
5. **Open Terminal Here.** Opens the folder in each installed terminal from inside the sandbox.
6. **Copy Path.** Copies real paths, not paths inside a container.
7. **The home folder.** Add the home folder, then use the items in Desktop, Documents and Downloads. macOS may ask about each, or refuse.
8. **An external drive.** Add a folder on one, unplug it, open a menu, plug it back in. The folder returns without being added again.
9. **Settings.** Each control saves and the next menu follows it. More than four folders or file types scroll. The terminal list shows what is installed.
10. **Remove a folder.** The items disappear there at once.
11. **Both editions installed.** Confirm what Finder shows and that neither reads the other's settings.
12. **Validation.** `xcrun altool --validate-app` or Transporter accepts the package with both profiles embedded.

## Only the account holder can do

- Register the identifiers `dev.blumhardt.righthere` and `dev.blumhardt.righthere.finder`.
- Create a provisioning profile for each. The app group needs no registration when it starts with the team identifier, but confirm that validation accepts it.
- Create the Apple Distribution and Mac Installer Distribution certificates if they do not exist.
- Create the app record, answer the privacy, age rating and export questions, set the price, upload and submit.

## Decisions still open

- **Name.** "RightHere" is a working title. Check the store for the name before anything is registered.
- **Identifiers.** `dev.blumhardt.righthere` follows the namespace chosen for ScreenWren. Neither identifier can change after the first upload.
- **Category.** `public.app-category.utilities` is set in `Info.plist`; Productivity is the other candidate.
- **Version.** The store edition takes the direct build's version and build number.
- **Review risk.** An Apple engineer has written that Finder Sync was not meant as a general way to extend Finder's menus, and called registering `/` worrying. The store edition registers only folders the user chose, which is the answer to give if review asks. Several Finder menu apps are already on the store, so guideline 4.3 applies too; the listing should lead with what is different here.
- **Asking for the home folder.** Most people will want the items everywhere. The window suggests adding the home folder; whether to offer that as a single button is a design choice not made yet.
