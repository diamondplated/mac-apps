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

/// ScreenWren ships under two identifiers. The Mac App Store edition has its own so it
/// keeps its own preferences, permissions and login item, and Mac Tools never mistakes
/// it for the copy it manages. The packaging script writes the store identifier into
/// the bundle; any other host (including the test runner) counts as the direct build.
enum AppIdentity {
    static let directBundleIdentifier = "io.github.diamondplated.ScreenWren"
    static let storeBundleIdentifier = "dev.blumhardt.screenwren"

    static func bundleIdentifier(of host: String? = Bundle.main.bundleIdentifier) -> String {
        host == storeBundleIdentifier ? storeBundleIdentifier : directBundleIdentifier
    }

    /// The embedded login helper is always the app's identifier plus this suffix.
    static func loginItemIdentifier(of host: String? = Bundle.main.bundleIdentifier) -> String {
        bundleIdentifier(of: host) + ".LoginItem"
    }
}
