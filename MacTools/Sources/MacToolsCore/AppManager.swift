import AppKit
import Foundation

@MainActor
public final class AppManager {
    private let store: InstallationStore
    private var operationInProgress = false

    public init(payloadDirectory: URL?, userApplicationsDirectory: URL? = nil, systemApplicationsDirectory: URL = URL(fileURLWithPath: "/Applications")) {
        store = InstallationStore(payloadDirectory: payloadDirectory, userDirectory: userApplicationsDirectory ?? InstallScope.user.directoryURL, systemDirectory: systemApplicationsDirectory)
    }

    public func inspect(_ app: ManagedApp) async -> ManagedAppState {
        let running = !runningApplications(app).isEmpty
        let store = store
        return await Task.detached(priority: .utility) {
            var installedURL: URL?
            var installedVersion: String?
            var availableVersion: String?
            var supported = store.unsupportedReason(nil, app: app) == nil
            var payloadAvailable = false
            var update = false
            var detail = "Ready to install."
            do {
                installedURL = try store.existing(app)
                let installed = try installedURL.map { try store.metadata($0, app: app) }
                installedVersion = installed?.version.release
                let payload = try store.payload(app)
                let available = try store.metadata(payload, app: app)
                availableVersion = available.version.release
                supported = store.isSupported(available, app: app)
                payloadAvailable = true
                if let reason = store.unsupportedReason(available, app: app) {
                    detail = reason
                } else if let installed, let installedURL {
                    if installed.version > available.version {
                        detail = "A newer version is already installed."
                    } else {
                        update = try available.version > installed.version || (store.fingerprint(payload) != store.fingerprint(installedURL))
                        detail = update ? "A bundled update is ready to install." : "Installed and up to date."
                    }
                }
            } catch {
                detail = error.localizedDescription
            }
            return ManagedAppState(app: app, installedURL: installedURL, installedVersion: installedVersion, availableVersion: availableVersion, isRunning: running, isUpdateAvailable: update, isSupported: supported, payloadAvailable: payloadAvailable, detail: detail)
        }.value
    }

    public func install(_ app: ManagedApp, scope: InstallScope) async throws {
        try beginOperation()
        defer { operationInProgress = false }
        let store = store
        // Reject invalid payloads and downgrades before asking a running app to quit.
        try await Task.detached(priority: .userInitiated) {
            let available = try store.validate(store.payload(app), app: app)
            if let installed = try store.existing(app), available.version < (try store.metadata(installed, app: app)).version {
                throw AppManagerError.message("The installed \(app.name) is newer than the bundled version. Downgrades are disabled.")
            }
        }.value
        let preserveLogin = try await Task.detached(priority: .userInitiated) {
            try store.loginRegistrationToPreserve(app)
        }.value
        let wasRunning = !runningApplications(app).isEmpty
        try await terminateApplications(app)
        try await Self.replaceAndRestoreRunningState(app, wasRunning: wasRunning, replace: {
            try await Task.detached(priority: .userInitiated) { try store.install(app, scope: scope) }.value
        }, restoreRegistration: {
            if preserveLogin {
                try await Task.detached(priority: .userInitiated) { try store.restoreLoginRegistration(app) }.value
            }
        }, reopen: { try await self.openInstalled(app) })
    }

    /// Runs `action` for every app, then throws one error that names each app that failed.
    public static func forEachReportingFailures(_ apps: [ManagedApp], action: (ManagedApp) async throws -> Void) async throws {
        var failures: [String] = []
        for app in apps {
            do { try await action(app) } catch { failures.append("\(app.name): \(error.localizedDescription)") }
        }
        if !failures.isEmpty { throw AppManagerError.message(failures.joined(separator: "\n\n")) }
    }

    /// A failed replacement may already have restored the original bundle; restore its running state too.
    static func replaceAndRestoreRunningState(_ app: ManagedApp, wasRunning: Bool,
                                             replace: () async throws -> Void,
                                             restoreRegistration: () async throws -> Void = {},
                                             reopen: () async throws -> Void) async throws {
        var installationError: Error?
        do {
            try await replace()
        } catch {
            installationError = error
        }
        // Run after both successful replacement and rollback, once old staging copies
        // are gone. Still reopen a previously running app if registration needs approval.
        var recoveryErrors: [String] = []
        do { try await restoreRegistration() }
        catch { recoveryErrors.append("Launch at login could not be restored: \(error.localizedDescription)") }
        if wasRunning {
            do { try await reopen() }
            catch { recoveryErrors.append("\(app.name) could not be reopened: \(error.localizedDescription)") }
        }
        if let installationError, recoveryErrors.isEmpty { throw installationError }
        if installationError != nil || !recoveryErrors.isEmpty {
            let outcome = installationError?.localizedDescription ?? "\(app.name) was installed successfully."
            throw AppManagerError.message(([outcome] + recoveryErrors).joined(separator: " "))
        }
    }

