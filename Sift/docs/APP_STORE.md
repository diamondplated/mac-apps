# Mac App Store edition

Sift can be packaged for the Mac App Store from the same source and the same
binaries as the direct build. This page says what differs, how to build the
package, what has not been proven yet, and what only the account holder can do.

**Status:** the sandbox code paths and the packaging script exist and are covered
by unit tests. No sandboxed copy has been run, the packaging script has never run
on a Mac, and nothing has been uploaded. Treat the checklist under "Prove before
the first upload" as open until someone has run it.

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

None of these has been run. Each one is a behaviour the sandbox can change:

1. `./build-app-store.sh` runs to the end on a Mac. It has only been
   syntax-checked.
2. A file opened from the open panel, from Finder (double click and **Open
   With**), and by dropping it on the window all load. The drop path is the one
   to watch: the grant has to arrive with the dropped URL.
3. A folder of Parquet files opens from the open panel and reads every file.
4. **Open Recent** reopens a file after quitting and relaunching. The sandbox
   keeps recent-document grants only for URLs the system recorded; if this
   fails, recents need security-scoped bookmarks.
5. Export through the save panel writes CSV, Parquet and JSON to a picked
   folder, and replaces an existing file when the panel is told to.
6. A sort or group over a file larger than memory finishes. DuckDB has no
   `temp_directory` set and may try to spill beside the source file, which the
   sandbox will refuse.
7. `read_csv('/some/other/path.csv')` typed in the SQL box fails with a plain
   permission error and does not crash or hang.
8. The DuckDB library loads under the hardened runtime with one signing identity
   across app, extension and library, with no library-validation exception.
9. Quick Look previews still work for CSV, JSON and Parquet from the store copy.
10. The Help menu links open in the browser.
11. The reason codes in `AppStore/PrivacyInfo.xcprivacy` match Apple's current
    list. They were written from the API use in the source (`UserDefaults`, file
    timestamps, free disk space) and have not been checked against Apple's
    documentation or run through an upload.
12. App Store Connect accepts the package. Unknown until tried: whether it wants
    the provisioning profiles, and whether a bundle assembled outside Xcode needs
    further Info.plist keys.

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
