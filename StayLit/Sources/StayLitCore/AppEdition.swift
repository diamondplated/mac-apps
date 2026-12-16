import Foundation

/// StayLit ships two ways. The direct build is managed by Mac Tools and has the display
/// keys. The Mac App Store build is keep-awake only: it is compiled with STAYLIT_STORE,
/// which leaves the display-key half (a private display interface and an event tap) out
/// of the binary altogether, and it keeps its settings in its own window.
public enum Edition: Equatable {
    case direct
    case store

    /// Fixed when the binary is compiled. Tests and the command line are the direct build.
    public static var current: Edition {
        #if STAYLIT_STORE
        return .store
        #else
        return .direct
        #endif
    }

    public var hasDisplayKeys: Bool { self == .direct }
    /// Whether Mac Tools holds the settings and hears about changes.
    public var usesMacTools: Bool { self == .direct }

    /// The store edition has its own identifier, so it keeps its own preferences and login item.
    public var bundleIdentifier: String {
        switch self {
        case .direct: return "com.andrew.staylit"
        case .store: return "dev.blumhardt.staylit"
        }
    }
}
