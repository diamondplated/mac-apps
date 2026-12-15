import Foundation

// The Mac App Store edition's folder access.
//
// A sandboxed Finder extension cannot create a file in a folder nobody granted it. Apple's
// answer for Finder Sync is that the containing app asks for the folder in an open panel
// and passes it to the extension, which registers it and keeps its own bookmark:
//
//   1. The app keeps a security-scoped bookmark for each folder the user adds, so the
//      grant survives a relaunch.
//   2. While it has the folder open, the app writes a plain bookmark for it into the
//      shared app group. A process that resolves a plain bookmark made by a process with
//      access gets that access for itself.
//   3. The extension resolves the plain bookmark, makes its own security-scoped bookmark
//      (one process's scoped bookmark is useless to another) and from then on needs the
//      app for nothing.
//
// Everything here is decided against `BookmarkSystem`, so the tests run it without the
// sandbox. Nothing in the direct build calls any of it.

/// A folder and a bookmark for it. What kind of bookmark depends on where it is stored.
public struct FolderGrant: Equatable {
    public let path: String
    public let bookmark: Data
    public init(path: String, bookmark: Data) { self.path = path; self.bookmark = bookmark }
}

public enum FolderPath {
    /// The folder's path as it is stored and compared: standardized, no trailing slash.
    public static func normalized(_ url: URL) -> String {
        var path = url.standardizedFileURL.path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// Whether `folder` is `parent` or inside it. "/Users/ann" does not hold "/Users/anna".
    public static func contains(_ parent: String, _ folder: String) -> Bool {
        parent == "/" || folder == parent || folder.hasPrefix(parent + "/")
    }

    /// "~/Projects" for a folder in the user's home, the full path otherwise.
    public static func display(_ path: String, home: String) -> String {
        guard home.count > 1, contains(home, path) else { return path }
        return "~" + String(path.dropFirst(home.count))
    }
}

/// A list of grants in one preferences key. Anything malformed is skipped.
public struct GrantStore {
    public let defaults: UserDefaults
    public let key: String
    public init(defaults: UserDefaults, key: String) { self.defaults = defaults; self.key = key }

    public var grants: [FolderGrant] {
        var seen = Set<String>()
        var result: [FolderGrant] = []
        for item in defaults.array(forKey: key) ?? [] {
            guard let entry = item as? [String: Any], let path = entry["path"] as? String, path.hasPrefix("/"),
                  let bookmark = entry["bookmark"] as? Data, !bookmark.isEmpty, seen.insert(path).inserted else { continue }
            result.append(FolderGrant(path: path, bookmark: bookmark))
        }
        return result
    }

    public func save(_ grants: [FolderGrant]) {
        let list: [[String: Any]] = grants.map { ["path": $0.path, "bookmark": $0.bookmark] }
        defaults.set(list, forKey: key)
    }
}

/// The bookmark calls the folder code makes. `live` is Foundation; tests supply their own.
public struct BookmarkSystem {
    /// Resolves a security-scoped bookmark this process made. `stale` asks for a fresh one.
    public var resolveScoped: (Data) -> (url: URL, stale: Bool)?
    /// Resolves a plain bookmark another process made; resolving it extends this sandbox.
    public var resolveHandoff: (Data) -> URL?
    public var makeScoped: (URL) -> Data?
    public var makeHandoff: (URL) -> Data?
    public var start: (URL) -> Bool
    public var stop: (URL) -> Void

    public init(resolveScoped: @escaping (Data) -> (url: URL, stale: Bool)?, resolveHandoff: @escaping (Data) -> URL?,
                makeScoped: @escaping (URL) -> Data?, makeHandoff: @escaping (URL) -> Data?,
                start: @escaping (URL) -> Bool, stop: @escaping (URL) -> Void) {
        self.resolveScoped = resolveScoped
        self.resolveHandoff = resolveHandoff
        self.makeScoped = makeScoped
        self.makeHandoff = makeHandoff
        self.start = start
        self.stop = stop
    }

    public static var live: BookmarkSystem {
        BookmarkSystem(
            resolveScoped: { data in
                var stale = false
                guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                                         relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
                return (url: url, stale: stale)
            },
            resolveHandoff: { data in
                var stale = false
                return try? URL(resolvingBookmarkData: data, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
            },
            makeScoped: { url in
                try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
            },
            makeHandoff: { url in
                try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            },
            start: { $0.startAccessingSecurityScopedResource() },
            stop: { $0.stopAccessingSecurityScopedResource() })
    }
}

/// A folder this process has open. `started` says a matching stop is owed.
private struct OpenFolder {
    let url: URL
    let started: Bool
}

/// The app's side: the folders the user added, kept open and handed to the extension.
public final class FolderLibrary {
    private let own: GrantStore
    private let shared: GrantStore
    private let system: BookmarkSystem
    private var open: [String: OpenFolder] = [:]

