import Foundation

/// LinkRoutes ships two ways. The direct build is managed by Mac Tools, opens Chromium
/// profiles and routes files. The Mac App Store build is compiled with LINKROUTES_STORE.
/// It runs in the App Sandbox, where macOS drops the launch argument that selects a
/// profile and another app's profile list cannot be read, so it routes web links by site
/// and by the app they were clicked in, and keeps its settings in its own window.
enum Edition: Equatable {
    case direct
    case store

    /// Fixed when the binary is compiled. Tests and the command line are the direct build.
    static var current: Edition {
        #if LINKROUTES_STORE
        return .store
        #else
        return .direct
        #endif
    }

    /// Whether a rule may name a Chromium profile.
    var opensProfiles: Bool { self == .direct }
    /// Whether LinkRoutes takes over file types and routes files.
    var routesFiles: Bool { self == .direct }
    /// Whether Mac Tools holds the settings and hears about changes.
    var usesMacTools: Bool { self == .direct }

    /// The store edition has its own identifier, so it keeps its own preferences and login
    /// item, and macOS tells the two copies apart when one of them is the default browser.
    var bundleIdentifier: String {
        switch self {
        case .direct: return "com.andrew.linkroutes"
        case .store: return "dev.blumhardt.linkroutes"
        }
    }
}
