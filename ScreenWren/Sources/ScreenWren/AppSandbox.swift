import Foundation

/// Whether this process runs inside the App Sandbox, as the Mac App Store build does.
/// A sandboxed ScreenWren stands alone. It cannot start its helper as a child process or
/// exchange settings with Mac Tools, so it shows its own Settings window and reopens
/// itself through the workspace.
enum AppSandbox {
    /// The system sets this variable in every sandboxed process before `main` runs.
    static func isActive(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }
}