    /// `own` holds the app's security-scoped bookmarks in its own preferences; `shared`
    /// is the handoff list in the app group.
    public init(own: GrantStore, shared: GrantStore, system: BookmarkSystem = .live) {
        self.own = own
        self.shared = shared
        self.system = system
    }

    /// The folders the user added, in the order they were added.
    public var paths: [String] { own.grants.map(\.path) }

    /// Opens every saved folder and writes the handoff list again. Run at launch and after
    /// each change: a handoff is only good while the process that wrote it has the folder open.
    public func publish() {
        var grants = own.grants
        for (index, grant) in grants.enumerated() where open[grant.path] == nil {
            guard let resolved = system.resolveScoped(grant.bookmark), system.start(resolved.url) else { continue }
            open[grant.path] = OpenFolder(url: resolved.url, started: true)
            if resolved.stale, let fresh = system.makeScoped(resolved.url) {
                grants[index] = FolderGrant(path: grant.path, bookmark: fresh)
            }
        }
        own.save(grants)
        // A folder that cannot be opened right now (a drive that is not connected) keeps the
        // handoff it had, so the extension does not throw its own bookmark away.
        var previous: [String: Data] = [:]
        for grant in shared.grants { previous[grant.path] = grant.bookmark }
        var handoffs: [FolderGrant] = []
        for grant in grants {
            let fresh = open[grant.path].flatMap { system.makeHandoff($0.url) }
            if let bookmark = fresh ?? previous[grant.path] {
                handoffs.append(FolderGrant(path: grant.path, bookmark: bookmark))
            }
        }
        shared.save(handoffs)
    }

    /// Adds a folder the user just chose in the open panel, which is what grants the access.
    /// A folder inside one already added changes nothing; one that holds folders already
    /// added replaces them. False when macOS will not make a bookmark for it.
    @discardableResult
    public func add(_ url: URL) -> Bool {
        let path = FolderPath.normalized(url)
        let current = own.grants
        if current.contains(where: { FolderPath.contains($0.path, path) }) { return true }
        guard let bookmark = system.makeScoped(url) else { return false }
        for grant in current where FolderPath.contains(path, grant.path) { close(grant.path) }
        own.save(current.filter { !FolderPath.contains(path, $0.path) } + [FolderGrant(path: path, bookmark: bookmark)])
        // The panel's URL is already open for as long as the app runs; no start is owed a stop.
        open[path] = OpenFolder(url: url, started: false)
        publish()
        return true
    }

    public func remove(path: String) {
        close(path)
        own.save(own.grants.filter { $0.path != path })
        publish()
    }

    private func close(_ path: String) {
        if let folder = open.removeValue(forKey: path), folder.started { system.stop(folder.url) }
    }
}

/// The extension's side: turns the app's handoff list into folders this process can write to.
public final class FolderAccess {
    private let own: GrantStore
    private let system: BookmarkSystem
    private var open: [String: OpenFolder] = [:]
    /// The folders open now, in the app's order.
    public private(set) var activePaths: [String] = []

    /// `own` holds the extension's security-scoped bookmarks in its own preferences.
    public init(own: GrantStore, system: BookmarkSystem = .live) {
        self.own = own
        self.system = system
    }

    /// Brings access in line with the app's list and returns the folders to register with
    /// Finder. Folders the app no longer lists are closed and their bookmarks dropped.
    public func refresh(handoffs: [FolderGrant]) -> [URL] {
        let wanted = handoffs.map(\.path)
        for path in Array(open.keys) where !wanted.contains(path) {
            if let folder = open.removeValue(forKey: path), folder.started { system.stop(folder.url) }
        }
        var saved: [String: Data] = [:]
        for grant in own.grants where wanted.contains(grant.path) { saved[grant.path] = grant.bookmark }
        for handoff in handoffs where open[handoff.path] == nil {
            // This process's own bookmark first: it works with the app closed and after a restart.
            if let data = saved[handoff.path], let resolved = system.resolveScoped(data), system.start(resolved.url) {
                open[handoff.path] = OpenFolder(url: resolved.url, started: true)
                if resolved.stale, let fresh = system.makeScoped(resolved.url) { saved[handoff.path] = fresh }
                continue
            }
            // Otherwise redeem the app's handoff and keep a bookmark of our own for next time.
            // A bookmark that will not resolve today (a drive that is away) is kept for later.
            guard let url = system.resolveHandoff(handoff.bookmark) else { continue }
            open[handoff.path] = OpenFolder(url: url, started: false)
            if let data = system.makeScoped(url) { saved[handoff.path] = data }
        }
        var kept: [FolderGrant] = []
        for path in wanted {
            if let data = saved[path] { kept.append(FolderGrant(path: path, bookmark: data)) }
        }
        if kept != own.grants { own.save(kept) }
        activePaths = wanted.filter { open[$0] != nil }
        return activePaths.compactMap { open[$0]?.url }
    }
}
