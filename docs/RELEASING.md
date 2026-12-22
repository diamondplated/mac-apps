# Releasing Mac Tools

Mac Tools bundles DockPeek, ScreenWren, ScrollSplit, LinkRoutes, StayLit, MixBar, RightHere, Latent, Sift, and Sparkle 2.11.0. Source lives in `diamondplated/mac-apps` (formerly `mac-tools`). Public binaries and signed update feeds live in [diamondplated/mac-tools-releases](https://github.com/diamondplated/mac-tools-releases/releases), a downloads-only repository. Ordinary `./build-app.sh` produces a universal local package; `./scripts/release.sh` prepares an isolated, verified distribution in `dist/release/`. Neither command installs apps. All CI runs on Andrew's `air` self-hosted Mac; releases run on a separate release-only runner on the same Mac (see [Release runner](#release-runner)).

Releases are **Developer ID signed and notarized** from version **1.7.0** (build 13) on. Every release up to 1.6.0 used the persistent local certificate and was not notarized. The `mac-tools` Sparkle key is in the native Keychain, and its public key is committed in the manager plist. No private key was exported.

## The certificate change in 1.7.0

Mac Tools refuses to manage an installed app whose signer is not the signer of its own bundled copy. A Developer ID build would therefore have refused every app that 1.6.0 and earlier installed. `InstallationStore.acceptedRequirements` names the one exception: when the bundled copy is Developer ID signed, an installed copy with the same bundle identifier signed by the project's previous certificate is also accepted. That lets the new manager read its settings, update it and remove it. A locally signed build gets no such exception, and any other signer is still refused.

Keep the exception while anyone may still have an app from 1.6.0 or earlier. To check it against real signatures, point the test at the `Contents/Resources/Applications` folder of a 1.6.0 download and of a Developer ID build:

```sh
MACTOOLS_PREVIOUS_APPS_FIXTURE=<1.6.0 folder> MACTOOLS_DEVELOPER_ID_APPS_FIXTURE=<new folder> \
    swift test --package-path MacTools --filter testDeveloperIDPayloadsTakeOverAppsFromThePreviousCertificate
```

Going back to `--local` would lock the manager out of the Developer ID apps in the same way, so `release.sh` refuses `--local --publish`. Installing a locally signed manager on your own Mac with `./install-app.sh` has the same effect there until the released one is back.

## Native keychain setup

Preserve the existing credentials on Andrew's release runner. When enabling notarization or preparing another runner:

1. Install a valid **Developer ID Application** certificate and its private key in the runner user's login keychain. An Apple Development or self-signed certificate cannot substitute for Developer ID notarization. Set `DEVELOPER_ID_APPLICATION_IDENTITY` to that identity's name or fingerprint.
2. Run `xcrun notarytool store-credentials mac-tools-notary` interactively and provide the Apple credentials there. Set `NOTARYTOOL_PROFILE=mac-tools-notary`. Passwords and private keys remain in the native keychain.
3. Use the official [Sparkle 2.11.0 distribution](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.0). Set `SPARKLE_TOOLS_DIR` to its `bin` directory; resolved SwiftPM artifact `bin` directories are also detected automatically. The existing key uses account `mac-tools`; `"$SPARKLE_TOOLS_DIR/generate_keys" --account mac-tools -p` prints only its public key for comparison with `SUPublicEDKey`. Keep using that key for subsequent releases. Do not generate a replacement key or commit private key material.
4. Permit the official Sparkle signing tools to read that key when Keychain Access asks. Unattended runs need an unlocked, accessible login keychain. Never work around this by copying private keys into GitHub Secrets.

The `DEVELOPER_ID_APPLICATION_IDENTITY` and `NOTARYTOOL_PROFILE` repository variables have been set since December 18, 2026, so the Developer ID and notary setup exists. Notarized release preflight still fails if the certificate, private key or notary profile is not usable on the runner. A successful local package does not establish notarization.

Configure these nonsecret **repository variables on the private source repository**, where `.github/workflows/release.yml` runs:

| Variable | Value or purpose |
| --- | --- |
| `MACTOOLS_RELEASE_REPOSITORY` | `diamondplated/mac-tools-releases` (also derived from the plist if unset). |
| `LOCAL_SIGNING_IDENTITY` | Name or fingerprint of the existing persistent local certificate; required for `signedlocal` workflow runs because ignored signing files are absent from a fresh checkout. |
| `SPARKLE_TOOLS_DIR` | Optional absolute path to the official 2.11.0 `bin` directory on the runner. Leave unset to resolve the pinned SwiftPM tools. |
| `DEVELOPER_ID_APPLICATION_IDENTITY` | Valid Developer ID Application identity name/fingerprint. |
| `NOTARYTOOL_PROFILE` | Existing native notarytool keychain profile name. |

The current official tool installation is `.build/sparkle-tools-2.11.0/bin` inside the runner's own checkout, one folder per Sparkle version. A stable configured path avoids separate Keychain access prompts for freshly resolved copies; a new version of `generate_appcast` may still ask once. Certificate/private keys, Sparkle signing key, and Apple credentials stay on the runner.

Configure the runner user's native `gh auth login` session with read access to the private source repository and release-write access to `diamondplated/mac-tools-releases`. The workflow intentionally uses that native session for publication: the source repository's automatic workflow token cannot publish to a separate repository. Do not add private keys or Apple passwords to GitHub Secrets.

Dispatch **Release Mac Tools** with the next version and mode **notarized**, the default, which fails closed if the Developer ID identity or the notary profile is unusable. A published version must not be reused. The publish checkbox defaults off. The job uses `[mac-tools-release]`, the release-only runner below; no hosted runner fallback exists.

## Release runner

PR and push CI runs on the shared `air` runner, which starts each job in a fresh security session (`SessionCreate`). That isolation keeps CI away from the owner's credentials, and it also leaves the login keychain locked, so the Sparkle key is unreadable there (#72). Releases therefore use a second runner on the same Mac:

- Registered to this repository with `--no-default-labels --labels mac-tools-release`, so no job asking for `self-hosted`, `macOS` or `air` can land on it. Only `release.yml` should name that label; the guard below is what enforces it.
- Installed with `./svc.sh install` as a GUI LaunchAgent, then `SessionCreate` removed from its plist (`plutil -remove SessionCreate <plist>`) before `./svc.sh start`, so jobs share the owner's unlocked login session.
- Its `.env` sets `ACTIONS_RUNNER_HOOK_JOB_STARTED` to a copy of [`scripts/release-runner/release-guard.sh`](../scripts/release-runner/release-guard.sh) kept in the runner directory, outside any checkout. The hook fails closed: it refuses every job that is not a `workflow_dispatch` of `.github/workflows/release.yml` on `refs/heads/main` in this repository, triggered by the owner. A fork PR that edits a workflow to target the label is rejected before any step runs. On a refusal the hook prints the values it checked. After changing the committed guard, re-copy it into the runner directory and confirm with `cmp` that the two match; CI tests the committed copy only.
- A re-run of an older release run still reports `refs/heads/main` but executes that run's original commit. Dispatch a new run rather than re-running an old one.

The shared runner keeps `SessionCreate`; never remove it there.

## Diagnose release preflight

For a credential-only workflow check, select **signedlocal**, enable **preflight_only**, and leave **publish** off. Supply the version already committed in the manager plist. This runs the same preflight as a real release, including the official `generate_keys --account mac-tools -p` comparison with `SUPublicEDKey`, and skips app tests, app builds, release signing, publication and artifact upload. Selecting both preflight_only and publish fails before credential checks. It reads the existing key in memory; it is not a credential-free diagnostic.

`./scripts/release.sh --local --preflight --noninteractive` remains available as a manual, no-UI identity diagnostic. It compiles a small helper that disables Keychain interaction before an exact Sparkle query and compares the key-derived public identity with `SUPublicEDKey`, emitting status only. It never writes, exports, replaces, unlocks or changes access to a key, and other flag combinations are rejected. **This helper has a different Keychain ACL identity** from the official tools, so its result says nothing about whether `generate_keys`, `sign_update` or `generate_appcast` can read the key. Use the workflow preflight above for that.

If Sparkle reports that the existing key is unavailable, do not replace it or export it. Check that the job ran on the release runner, that its LaunchAgent has no `SessionCreate`, and that the owner is logged in with the login keychain unlocked. Compare the configured official tool location (`SPARKLE_TOOLS_DIR`) with the one previously approved in Keychain Access; fresh SwiftPM artifact copies can have different paths. Do not broaden the item's ACL.

## Version and prepare

Update `CFBundleShortVersionString` (for example `1.2.0`) and increment the integer `CFBundleVersion` in `MacTools/Info.plist`. The build number must exceed every published release. Commit the release source before publishing; publishing requires a clean working tree. `release.json` records the exact source commit. When downloads use a separate repository, its release tag belongs to that repository; no private source is copied there.

```sh
./scripts/release.sh --notarized --version 1.2.0 --preflight
./scripts/release.sh --notarized --version 1.2.0
```

The manager's plist sets `SUAllowsPackageUpdates` to false: each release is one `.zip` app update, so an installed copy refuses any package-based update.

Notarized mode checks the Developer ID identity, authenticated notary profile, and matching Sparkle key **before building or publishing**. Every app, DockPeek included, builds from a separate source copy with the release identity and hardened runtime, and release refuses any payload whose designated requirement is not certificate-anchored. Each app is built in an isolated source copy (Latent and Sift from their tracked files only, so Latent's local model weights never ship and Sift's engine is fetched at its pinned checksum), notarized, stapled, and assessed before being embedded. Then the manager and complete Sparkle framework are signed inside out, the manager is notarized and stapled, and the final archive is regenerated. `codesign`, `stapler`, Gatekeeper, archive extraction, and Sparkle signature checks must all pass.

This order keeps payload tickets in place before the enclosing app is sealed. Apple issues tickets for nested code, but ZIP files themselves cannot be stapled. See Apple's [custom notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) and Sparkle's [custom signing instructions](https://sparkle-project.org/documentation/sandboxing/#code-signing).

## Local signed distribution

A local build remains available for testing when Apple notarization credentials are missing. Do not publish one after 1.7.0 (see [the certificate change](#the-certificate-change-in-170)):

```sh
./scripts/release.sh --local --version 1.2.0 --preflight
./scripts/release.sh --local --version 1.2.0
```

Set `SCREENWREN_SIGNING_IDENTITY` to the persistent local certificate, or use the existing ignored `ScreenWren/.screenwren-signing-identity` file. Ad-hoc local releases are refused. Release notes explicitly say **“Locally signed; not notarized.”** The build still signs its update archive and appcast with the Sparkle key, but does not claim Gatekeeper acceptance. Other Macs may require manual approval. Local self-signed/ad-hoc development packages disable library validation so the bundled Sparkle framework can load; Developer ID distribution retains library validation.

Local and notarized outputs use different directories (`v1.2.0-local` and `v1.2.0-notarized`). Existing release output is never silently replaced: move it aside explicitly before rebuilding.

## Review and publish

Review the prepared app, release notes, signed `appcast.xml`, archive signature, SHA256 checksums, and notarization receipts when applicable. Version-specific notes in `docs/releases/X.Y.Z.md` are required (preflight fails without them) and are included before the feed and notes are signed. Every release runs all six packages' tests before signing, and `--publish` also requires `HEAD` to be on `origin/main`. The appcast is served from:

`https://github.com/diamondplated/mac-tools-releases/releases/latest/download/appcast.xml`

`SUFeedURL` is set to that feed; `MacToolsReleasesURL` is `https://github.com/diamondplated/mac-tools-releases/releases`. `MACTOOLS_RELEASE_REPOSITORY` defaults to that feed's repository and, when supplied, must match it. Preflight rejects empty URLs, a private download repository, or inconsistent locations. `MACTOOLS_SOURCE_REPOSITORY` defaults to `diamondplated/mac-apps` (formerly `mac-tools`; GitHub redirects the old name) and is used only for source provenance and older release checks. No app source or signing credentials are published to the download repository.

For 1.2.0, the archive URL is `https://github.com/diamondplated/mac-tools-releases/releases/download/v1.2.0/Mac-Tools-1.2.0.zip`. Each update uses its own immutable versioned URL. Both the archive signature and embedded feed signature are checked before publishing. Modifying the feed or release notes invalidates their signature; regenerate them with Sparkle's official tools. [Sparkle documents signed feeds and archive signatures here](https://sparkle-project.org/documentation/).

The script publishes only when explicitly passed `--publish` during a fresh release run:

```sh
./scripts/release.sh --local --version 1.2.0 --publish
```

Use `--notarized` instead to publish a Developer ID signed, notarized release. Once 1.2.0 is published, increment the version and build for the next release; do not overwrite its assets.

It refuses an existing version release and checks the build number against previous release metadata/appcasts (falling back to source tags for older releases). The script uploads the ZIP, appcast, signed release notes, archive signature, checksums, and source provenance into a draft release. It finds that draft in the authenticated release list, fetches its exact ID, and checks all six assets' names, upload states, sizes, and SHA256 digests before publishing that ID and marking it latest. Failed uploads leave an unpublished draft for inspection, so the live feed cannot point at a partially uploaded release. A failed preflight or verification publishes nothing. The workflow supports the same explicit choice and stores verified artifacts even without publishing.

To inspect a retained draft against the original verified local output, run `python3 scripts/verify-release-draft.py diamondplated/mac-tools-releases X.Y.Z dist/release/vX.Y.Z-local`. This is read-only and prints the validated release ID. Add `--publish` only when publication is authorized; it validates again before publishing by ID. Keep the original signed files and source provenance rather than rebuilding or overwriting assets.

After publishing, test a real older installed manager against the new feed: check for updates, confirm the offered version, install the update, relaunch, and verify the managed tool versions. Unit tests and packaging validation alone do not establish a successful end-to-end update on another Mac.

## Verified 1.1.0 release

On October 10, 2026, the [1.1.0 release](https://github.com/diamondplated/mac-tools-releases/releases/tag/v1.1.0) passed anonymous feed/archive download checks, byte comparisons with the local release, and official Sparkle signature verification. A modified feed failed signature verification.

On Andrew's Mac, a persistently signed fixture of the current updater stamped as version 1.0.0/build 1 received the public 1.1.0 offer, downloaded it, installed it, and relaunched through Sparkle. The installed version 1.1.0/build 2 matched the published app's complete bundle, including file modes and literal symlink targets. This exercises the update mechanism; the fixture is not the historical 1.0.0 app, which did not have an updater.

ScreenWren's included payload was then installed through Mac Tools. Both installed tools matched the release payloads and passed signature checks. Their complete settings snapshots were unchanged. Both login items were enabled and running from their expected `/Applications` bundles; the one-time next-login check remains armed. This evidence covers this Mac and does not establish notarization or a completed new-login test.

## Verified 1.2.0 workbench

On October 10, 2026, `./verify.sh` passed all five packages' tests, universal builds, preserved payload signatures, self-checks, and archive round-trip comparisons. A final spacing adjustment was packaged with `./build-app.sh --reuse-payloads`, which repeated the assembled bundle and archive checks.

Native UI checks covered all six utility pages, real startup/sleep/process evidence, a successful DNS and HTTP 200 check against Apple's website, a two-file local storage scan, a subsequent 1 MB growth comparison, and the file-review sheet followed by Cancel. ScrollSplit opened disabled; LinkRoutes correctly previewed the Chrome fallback without changing the default browser. A centralized LinkRoutes draft survived sidebar navigation and was discarded without being saved. Hardware scrolling after permission consent and default-browser routing remain explicit user setup steps.

The corrected manager installer and ScreenWren's persistent-signing installer preserved DockPeek and ScreenWren's complete existing settings snapshots, including enabled login registrations. The new apps were updated through the manager. Ten login-preservation regression tests and eight isolated installer fixtures cover enabled, disabled, rollback, cleanup, and registration-denial cases. The existing one-time next-login check remains pending and needs no baseline update; it reads the installed apps' current state at the next login.
