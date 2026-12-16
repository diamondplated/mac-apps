import Foundation

/// Which copy of Sift this process is: the one built from source or installed by Homebrew, or the
/// one that came from the Mac App Store.
///
/// 🔴 **Decided at run time, from the one fact that separates them.** The store copy runs in the
/// App Sandbox, and macOS sets `APP_SANDBOX_CONTAINER_ID` in the environment of every sandboxed
/// process. The packaging script signs the same binaries a second time with the sandbox
/// entitlement, so there is one compile and nothing for two editions to drift apart on. A compile
/// flag or an Info.plist key would be a second thing that has to agree with the signature; this
/// IS the signature, read back.
///
/// What the store edition gives up is not a style choice. The App Store's review rules forbid an
/// app downloading code after it is installed, and that is exactly what DuckDB's `INSTALL` does:
/// it fetches a compiled extension and loads it into the process. Delta tables, Excel workbooks
/// and every remote source (`https://`, `s3://`, `az://`) read through an extension Sift does not
/// ship, so the store edition opens none of them and says so in a sentence instead of offering a
/// download it is not allowed to perform.
///
/// The Quick Look extension is sandboxed in BOTH editions, so `current` answers `.appStore` inside
/// it even in a direct build. That is harmless and in the right direction: the extension never
/// opens a `Session`, never installs anything and never touches the network.
public enum Distribution: String, Sendable, Equatable, CaseIterable {
    /// Built from source, installed by Homebrew, or embedded by Mac Tools. Not sandboxed.
    case direct
    /// The Mac App Store copy. Sandboxed.
    case appStore

    /// The edition a process with this environment is. An empty value counts as unset: the
    /// variable exists to name a container, and an empty string names none.
    public init(environment: [String: String]) {
        let container = environment["APP_SANDBOX_CONTAINER_ID"] ?? ""
        self = container.isEmpty ? .direct : .appStore
    }

    /// This process's edition. Read once: the sandbox cannot be entered or left after launch.
    public static let current = Distribution(environment: ProcessInfo.processInfo.environment)

    /// Whether this copy may ask DuckDB to `INSTALL` an extension.
    public var downloadsExtensions: Bool { self == .direct }

    /// Whether this copy may open anything that is not a file on this Mac. Separate from
    /// `downloadsExtensions` on purpose, although they agree today: a store build that links
    /// `httpfs` statically would reach the network without downloading any code, and the two
    /// answers would part company on that day.
    public var reachesNetwork: Bool { self == .direct }

    /// Whether a file this copy writes has to be named in a save panel first. The sandbox lets an
    /// app write only where the person pointed in a panel, so a typed destination path, which is
    /// what the direct build's Export sheet takes, would be refused by the system.
    public var writesOnlyWherePanelSays: Bool { self == .appStore }
}

/// Why the store edition will not open a remote source, with the source named.
public func storeEditionRemoteRefusal(_ name: String) -> String {
    "This copy of Sift opens files on this Mac only, so it cannot open \(name)."
}

/// Why the store edition will not open a file that reads through a DuckDB extension.
///
/// `extensionName` is DuckDB's own name for it (`delta`, `excel`). Two sentences rather than one
/// with a placeholder, because what the person can do next differs: a workbook can be saved as
/// CSV, and a Delta table cannot be read safely any other way (its parquet files on their own
/// bring deleted rows back).
public func storeEditionExtensionRefusal(_ extensionName: String) -> String {
    if extensionName == "excel" {
        return "This copy of Sift cannot open Excel workbooks. Save the sheet as CSV and open "
            + "that instead."
    }
    return "This copy of Sift cannot open Delta tables. Reading one needs an add-on that a Mac "
        + "App Store app is not allowed to download."
}

/// What the store edition answers when something asks it to switch remote sources on, save a
/// connection or fetch an extension.
public let storeEditionNoRemoteSentence = "This copy of Sift opens files on this Mac only."
