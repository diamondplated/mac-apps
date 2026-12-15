# Mac App Store edition

Sift can be packaged for the Mac App Store from the same source and the same
binaries as the direct build. This page says what differs, how to build the
package, what has not been proven yet, and what only the account holder can do.

**Status:** the sandbox code paths and the packaging script exist and are covered
by unit tests. On 2026-12-15 the packaging script ran on a Mac and a sandboxed copy,
signed with an Apple Development identity and no profile, was run by hand: items 1 to
10 below were tried and the results are recorded there. Items 11 and 12 need the
account holder. Nothing has been uploaded.

## What differs from the direct build

There is one binary. It asks at run time whether it is sandboxed (the system sets
`APP_SANDBOX_CONTAINER_ID` in every sandboxed process) and `Distribution` in
`SiftCore` turns that into three answers the rest of the code reads. The
packaging script changes the bundle in four more places.

| Area | Direct build | Sandboxed copy |
| --- | --- | --- |
| DuckDB extensions | Loads the ones already installed, offers to download Excel and Delta | Loads none, downloads none |
| Excel workbooks | Opened through the `excel` extension | Refused with a sentence that says to save as CSV |
| Delta tables | Opened through the `delta` extension | Refused |
| URLs (`https`, `s3`, `az`, `abfss`) | Off until turned on in Connections | Refused. **Open Location…** and **Connections…** are not in the menus or the sidebar |
| Saved connections file | Read at launch | Ignored and never written |
| Export | A path box and an overwrite switch | A save panel. The file is written to the temporary folder and moved to the picked place |
| Export formats | CSV, Parquet, JSON, Excel | CSV, Parquet, JSON |
| Bundle identifier | `io.github.diamondplated.sift` | `dev.blumhardt.sift`, written by the packaging script |
| Quick Look extension identifier | `io.github.diamondplated.sift.preview` | `dev.blumhardt.sift.preview` |
| Document types | Includes Excel workbooks | Excel types removed, so Finder never offers Sift for a file it would refuse |
| Privacy manifest | None | `AppStore/PrivacyInfo.xcprivacy` copied into `Contents/Resources` |

Why local files only: the store does not allow an app to download code after
install, and DuckDB's Excel, Delta, `httpfs` and Azure readers are extensions it
downloads. A store edition that reads them would have to carry them inside the
bundle, signed with the app. That is a later piece of work, not a setting.

What still works exactly as in the direct build: CSV, TSV, JSON, NDJSON and
Parquet files, folders of them, filtering, sorting, the SQL box, profiling, and
Quick Look previews.

The store edition has its own bundle identifier, so it has its own preferences,
its own recent files and its own container. Nothing carries over from a direct
build on the same Mac. The identifier cannot change after the first upload.

Entitlements are in `AppStore/`:

- `Sift.entitlements`: App Sandbox, and read-write access to files the person
  picks. Nothing else. No network client, no network server, no temporary
  exceptions, no library-validation exception.
- `SiftPreview.entitlements`: App Sandbox, and read-only access to the file Quick
  Look hands over.

`ITSAppUsesNonExemptEncryption` is deliberately not set. DuckDB carries mbedTLS,
and whether that counts is a statement the account holder makes in App Store
Connect, not something a build script should answer.

## Build the package

```sh
# Structure check only. Ad hoc, cannot be uploaded, should not be run.
./build-app-store.sh

# Upload candidate.
SIFT_APP_STORE_IDENTITY='<Apple Distribution identity>' \
SIFT_APP_STORE_INSTALLER_IDENTITY='<Mac Installer Distribution identity>' \
SIFT_APP_STORE_TEAM_ID='<team identifier>' \
SIFT_APP_STORE_PROFILE=/path/to/Sift.provisionprofile \
SIFT_APP_STORE_PREVIEW_PROFILE=/path/to/SiftPreview.provisionprofile \
./build-app-store.sh
```

The result is `dist/app-store/Sift.app` and, with an installer identity,
`dist/app-store/Sift-<version>.pkg`. `--from APP` signs an existing direct build
instead of compiling, and `--output DIR` writes somewhere else.

Identities, the team identifier and profiles come from the environment only.
Never commit them. The team identifier and the profiles go together: the
identifiers the team adds to the signature are restricted, and macOS refuses to
start a copy that carries them without a matching profile.

The script signs from the inside out (the DuckDB library, then the extension,
then the app, never `--deep`), verifies the result, and refuses to finish when
either bundle lacks the sandbox, when the extension can write, or when
`get-task-allow`, a library-validation exception or a network entitlement shows
up on either one.

