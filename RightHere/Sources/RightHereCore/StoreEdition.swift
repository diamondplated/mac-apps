import Foundation

/// The Mac App Store edition is the same two binaries signed again for the App Sandbox.
/// build-app-store.sh writes the app group the app and its Finder extension share into
/// each Info.plist; the direct build has no such key, so one build serves both editions.
public enum StoreEdition {
    public static let appGroupKey = "RightHereAppGroup"
    /// The app's bundle identifier in the store. build-app-store.sh checks it against this
    /// line; it cannot change once a build has been uploaded.
    public static let bundleIdentifier = "dev.blumhardt.righthere"

    /// Each process's own security-scoped bookmarks, in its own preferences.
    public static let bookmarksKey = "folderBookmarks"
    /// The folders the app hands to the extension, in the group both can read.
    public static let handoffsKey = "folderHandoffs"
    /// The folders the extension has open, written back for the app's window.
    public static let activeKey = "activeFolders"

    /// The shared app group, or nil in the direct build (and in tests and on the command line).
    public static func appGroup(info: [String: Any]? = Bundle.main.infoDictionary) -> String? {
        guard let value = info?[appGroupKey] as? String, !value.isEmpty else { return nil }
        return value
    }

    /// Where the settings live: the group both processes can read in the store edition,
    /// the app's own domain otherwise.
    public static func settingsSuite(appGroup: String?) -> String {
        appGroup ?? RightHereSettings.domain
    }

    /// Posted by the app when the folder list changes. The sandbox allows no payload, so
    /// the extension reads the list from the group.
    public static func foldersChanged(appGroup: String) -> Notification.Name {
        Notification.Name("\(appGroup).foldersChanged")
    }

    /// Posted by the extension when the folders it has open change.
    public static func accessChanged(appGroup: String) -> Notification.Name {
        Notification.Name("\(appGroup).accessChanged")
    }
}
