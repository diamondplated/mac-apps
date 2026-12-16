import Foundation

/// Whether this process runs inside the App Sandbox, and the bookmark options
/// that follow from it.
///
/// The Mac App Store edition is the same binary as the direct build, signed
/// with the sandbox entitlement. Nothing here changes what the direct build
/// does: outside the sandbox every function returns the options Latent has
/// always used.
public enum AppSandbox {
    /// The system sets this variable for every sandboxed process and for no
    /// other, so it needs no entitlement lookup and cannot disagree with the
    /// signature the kernel enforces.
    public static let containerEnvironmentKey = "APP_SANDBOX_CONTAINER_ID"

    /// True for the Mac App Store edition, false for the direct build, the
    /// command-line verifier and the test runner.
    public static let isActive: Bool = detect(in: ProcessInfo.processInfo.environment)

    public static func detect(in environment: [String: String]) -> Bool {
        guard let container = environment[containerEnvironmentKey] else { return false }
        return !container.isEmpty
    }

    /// A sandboxed app only gets back into a folder after a relaunch through a
    /// security-scoped bookmark. Outside the sandbox the plain bookmark stays.
    public static func bookmarkCreationOptions(sandboxed: Bool) -> URL.BookmarkCreationOptions {
        sandboxed ? [.withSecurityScope] : []
    }

    /// Resolution options to try, in order. A security-scoped bookmark does not
    /// resolve without its option, and a plain one does not resolve with it, so
    /// the sandbox tries both: creation falls back to a plain bookmark when the
    /// system refuses a scoped one.
    public static func bookmarkResolutionAttempts(sandboxed: Bool) -> [URL.BookmarkResolutionOptions] {
        let plain: URL.BookmarkResolutionOptions = [.withoutUI, .withoutMounting]
        guard sandboxed else { return [plain] }
        return [plain.union(.withSecurityScope), plain]
    }
}