    public func uninstall(_ app: ManagedApp) async throws {
        try beginOperation()
        defer { operationInProgress = false }
        let store = store
        if app == .linkRoutes {
            let snapshot = try await Task.detached(priority: .userInitiated) { try store.settings(app) }.value
            if let reason = Self.uninstallBlocker(for: app, snapshot: snapshot) { throw AppManagerError.message(reason) }
        }
        try await Task.detached(priority: .userInitiated) {
            guard try store.existing(app) != nil else { throw AppManagerError.message("\(app.name) is not installed.") }
        }.value
        try await Self.unregisterAndUninstall(app, readSettings: {
            try await Task.detached(priority: .userInitiated) { try store.settings(app) }.value
        }, writeSettings: { patch in
            try await Task.detached(priority: .userInitiated) { try store.settings(app, patch: patch) }.value
        }, remove: {
            try await self.terminateApplications(app)
            try await Task.detached(priority: .userInitiated) { try store.uninstall(app) }.value
        })
    }

    /// Why an app must not be removed yet, or nil. LinkRoutes may own web links and file
    /// types; removing it first would leave them opening nothing.
    nonisolated static func uninstallBlocker(for app: ManagedApp, snapshot: Data) -> String? {
        guard app == .linkRoutes, let values = try? JSONSerialization.jsonObject(with: snapshot) as? [String: Any] else { return nil }
        if values["isDefaultBrowser"] as? Bool == true {
            return "LinkRoutes is your default browser. In its menu bar menu, restore another browser as the default before removing it."
        }
        if let extensions = values["takenOverExtensions"] as? [String], !extensions.isEmpty {
            let list = ListFormatter.localizedString(byJoining: extensions.sorted().map { "." + $0 })
            return "LinkRoutes is the default app for \(list) files. On its page, choose Stop Routing Files before removing it."
        }
        return nil
    }

    /// Unregister while the bundle still exists. Refuse removal if the bridge cannot
    /// confirm the change, so a copy in Trash cannot remain a login item.
    static func unregisterAndUninstall(_ app: ManagedApp,
                                       readSettings: () async throws -> Data,
                                       writeSettings: (Data) async throws -> Data,
                                       remove: () async throws -> Void) async throws {
        if app.supportsSettingsBridge {
            if try InstallationStore.loginEnabled(in: await readSettings()) {
                let response = try await writeSettings(Data(#"{"launchAtLogin":false}"#.utf8))
                guard try !InstallationStore.loginEnabled(in: response),
                      try !InstallationStore.loginEnabled(in: await readSettings()) else {
                    throw AppManagerError.message("\(app.name)'s launch at login registration could not be disabled. Its installation has not been changed.")
                }
            }
        }
        try await remove()
    }

    public func launch(_ app: ManagedApp) async throws {
        try beginOperation()
        defer { operationInProgress = false }
        try await openInstalled(app)
    }

    private func openInstalled(_ app: ManagedApp) async throws {
        let store = store
        let target = try await Task.detached(priority: .userInitiated) {
            guard let target = try store.existing(app) else { throw AppManagerError.message("Install \(app.name) before opening it.") }
            _ = try store.validate(target, app: app)
            return target
        }.value
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: target, configuration: configuration)
    }

    public func quit(_ app: ManagedApp) async throws {
        try beginOperation()
        defer { operationInProgress = false }
        try await terminateApplications(app)
    }

    public func reveal(_ app: ManagedApp) {
        let store = store
        Task {
            if let target = try? await Task.detached(priority: .utility, operation: { try store.existing(app) }).value {
                NSWorkspace.shared.activateFileViewerSelecting([target])
            }
        }
    }

    public func readSettings(_ app: ManagedApp) async throws -> Data {
        // A selection change may cancel the UI task while its detached read finishes.
        // Queue the next read so it does not publish a transient "busy" error.
        while operationInProgress { try await Task.sleep(nanoseconds: 20_000_000) }
        try Task.checkCancellation()
        try beginOperation()
        defer { operationInProgress = false }
        let store = store
        return try await Task.detached(priority: .userInitiated) { try store.settings(app) }.value
    }

    public func writeSettings(_ app: ManagedApp, patch: Data) async throws -> Data {
        try beginOperation()
        defer { operationInProgress = false }
        let store = store
        return try await Task.detached(priority: .userInitiated) { try store.settings(app, patch: patch) }.value
    }

    private func beginOperation() throws {
        guard !operationInProgress else { throw AppManagerError.message("Another app operation is in progress. Please wait for it to finish.") }
        operationInProgress = true
    }

    private func runningApplications(_ app: ManagedApp) -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleIdentifier).filter { !$0.isTerminated }
    }

    private func terminateApplications(_ app: ManagedApp) async throws {
        let running = runningApplications(app)
        for process in running { _ = process.terminate() }
        let deadline = Date().addingTimeInterval(10)
        while running.contains(where: { !$0.isTerminated }) {
            guard Date() < deadline else {
                throw AppManagerError.message("\(app.name) did not quit. Finish any active work, quit it manually, and try again. Its installation has not been changed.")
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        guard runningApplications(app).isEmpty else {
            throw AppManagerError.message("\(app.name) restarted while quitting. Quit it manually before continuing.")
        }
    }
}
