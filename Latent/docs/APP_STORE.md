# Latent on the Mac App Store

Status: packaging and code are in place. Nothing here has been run inside the App Sandbox, signed with a distribution identity or uploaded. Two decisions block a submission whatever the code does: the name and the models. Both are under "Decisions still open". The list under "Prove before the first upload" is the work that remains after them.

## What differs from the direct build

The store edition is the same binary as the direct build, signed again for the App Sandbox. There is no second compile and no build flag. The app reads `APP_SANDBOX_CONTAINER_ID`, which the system sets for sandboxed processes and no others (`AppSandbox` in `PhotoViewerCore`), and takes the sandbox branches below only then. Outside the sandbox every one of them returns what Latent has always done, and the tests pin that.

| | Direct build | App Store edition |
| --- | --- | --- |
| Compile | Default | The same binary |
| Bundle identifier | `com.diamondplated.latent`, extension `.preview` | `dev.blumhardt.latent`, extension `.preview` |
| What it can read | Anything the user account can | Only what the user hands it: the Open panel, a drop, Finder's Open With, and remembered recents |
| Opening one photo | Loads the photo's folder | Asks for the folder once in the system's Open panel, then loads it. A sandboxed app is given the file, not its folder |
| Go Up | Loads the parent | Asks for the parent the same way |
| Recents | Paths in preferences | Paths plus a security-scoped bookmark each; access is restored at launch, at most twelve entries |
| Saved culls | Plain bookmark per folder, with the last known path and directory metadata as the fallback | Security-scoped bookmark, plain bookmark if the system refuses one, the same fallback |
| Archives | zip and tar with the system's tools; RAR and 7z with a Homebrew tool if one is installed | zip and tar only. It never looks for a tool outside the system, and the message says so instead of naming Homebrew |
| Models | Installed by the user with the scripts in this repository | None in the bundle. The packaging script refuses a build that carries any. See "Decisions still open" |
| Recipes, Export Copy, Move to Trash | Beside the photo; system Trash | The same, inside the folder the user opened, which is why the file entitlement is read-write |
| Phone companion | Off by default, local network only | The same, under the network server entitlement |
| Settings and state | `~/Library/Application Support/photo-viewer` | The same path inside the app's container |
| Updates | Mac Tools or a manual build | The App Store |

Its own identifier gives the store edition its own container, preferences, saved culls and Quick Look extension. Nothing carries over from a direct install, and Mac Tools leaves a copy with another identifier alone. Both editions are named `Latent.app`, so they cannot share a folder.

What changed in code, all of it behind the sandbox check:

- `VimKeymap.makeBookmark` and `resolveFolderReference` use security-scoped options. Resolving still only compares paths; it never starts access to a folder.
- `RecentFolders` stores a bookmark per entry and regains access to its entries at launch.
- `AppState.loadFolder` asks through `NSOpenPanel` before loading a path the app cannot read. A cancelled prompt changes nothing.
- `ArchiveExtractor.locate` returns nothing, so RAR and 7z stop at a clear message.

The tests, `pv-pipeline` and the CI build all run unsandboxed, so they cover the direct build's branches. The sandbox branches compile in CI and are otherwise unproven.

## Entitlements

`AppStore/Latent.entitlements`:

- `com.apple.security.app-sandbox`
- `com.apple.security.files.user-selected.read-write`: recipes are saved next to each photo, Export Copy writes beside its source, Move to Trash moves files.
- `com.apple.security.files.bookmarks.app-scope`: recents and saved culls across launches.
- `com.apple.security.network.server`: the phone companion's listener.
- `com.apple.security.network.client`: the map view's tiles, which MapKit fetches from Apple.

The Quick Look extension keeps `QuickLookExtension/LatentPreview.entitlements`: the sandbox and read-only access to the file being previewed. The packaging script fails if the extension gains write or network access, or if either bundle carries a temporary exception or `get-task-allow`. `verify.sh` requires the app to carry those five entitlements and no sixth.

The network entitlements add no network use. `SECURITY.md` already lists the map view and the phone companion as the two things the running app itself does on a network, both started by the user; its third item, the model download scripts, is not part of the store edition.

## Building

```sh
Latent/build-app-store.sh                       # ad hoc: structure and entitlements
LATENT_APP_STORE_IDENTITY="…" \
LATENT_APP_STORE_INSTALLER_IDENTITY="…" \
LATENT_APP_STORE_TEAM_ID="…" \
LATENT_APP_STORE_PROFILE=/path/to/app.provisionprofile \
LATENT_APP_STORE_PREVIEW_PROFILE=/path/to/preview.provisionprofile \
Latent/build-app-store.sh                       # signed app and installer package
```