### Do not run an ad-hoc sandboxed copy

The first launch of a sandboxed app creates
`~/Library/Containers/dev.blumhardt.sift`, owned by the signature that launched
it. An ad-hoc signature changes with every build, so later builds can be refused
access to that container or raise a prompt. Test the sandbox with a stable
identity (an Apple Development identity is enough) and the same team settings on
every build.

## Prove before the first upload

Run on 2026-12-15 on a Mac with one Apple Development identity and no Apple
Distribution identity, no Mac Installer Distribution identity and no Mac provisioning
profile. The store copy was signed with the development identity and no team
identifier or profile (the sandbox entitlements need neither), from the same
`dist/Sift.app` as the ad-hoc build, and driven through the real window with
`open`, the menu bar, the open and save panels and a real drag out of Finder.
Fixtures were a small CSV, a small Parquet file and a folder of two Parquet files.

1. **Proven.** `./build-app.sh` and `./build-app-store.sh` (ad hoc, and again with
   the development identity through `--from`) ran to the end and every check in the
   script passed. No keychain prompt appeared.
2. **Proven**, all four routes, on files the app had no earlier grant for: `open -a`
   with a file (what Finder's double click and Open With send), the open panel,
   Open Recent, and a real drag from a Finder window onto the grid. The dropped file
   was refused by `read_csv` a minute earlier and opened after the drop, so the grant
   does arrive with the dropped URL.
3. **Proven** for a folder of two Parquet files opened from the open panel route and
   from `open -a`: both files were read (the union showed every row of both).
4. **Proven.** After quitting and relaunching, Open Recent listed the files and the
   folder, and choosing each one loaded it.
5. **Proven.** The save panel wrote Parquet, CSV and JSON to a picked folder, and
   Replace on an existing file rewrote it (its modification time moved).
6. **Not proven, partly checked.** A sort larger than memory was not run: the Mac's
   limit is 12.7 GiB and the test would have needed more than that on a shared
   machine. What was read from the running sandboxed copy:
   `current_setting('temp_directory')` is `.sift/stage.duckdb.tmp` inside the
   container, because the engine's database is a file in `.sift/` and DuckDB spills
   beside it, so a spill has a writable place. Still open until a real spill is run.
7. **Proven.** `read_csv` of a file the app had no grant for gave
   `IO Error: Cannot open file ...: Operation not permitted` and the app carried on.
   It showed as two identical red banners; fixed in this change (one row now).
   (`read_csv('/etc/hosts')` works, as that file is readable by every sandboxed app.)
8. **Proven.** The app, the extension and the DuckDB library, all signed with one
   identity under the hardened runtime and no library-validation exception, started,
   opened files and ran queries.
9. **Proven.** Quick Look (`qlmanage -p`) previewed CSV, JSON and Parquet files, and
   the process that drew them was the store copy's extension. Both editions' extensions
   are registered at once when both copies sit on a Mac, so check which one answered.
10. **Proven** for Help > Sift Documentation (the default browser came to the front
    on the page). Report an Issue goes through the same call and was not clicked.
11. **Not proven.** The reason codes were compared with the API use in the source:
    `UserDefaults` (CA92.1), file timestamps on files the person picked and on the
    app's own staged files (3B52.1, C617.1), and free space read before a write
    (E174.1) all fit what the code does. Apple's current list was not fetched and
    nothing was uploaded, so this is a reading, not a check.
12. **Not proven.** Needs the account holder: App Store Connect and distribution
    certificates and profiles.

The direct build also started, opened a CSV and a Parquet file and showed the
notices from Help > Acknowledgements (the file opens in the default text editor).

## Only the account holder can do

- Create the Apple Distribution and Mac Installer Distribution certificates.
- Register `dev.blumhardt.sift` and `dev.blumhardt.sift.preview` and create their
  Mac App Store profiles.
- Accept the Paid Apps Agreement and complete tax and banking, which a paid app
  needs before it can go on sale.
- Create the app record, pick the category and price, set the age rating, and
  answer the privacy and export-compliance questions.
- Publish the privacy policy and support pages the listing must link to.
- Upload the package and submit it for review.

## Decisions still open

- **Bundle identifier.** `dev.blumhardt.sift` follows the ScreenWren store
  edition. It is fixed at the first upload.
- **Excel and Delta.** Bundling the extensions inside the app would bring both
  back. Until then the listing must not promise them.
- **Install location.** Both editions are named `Sift.app`, so they cannot sit in
  the same folder, and Mac Tools manages the direct copy in `/Applications`.
- **Category.** `Info.plist` says Developer Tools. It must match the listing.
