import Foundation
import Security
import XCTest
@testable import MacToolsCore

final class InstallationStoreTests: XCTestCase {
    private var root: URL!
    private var store: InstallationStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("MacToolsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = InstallationStore(payloadDirectory: root.appendingPathComponent("Payload"), userDirectory: root.appendingPathComponent("UserApps"), systemDirectory: root.appendingPathComponent("SystemApps"))
        store.osVersion = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
        store.verifySignature = { _, _ in }
        store.verifyInstalledIdentity = { _, _, _ in }
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func fixture(in directory: URL, app: ManagedApp = .dockPeek, release: String = "1.0", build: String = "1", content: String = "original", identifier: String? = nil, filename: String? = nil) throws -> URL {
        let url = directory.appendingPathComponent(filename ?? app.payloadFilename)
        let executableDirectory = url.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: executableDirectory, withIntermediateDirectories: true)
        let executable = executableDirectory.appendingPathComponent(app.name)
        try Data(content.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let metadata: [String: Any] = ["CFBundleIdentifier": identifier ?? app.bundleIdentifier, "CFBundlePackageType": "APPL", "CFBundleExecutable": app.name, "CFBundleShortVersionString": release, "CFBundleVersion": build, "LSMinimumSystemVersion": "\(app.minimumOSMajor).0"]
        let plist = try PropertyListSerialization.data(fromPropertyList: metadata, format: .xml, options: 0)
        try plist.write(to: url.appendingPathComponent("Contents/Info.plist"))
        return url
    }

    func testUntrustedSignerIsRejectedBeforeEveryManagementOperation() throws {
        let installed = try fixture(in: store.userDirectory, filename: "Renamed.app")
        try fixture(in: store.payloadDirectory!, release: "2.0")
        let original = try store.fingerprint(installed)
        store.verifyInstalledIdentity = { _, _, _ in throw AppManagerError.message("Untrusted signer") }
        // existing() is also the shared preflight used by AppManager.openInstalled.
        XCTAssertThrowsError(try store.existing(.dockPeek))
        XCTAssertThrowsError(try store.settings(.dockPeek))
        XCTAssertThrowsError(try store.install(.dockPeek, scope: .user))
        XCTAssertThrowsError(try store.uninstall(.dockPeek))
        XCTAssertEqual(try store.fingerprint(installed), original)
    }

    func testRealAdHocManagedIdentifierCannotAuthorizeAnInstalledCopy() throws {
        let installed = try fixture(in: store.userDirectory)
        let payload = try fixture(in: store.payloadDirectory!, release: "2.0")
        for bundle in [installed, payload] {
            let executable = bundle.appendingPathComponent("Contents/MacOS/DockPeek")
            try FileManager.default.removeItem(at: executable)
            try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: executable)
            try command("/usr/bin/codesign", ["--force", "--sign", "-", "--timestamp=none", bundle.path])
            try command("/usr/bin/codesign", ["--verify", "--strict", bundle.path])
        }
        let productionStore = InstallationStore(payloadDirectory: store.payloadDirectory,
            userDirectory: store.userDirectory, systemDirectory: store.systemDirectory)
        XCTAssertThrowsError(try productionStore.existing(.dockPeek))
        XCTAssertThrowsError(try productionStore.settings(.dockPeek))
        XCTAssertThrowsError(try productionStore.install(.dockPeek, scope: .user))
        XCTAssertThrowsError(try productionStore.uninstall(.dockPeek))
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.path))
    }

    func testPersistentSigningFixtureAcceptsMatchingCopyAndRejectsAdHocImpostor() throws {
        guard let path = ProcessInfo.processInfo.environment["MACTOOLS_SIGNED_DOCKPEEK_FIXTURE"] else {
            throw XCTSkip("Set MACTOOLS_SIGNED_DOCKPEEK_FIXTURE to an existing persistently signed DockPeek build.")
        }
        let payload = store.payloadDirectory!.appendingPathComponent("DockPeek.app")
        let installed = store.userDirectory.appendingPathComponent("DockPeek.app")
        for directory in [store.payloadDirectory!, store.userDirectory] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        // Read signed public bytes only: never look up a signing key or modify the original.
        try FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: payload)
        try FileManager.default.copyItem(at: payload, to: installed)
        let productionStore = InstallationStore(payloadDirectory: store.payloadDirectory,
            userDirectory: store.userDirectory, systemDirectory: store.systemDirectory)
        XCTAssertEqual(try productionStore.existing(.dockPeek)?.path, installed.path)
        try InstallationStore.checkInstalledIdentity(installed, payload: payload, app: .dockPeek)

        try FileManager.default.removeItem(at: installed)
        let impostor = try fixture(in: store.userDirectory)
        let executable = impostor.appendingPathComponent("Contents/MacOS/DockPeek")
        try FileManager.default.removeItem(at: executable)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: executable)
        try command("/usr/bin/codesign", ["--force", "--sign", "-", "--timestamp=none", impostor.path])
        try command("/usr/bin/codesign", ["--verify", "--strict", impostor.path])
        XCTAssertThrowsError(try InstallationStore.checkInstalledIdentity(impostor, payload: payload, app: .dockPeek))
        XCTAssertThrowsError(try productionStore.existing(.dockPeek))
        XCTAssertThrowsError(try productionStore.settings(.dockPeek))
        XCTAssertThrowsError(try productionStore.install(.dockPeek, scope: .user))
        XCTAssertThrowsError(try productionStore.uninstall(.dockPeek))
        XCTAssertTrue(FileManager.default.fileExists(atPath: impostor.path))
    }

    func testOnlyADeveloperIDPayloadAcceptsThePreviousCertificate() throws {
        for app in ManagedApp.allCases {
            let local = InstallationStore.acceptedRequirements(payloadLeaf: "00", payloadIsDeveloperID: false, app: app)
            XCTAssertNil(local.previous, app.name)
            let apple = InstallationStore.acceptedRequirements(payloadLeaf: String(repeating: "a", count: 40), payloadIsDeveloperID: true, app: app)
            let previous = try XCTUnwrap(apple.previous)
            XCTAssertTrue(previous.contains("identifier \"\(app.bundleIdentifier)\" and certificate leaf"), app.name)
            for text in [apple.current, previous, InstallationStore.developerIDRequirement] {
                var parsed: SecRequirement?
                XCTAssertEqual(SecRequirementCreateWithString(text as CFString, [], &parsed), errSecSuccess, text)
            }
        }
    }

    /// The real thing, on real signatures: the apps an earlier release installed (its bundled
    /// copies will do) against the bundled copies of a Developer ID build. Works on temporary
    /// copies; never opens an app and never looks up a signing key.
    func testDeveloperIDPayloadsTakeOverAppsFromThePreviousCertificate() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let previousPath = environment["MACTOOLS_PREVIOUS_APPS_FIXTURE"], let applePath = environment["MACTOOLS_DEVELOPER_ID_APPS_FIXTURE"] else {
            throw XCTSkip("Set MACTOOLS_PREVIOUS_APPS_FIXTURE and MACTOOLS_DEVELOPER_ID_APPS_FIXTURE to the Resources/Applications folders of an older and a Developer ID build.")
        }
        let previousApps = URL(fileURLWithPath: previousPath), appleApps = URL(fileURLWithPath: applePath)
        let production = InstallationStore(payloadDirectory: appleApps, userDirectory: store.userDirectory, systemDirectory: store.systemDirectory)
        // The manager that is out there today must not be loosened by any of this.
        let older = InstallationStore(payloadDirectory: previousApps, userDirectory: store.userDirectory, systemDirectory: store.systemDirectory)
        try FileManager.default.createDirectory(at: store.userDirectory, withIntermediateDirectories: true)
        for app in ManagedApp.allCases {
            let installed = store.userDirectory.appendingPathComponent(app.payloadFilename)
            try FileManager.default.copyItem(at: previousApps.appendingPathComponent(app.payloadFilename), to: installed)
            XCTAssertEqual(try production.existing(app)?.path, installed.path, app.name)
            try production.install(app, scope: .user)
            XCTAssertEqual(try production.existing(app)?.path, installed.path, app.name)
            XCTAssertEqual(try production.fingerprint(installed), try production.fingerprint(appleApps.appendingPathComponent(app.payloadFilename)), app.name)
            XCTAssertThrowsError(try older.existing(app), app.name)

            // The same bundle re-signed by nobody in particular, and another app's bundle, stay refused.
            try command("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", "--timestamp=none", installed.path])
            XCTAssertThrowsError(try production.existing(app), app.name)
            let other = ManagedApp.allCases.first { $0 != app }!
            XCTAssertThrowsError(try InstallationStore.checkInstalledIdentity(previousApps.appendingPathComponent(other.payloadFilename), payload: appleApps.appendingPathComponent(app.payloadFilename), app: app), app.name)
            try FileManager.default.removeItem(at: installed)
        }
    }

    private func command(_ executable: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let message = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw AppManagerError.message(String(decoding: message, as: UTF8.self))
        }
    }

    func testInstallToRequestedScope() throws {
        let source = try fixture(in: store.payloadDirectory!)
        try store.install(.dockPeek, scope: .user)
        let installed = try XCTUnwrap(store.existing(.dockPeek))
        XCTAssertEqual(installed.path, store.userDirectory.appendingPathComponent("DockPeek.app").path)
        XCTAssertEqual(try store.fingerprint(source), try store.fingerprint(installed))
    }

    func testUpdateUsesExistingSystemPathDespiteUserScope() throws {
        try fixture(in: store.systemDirectory)
        try fixture(in: store.payloadDirectory!, release: "1.1", content: "new")
        try store.install(.dockPeek, scope: .user)
        let installed = try XCTUnwrap(store.existing(.dockPeek))
        XCTAssertEqual(installed.path, store.systemDirectory.appendingPathComponent("DockPeek.app").path)
        XCTAssertEqual(try store.metadata(installed, app: .dockPeek).version.release, "1.1")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.userDirectory.appendingPathComponent("DockPeek.app").path))
    }

    func testRenamedInstallationIsUpdatedInPlace() throws {
        let installed = try fixture(in: store.userDirectory, filename: "Dock Peek Local.app")
        try fixture(in: store.payloadDirectory!, release: "1.2")
        try store.install(.dockPeek, scope: .system)
        XCTAssertEqual(try store.existing(.dockPeek)?.path, installed.path)
        XCTAssertEqual(try store.metadata(installed, app: .dockPeek).version.release, "1.2")
    }

    func testWrongIdentityIsNeverReplaced() throws {
        let conflict = try fixture(in: store.userDirectory, identifier: "other.app")
        try fixture(in: store.payloadDirectory!)
        XCTAssertThrowsError(try store.install(.dockPeek, scope: .user))
        XCTAssertTrue(FileManager.default.fileExists(atPath: conflict.path))
    }

    func testWrongPayloadIsRejected() throws {
        try fixture(in: store.payloadDirectory!, identifier: "other.app")
        XCTAssertThrowsError(try store.install(.dockPeek, scope: .user))
        XCTAssertNil(try store.existing(.dockPeek))
    }

    func testDuplicateInstallationsAreRejected() throws {
        try fixture(in: store.userDirectory)
        try fixture(in: store.systemDirectory)
        XCTAssertThrowsError(try store.existing(.dockPeek))
    }

    func testDowngradeDoesNotTouchExistingBundle() throws {
        let old = try fixture(in: store.userDirectory, release: "1.10")
        let hash = try store.fingerprint(old)
        try fixture(in: store.payloadDirectory!, release: "1.9")
        XCTAssertThrowsError(try store.install(.dockPeek, scope: .user))
        XCTAssertEqual(try store.fingerprint(old), hash)
    }

    func testLowerBuildDoesNotDowngrade() throws {
        try fixture(in: store.userDirectory, build: "10")
        try fixture(in: store.payloadDirectory!, build: "9")
        XCTAssertThrowsError(try store.install(.dockPeek, scope: .user))
    }

    func testSameVersionLocalRebuildChangesFingerprint() throws {
        let old = try fixture(in: store.userDirectory)
        let fresh = try fixture(in: store.payloadDirectory!, content: "rebuilt")
        XCTAssertNotEqual(try store.fingerprint(old), try store.fingerprint(fresh))
        try store.install(.dockPeek, scope: .user)
        XCTAssertEqual(try store.fingerprint(old), try store.fingerprint(fresh))
    }

    func testIdenticalContentHasIdenticalFingerprint() throws {
        let old = try fixture(in: store.userDirectory)
        let fresh = try fixture(in: store.payloadDirectory!)
        XCTAssertEqual(try store.fingerprint(old), try store.fingerprint(fresh))
    }

    func testCopyFailurePreservesExistingBundleAndCleansStaging() throws {
        let old = try fixture(in: store.userDirectory)
        let hash = try store.fingerprint(old)
        try fixture(in: store.payloadDirectory!, content: "new")
        store.copy = { source, destination in
            try FileManager.default.copyItem(at: source, to: destination)
            throw AppManagerError.message("Injected copy failure")
        }
        XCTAssertThrowsError(try store.install(.dockPeek, scope: .user))
        XCTAssertEqual(try store.fingerprint(old), hash)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.userDirectory.path), ["DockPeek.app"])
    }

    func testPostPlacementVerificationFailureRollsBack() throws {
        let old = try fixture(in: store.userDirectory)
        let hash = try store.fingerprint(old)
        try fixture(in: store.payloadDirectory!, content: "new")
        let target = old
        store.verifySignature = { url, _ in
            if url == target { throw AppManagerError.message("Injected final verification failure") }
        }
        XCTAssertThrowsError(try store.install(.dockPeek, scope: .user))
        XCTAssertEqual(try store.fingerprint(old), hash)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.userDirectory.path), ["DockPeek.app"])
    }

    func testCleanupFailureKeepsVerifiedUpdateAndReportsRecoveryFolder() throws {
        let installed = try fixture(in: store.userDirectory)
        try fixture(in: store.payloadDirectory!, release: "1.1", content: "new")
        store.removeTransaction = { _ in throw AppManagerError.message("Injected cleanup failure") }
        XCTAssertThrowsError(try store.install(.dockPeek, scope: .user)) { error in
            XCTAssertTrue(error.localizedDescription.contains("installed successfully"))
            XCTAssertTrue(error.localizedDescription.contains("launch at login"))
            XCTAssertTrue(error.localizedDescription.contains("Injected cleanup failure"))
        }
        XCTAssertEqual(try store.metadata(installed, app: .dockPeek).version.release, "1.1")
        let folders = try FileManager.default.contentsOfDirectory(at: store.userDirectory, includingPropertiesForKeys: nil)
        let recovery = try XCTUnwrap(folders.first { $0.lastPathComponent.hasPrefix(".MacTools-") })
        XCTAssertTrue(FileManager.default.fileExists(atPath: recovery.appendingPathComponent("Previous.app").path))
    }

    func testNewInstallVerificationFailureLeavesNoInstall() throws {
        try fixture(in: store.payloadDirectory!)
        let target = store.userDirectory.appendingPathComponent("DockPeek.app")
        store.verifySignature = { url, _ in
            if url == target { throw AppManagerError.message("Injected final verification failure") }
        }
        XCTAssertThrowsError(try store.install(.dockPeek, scope: .user))
        XCTAssertNil(try store.existing(.dockPeek))
    }

    func testBundleSymlinkIsRefused() throws {
        let source = try fixture(in: store.payloadDirectory!)
        try FileManager.default.createDirectory(at: store.userDirectory, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: store.userDirectory.appendingPathComponent("DockPeek.app"), withDestinationURL: source)
        XCTAssertThrowsError(try store.install(.dockPeek, scope: .user))
        XCTAssertThrowsError(try store.uninstall(.dockPeek))
    }

    func testExecutableSymlinkIsRefused() throws {
        let source = try fixture(in: store.payloadDirectory!)
        let executable = source.appendingPathComponent("Contents/MacOS/DockPeek")
        try FileManager.default.removeItem(at: executable)
        try FileManager.default.createSymbolicLink(at: executable, withDestinationURL: URL(fileURLWithPath: "/bin/sh"))
        XCTAssertThrowsError(try store.install(.dockPeek, scope: .user))
    }

    func testExternalResourceSymlinkIsRefused() throws {
        let source = try fixture(in: store.payloadDirectory!)
        try FileManager.default.createSymbolicLink(at: source.appendingPathComponent("Contents/External"), withDestinationURL: root)
        XCTAssertThrowsError(try store.install(.dockPeek, scope: .user))
        XCTAssertNil(try store.existing(.dockPeek))
    }

    func testUninstallMovesToInjectedTrashAndPreservesData() throws {
        let installed = try fixture(in: store.userDirectory)
        let hash = try store.fingerprint(installed)
        let destination = root.appendingPathComponent("Trash/DockPeek.app")
        store.trash = { url in
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: url, to: destination)
        }
        try store.uninstall(.dockPeek)
        XCTAssertNil(try store.existing(.dockPeek))
        XCTAssertEqual(try store.fingerprint(destination), hash)
    }

    func testUninstallWithoutInstallationFails() {
        XCTAssertThrowsError(try store.uninstall(.dockPeek))
    }

    func testUnsupportedOSIsRejectedBeforeCopy() throws {
        try fixture(in: store.payloadDirectory!, app: .screenWren)
        store.osVersion = OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)
        XCTAssertThrowsError(try store.install(.screenWren, scope: .user))
        XCTAssertNil(try store.existing(.screenWren))
    }

    func testAppleSiliconOnlyAppIsRejectedOnIntelBeforeCopy() throws {
        store.isAppleSilicon = false
        try fixture(in: store.payloadDirectory!, app: .latent)
        XCTAssertThrowsError(try store.install(.latent, scope: .user)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Apple silicon"))
        }
        XCTAssertNil(try store.existing(.latent))
        // Universal apps are unaffected on the same Mac.
        try fixture(in: store.payloadDirectory!, app: .sift)
        try store.install(.sift, scope: .user)
        XCTAssertNotNil(try store.existing(.sift))
    }

    private func settingsFixture(app: ManagedApp = .dockPeek, script: String, capability: Int? = 1) throws -> URL {
        let installed = try fixture(in: store.userDirectory, app: app, content: "#!/bin/sh\n" + script)
        let plist = installed.appendingPathComponent("Contents/Info.plist")
        var info = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any])
        info["MacToolsSettingsProtocolVersion"] = capability
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: plist)
        return installed
    }

    func testSettingsReadUsesExpectedCommandAndValidatesJSON() throws {
        try settingsFixture(script: """
        test "$1" = "--mac-tools-settings" && test "$2" = "read" || exit 8
        printf '%s' '{"schemaVersion":1,"app":"dockPeek","settings":{"enabled":true}}'
        """)
        let result = try store.settings(.dockPeek)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: result) as? [String: Any])
        XCTAssertEqual(json["app"] as? String, "dockPeek")
    }

    func testSettingsWriteTransportsExactJSONOnStdin() throws {
        try settingsFixture(script: """
        test "$1" = "--mac-tools-settings" && test "$2" = "write" || exit 8
        /bin/cat
        """)
        let patch = Data(#"{"schemaVersion":1,"app":"dockPeek","settings":{"enabled":false}}"#.utf8)
        XCTAssertEqual(try store.settings(.dockPeek, patch: patch), patch)
    }

    func testSettingsNonzeroExitSurfacesDiagnostics() throws {
        try settingsFixture(script: "printf '%s' 'The shortcut conflicts with another action.' >&2\nexit 9")
        XCTAssertThrowsError(try store.settings(.dockPeek)) { error in
            XCTAssertTrue(error.localizedDescription.contains("shortcut conflicts"))
        }
    }

    func testSettingsInvalidResponseRejected() throws {
        try settingsFixture(script: "printf '%s' '{\"schemaVersion\":1,\"app\":\"screenWren\"}'")
        XCTAssertThrowsError(try store.settings(.dockPeek))
    }

    func testOldAppDoesNotRunUnknownCommand() throws {
        let marker = root.appendingPathComponent("unexpected-launch")
        try settingsFixture(script: "touch '\(marker.path)'", capability: nil)
        XCTAssertThrowsError(try store.settings(.dockPeek))
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    func testSettingsRejectsInvalidPatchBeforeRunning() throws {
        let marker = root.appendingPathComponent("unexpected-write")
        try settingsFixture(script: "touch '\(marker.path)'")
        XCTAssertThrowsError(try store.settings(.dockPeek, patch: Data("not json".utf8)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    func testSettingsLargeDiagnosticsDoNotDeadlock() throws {
        try settingsFixture(script: "/usr/bin/head -c 100000 /dev/zero >&2\nprintf '%s' '{\"schemaVersion\":1,\"app\":\"dockPeek\"}'")
        XCTAssertFalse(try store.settings(.dockPeek).isEmpty)
    }

    func testSettingsTimeoutReturnsError() throws {
        try settingsFixture(script: "exec /bin/sleep 5")
        store.settingsTimeout = 0.05
        XCTAssertThrowsError(try store.settings(.dockPeek)) { error in
            XCTAssertTrue(error.localizedDescription.contains("did not respond"))
        }
    }

    @MainActor
    func testFailedUpdateReopensPreviousRunningAppAfterRollback() async throws {
        var actions: [String] = []
        do {
            try await AppManager.replaceAndRestoreRunningState(.dockPeek, wasRunning: true, replace: {
                actions.append("rollback")
                throw AppManagerError.message("Injected installation failure")
            }, reopen: { actions.append("reopen") })
            XCTFail("Expected the installation error")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Injected installation failure")
        }
        XCTAssertEqual(actions, ["rollback", "reopen"])
    }

    func testLoginPreservationReadsExplicitEnabledState() throws {
        try settingsFixture(script: "printf '%s' '{\"schemaVersion\":1,\"app\":\"dockPeek\",\"launchAtLogin\":true}'")
        XCTAssertTrue(try store.loginRegistrationToPreserve(.dockPeek))
    }

    func testDisabledLoginIsNotEnabledByAnUpdate() throws {
        try settingsFixture(script: "printf '%s' '{\"schemaVersion\":1,\"app\":\"dockPeek\",\"launchAtLogin\":false}'")
        XCTAssertFalse(try store.loginRegistrationToPreserve(.dockPeek))
    }

    func testLoginPreservationDoesNotLaunchLegacyOrUninstalledApps() throws {
        XCTAssertFalse(try store.loginRegistrationToPreserve(.dockPeek))
        let marker = root.appendingPathComponent("unexpected-launch")
        try settingsFixture(script: "touch '\(marker.path)'", capability: nil)
        XCTAssertFalse(try store.loginRegistrationToPreserve(.dockPeek))
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    func testAppsWithoutSettingsBridgeAreNeverQueried() throws {
        for app in ManagedApp.allCases where !app.supportsSettingsBridge {
            let marker = root.appendingPathComponent("unexpected-launch-\(app.rawValue)")
            // Even a bundle that claims the protocol must not be launched headlessly.
            try settingsFixture(app: app, script: "touch '\(marker.path)'")
            XCTAssertThrowsError(try store.settings(app)) { error in
                XCTAssertTrue(error.localizedDescription.contains("keeps its settings in the app"))
            }
            XCTAssertThrowsError(try store.settings(app, patch: Data(#"{"launchAtLogin":true}"#.utf8)))
            XCTAssertFalse(try store.loginRegistrationToPreserve(app))
            XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        }
    }

    func testStandaloneAppsInstallAndUpdateLikeUtilities() throws {
        for app in [ManagedApp.latent, .sift] {
            try fixture(in: store.payloadDirectory!, app: app, release: "2.0.1", build: "193")
            try store.install(app, scope: .user)
            let installed = try XCTUnwrap(store.existing(app))
            XCTAssertEqual(installed.lastPathComponent, app.payloadFilename)
            try FileManager.default.removeItem(at: store.payloadDirectory!.appendingPathComponent(app.payloadFilename))
            try fixture(in: store.payloadDirectory!, app: app, release: "2.0.2", build: "194", content: "new")
            try store.install(app, scope: .system)
            XCTAssertEqual(try store.existing(app)?.path, installed.path)
            XCTAssertEqual(try store.metadata(installed, app: app).version.build, "194")
        }
    }

    func testLoginPreservationRejectsAmbiguousSnapshot() throws {
        for json in [#"{"launchAtLogin":1}"#, #"{"launchAtLogin":"true"}"#, #"{}"#] {
            XCTAssertThrowsError(try InstallationStore.loginEnabled(in: Data(json.utf8)))
        }
    }

    func testLoginRestorationWritesOnlyEnabledPreferenceAndVerifiesResult() throws {
        try settingsFixture(script: """
        test "$2" = write || exit 8
        test "$(/bin/cat)" = '{"launchAtLogin":true}' || exit 9
        printf '%s' '{"schemaVersion":1,"app":"dockPeek","launchAtLogin":true}'
        """)
        XCTAssertNoThrow(try store.restoreLoginRegistration(.dockPeek))
    }

    func testLoginRestorationRequiresConfirmedEnabledRegistration() throws {
        try settingsFixture(script: "printf '%s' '{\"schemaVersion\":1,\"app\":\"dockPeek\",\"launchAtLogin\":false,\"loginStatus\":\"requiresApproval\"}'")
        XCTAssertThrowsError(try store.restoreLoginRegistration(.dockPeek)) { error in
            XCTAssertTrue(error.localizedDescription.contains("needs attention"))
        }
    }

    @MainActor
    func testUpdateRestoresLoginBeforeReopening() async throws {
        var actions: [String] = []
        try await AppManager.replaceAndRestoreRunningState(.dockPeek, wasRunning: true,
            replace: { actions.append("replace") },
            restoreRegistration: { actions.append("register") },
            reopen: { actions.append("reopen") })
        XCTAssertEqual(actions, ["replace", "register", "reopen"])
    }

    @MainActor
    func testRollbackRestoresLoginEvenWhenAppWasStopped() async throws {
        var actions: [String] = []
        do {
            try await AppManager.replaceAndRestoreRunningState(.dockPeek, wasRunning: false,
                replace: { actions.append("rollback"); throw AppManagerError.message("Failed update") },
                restoreRegistration: { actions.append("register") },
                reopen: { actions.append("unexpected reopen") })
            XCTFail("Expected update failure")
        } catch { XCTAssertEqual(error.localizedDescription, "Failed update") }
        XCTAssertEqual(actions, ["rollback", "register"])
    }

    @MainActor
    func testLoginRestorationFailureStillReopensAndSurfacesError() async throws {
        var reopened = false
        do {
            try await AppManager.replaceAndRestoreRunningState(.dockPeek, wasRunning: true,
                replace: {},
                restoreRegistration: { throw AppManagerError.message("Needs approval") },
                reopen: { reopened = true })
            XCTFail("Expected registration error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("installed successfully"))
            XCTAssertTrue(error.localizedDescription.contains("Needs approval"))
        }
        XCTAssertTrue(reopened)
    }

    @MainActor
    func testOneFailedUpdateDoesNotStopTheRest() async throws {
        var updated: [ManagedApp] = []
        do {
            try await AppManager.forEachReportingFailures([.dockPeek, .screenWren, .sift]) { app in
                if app != .sift { throw AppManagerError.message("Needs approval") }
                updated.append(app)
            }
            XCTFail("Expected the failures to be reported")
        } catch {
            XCTAssertEqual(error.localizedDescription, "DockPeek: Needs approval\n\nScreenWren: Needs approval")
        }
        XCTAssertEqual(updated, [.sift])
        try await AppManager.forEachReportingFailures(ManagedApp.allCases) { _ in }
    }

    @MainActor
    func testSuccessfulUpdateReopensPreviouslyRunningApp() async throws {
        var actions: [String] = []
        try await AppManager.replaceAndRestoreRunningState(.dockPeek, wasRunning: true, replace: {
            actions.append("install")
        }, reopen: { actions.append("reopen") })
        XCTAssertEqual(actions, ["install", "reopen"])
    }

    @MainActor
    func testFailedUpdateDoesNotStartPreviouslyStoppedApp() async throws {
        var reopened = false
        do {
            try await AppManager.replaceAndRestoreRunningState(.dockPeek, wasRunning: false, replace: {
                throw AppManagerError.message("Injected installation failure")
            }, reopen: { reopened = true })
            XCTFail("Expected the installation error")
        } catch { XCTAssertEqual(error.localizedDescription, "Injected installation failure") }
        XCTAssertFalse(reopened)
    }

    @MainActor
    func testRollbackReopenFailureRetainsBothErrors() async throws {
        do {
            try await AppManager.replaceAndRestoreRunningState(.dockPeek, wasRunning: true, replace: {
                throw AppManagerError.message("Injected installation failure")
            }, reopen: { throw AppManagerError.message("Injected reopen failure") })
            XCTFail("Expected the installation error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Injected installation failure"))
            XCTAssertTrue(error.localizedDescription.contains("Injected reopen failure"))
        }
    }
}