Identities, the team identifier and the profiles come from the environment only. None of them belongs in the repository. Output goes to `Latent/dist/app-store/`. Without `--from` the script first runs `scripts/build_app.sh --mac-tools-payload`, the Apple silicon build with no model weights.

Do not run an ad-hoc store build. Launching it creates the container `~/Library/Containers/dev.blumhardt.latent` under a throwaway signature and registers a second Quick Look extension; a later, properly signed copy then finds a container it does not own. `verify.sh` builds the ad-hoc store bundle and checks it statically.

## Prove before the first upload

Each item needs a development-signed sandboxed build on a real Mac. None has been tried.

1. **Open, browse, cull.** Open a folder from the panel, by drop and from Finder's Open With. Thumbnails, the folder tree below it, subfolder scans and the folder watcher all work, and keep and reject marks survive a relaunch.
2. **Recents after a relaunch.** Quit, reopen, click a recent: it loads without a prompt. Rename the folder in Finder, relaunch: the entry follows it. This is the security-scoped bookmark round trip, and it is the one most likely to need a fix.
3. **One photo from Finder.** Open With on a single photo shows the Allow panel at its folder; allowing loads the folder with that photo selected, cancelling leaves the window as it was.
4. **Go Up** past the folder that was opened shows the same panel.
5. **Recipes and Export Copy.** Edit a recipe and export: the `.enhance.json` file and the `_enhanced` copy appear beside the photo.
6. **Move to Trash and Undo.** The photo lands in the Trash, and Undo brings it back. Undo moves the file out of `~/.Trash`, which a sandboxed app may not be allowed to read. If it fails, Undo needs another route before review.
7. **Archives.** A zip and a tar.gz open and clean up. Extraction runs `/usr/bin/unzip` and `/usr/bin/tar` under a `/bin/sh` supervisor that calls `/bin/ps`; the sandbox may refuse `ps`, which the supervisor treats as "keep waiting", so check that a cancelled extraction still returns. A RAR shows the store message.
8. **Phone companion.** Switch it on, pair a phone, browse and download. The local network prompt appears once.
9. **Map view.** Tiles load.
10. **Quick Look.** Space on a supported file in Finder shows Latent's preview with the store copy installed.
11. **No models.** The enhancement stages fall back or pass through and nothing errors. What the app tells the user about the missing models is part of the models decision below.
12. **Validation.** `xcrun altool --validate-app` or Transporter accepts the package. An Apple silicon only upload is reported to need a minimum system of macOS 12 or later, which 14.0 meets; the first validation confirms it. Whether more `Info.plist` keys are needed is not known yet.

## Only the account holder can do

- Register the identifiers `dev.blumhardt.latent` and `dev.blumhardt.latent.preview`.
- Create the Apple Distribution and Mac Installer Distribution certificates and one Mac App Store provisioning profile per identifier.
- Create the app record, answer the privacy, age rating and export questions, set the price, upload and submit. The phone companion's pairing uses cryptography (`PhotoServe/PairingManager.swift`), which the export question asks about.

## Decisions still open

- **Name.** "Latent - Film Photo Manager" is already on the App Store. This app needs another name or a suffix before a record can be created. The bundle is still named `Latent.app`.
- **Models.** The store bundle carries none, and a store user cannot run the Python scripts into the app's container in any reasonable way. As built, every model stage shows **Model not installed**, its help button opens the install section of the README, and the search and model errors name the conversion scripts. All of that sends a store customer to a terminal and has to change either way. The two ways out: ship the four models in the bundle (`THIRD_PARTY_MODELS.md` lists them as permissively licensed; each checkpoint's own terms need reading before they are sold inside an app, and the bundle grows by about 1.2 GB), or ship a viewer and culling edition with the model stages and search hidden. Until this is settled `build-app-store.sh` refuses any build that contains `Resources/Models` or `Resources/Tokenizer`.
- **Identifier.** `dev.blumhardt.latent` follows the namespace chosen for ScreenWren. It cannot change after the first upload.
- **Category.** `public.app-category.photography` is already set in `Info.plist`.
- **Architecture.** Apple silicon only, because of the Float16 pipeline. Intel Macs will not be offered the app.
