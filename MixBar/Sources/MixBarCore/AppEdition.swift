import Foundation

/// The Mac App Store edition is the same binary signed with the App Sandbox. macOS sets
/// this variable for every sandboxed process, so one build serves both editions.
public enum AppSandbox {
    public static func isActive(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }
}

/// The direct build is managed by Mac Tools under its original identifier. The store
/// edition has its own, so it keeps its own preferences, audio permission and login item.
public enum AppIdentity {
    public static let directBundleIdentifier = "com.andrew.mixbar"
    public static let storeBundleIdentifier = "dev.blumhardt.mixbar"

    /// Any host other than the store edition is the direct build, including tests and the command line.
    public static func bundleIdentifier(of host: String? = Bundle.main.bundleIdentifier) -> String {
        host == storeBundleIdentifier ? storeBundleIdentifier : directBundleIdentifier
    }
}
