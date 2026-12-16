import Foundation
import SwiftUI
import PhotoViewerCore

/// Persisted MRU list of folders and archives the user has opened. Stored as
/// plain paths in UserDefaults. The sandboxed Mac App Store edition also keeps a
/// security-scoped bookmark per entry, because a path alone gives a sandboxed
/// app no access after a relaunch.
@MainActor
@Observable
final class RecentFolders {
    /// Most-recent first. Capped at `maxEntries`.
    private(set) var entries: [URL] = []
    /// Cached file-existence flag per entry so a stale row (path moved /
    /// deleted) renders dimmed without doing fs work in the view body. Recomputed
    /// in `refreshExistence()` whenever the list mutates or the empty state
    /// becomes visible.
    private(set) var stale: Set<URL> = []

    private let maxEntries = 12
    private let defaultsKey = "Latent.RecentFolders"
    /// App Sandbox only: path to security-scoped bookmark. The direct build
    /// never reads or writes this key.
    private let bookmarksKey = "Latent.RecentFolderBookmarks"
    @ObservationIgnored private var bookmarks: [String: Data] = [:]

    init() {
        load()
        // Defer the existence check off the main actor — it's a stat-per-
        // entry loop that we don't want blocking app launch. The list
        // renders immediately with everything assumed-fresh, and the
        // `stale` set populates a beat later when the background pass
        // returns. Worst case: a user clicks a row 10ms before we know
        // it's stale, and AppState's loadFolder surfaces a clean error.
        Task.detached(priority: .background) { [weak self] in
            guard let self else { return }
            await self.refreshExistence()
        }
    }

    /// Push a freshly-opened path to the front of the list. Idempotent
    /// against duplicates — re-opening it moves it to the top.
    func push(_ url: URL) {
        let canonical = url.standardizedFileURL
        entries.removeAll { $0.standardizedFileURL == canonical }
        entries.insert(canonical, at: 0)
        if entries.count > maxEntries {
            entries = Array(entries.prefix(maxEntries))
        }
        rememberSandboxAccess(to: canonical)
        save()
        // Pushed entry is by definition fresh (we just opened it), so drop
        // it from `stale` if it was there. Skip the full re-scan — it'll
        // happen lazily next time the empty state shows.
        stale.remove(canonical)
    }

    /// Drop a single entry. Used by the X button on each row.
    func remove(_ url: URL) {
        let canonical = url.standardizedFileURL
        entries.removeAll { $0.standardizedFileURL == canonical }
        save()
    }

    /// Drop everything. Hooked to a "Clear" button in the recents list header.
    func removeAll() {
        entries.removeAll()
        save()
    }

    /// Re-stat each entry on disk; flag any whose path is gone. Entries may
    /// be folders or archives, so existence alone determines freshness. Run off
    /// the main actor so the iteration over recents doesn't block. Results
    /// are applied back on main when done, which @Observable picks up and
    /// propagates to the view.
    func refreshExistence() async {
        let urls = entries
        let missing = await Task.detached(priority: .utility) {
            var found = Set<URL>()
            let fm = FileManager.default
            for url in urls {
                if !fm.fileExists(atPath: url.path) { found.insert(url) }
            }
            return found
        }.value
        stale = missing
    }

    // MARK: - Persistence

    private func load() {
        let raw = UserDefaults.standard.array(forKey: defaultsKey) as? [String] ?? []
        entries = raw.compactMap { path in
            guard !path.isEmpty else { return nil }
            return URL(fileURLWithPath: path)
        }
        restoreSandboxAccess()
    }

    private func save() {
        UserDefaults.standard.set(entries.map(\.path), forKey: defaultsKey)
        guard AppSandbox.isActive else { return }
        let kept = Set(entries.map(\.path))
        bookmarks = bookmarks.filter { kept.contains($0.key) }
        UserDefaults.standard.set(bookmarks, forKey: bookmarksKey)
    }

    // MARK: - App Sandbox

    /// Keep a way back into `url` for later launches. Called while the app
    /// still holds the access the user just gave it through the Open panel, a
    /// drop, or Finder. Failure only costs the entry its place after a
    /// relaunch, where it shows as unavailable.
    private func rememberSandboxAccess(to url: URL) {
        guard AppSandbox.isActive else { return }
        guard let bookmark = try? url.bookmarkData(
            options: AppSandbox.bookmarkCreationOptions(sandboxed: true),
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) else { return }
        bookmarks[url.path] = bookmark
    }

    /// Regain access to every remembered entry at launch, so the existence
    /// check, the folder loader and the saved-culls lookup work on recents the
    /// same way they do in the direct build. Access is kept for the life of the
    /// process; the list is capped at `maxEntries`, so nothing accumulates.
    private func restoreSandboxAccess() {
        guard AppSandbox.isActive else { return }
        bookmarks = UserDefaults.standard.dictionary(forKey: bookmarksKey) as? [String: Data] ?? [:]
        var relocated = false
        var restored: [URL] = []
        for entry in entries {
            guard let bookmark = bookmarks[entry.path] else {
                restored.append(entry)
                continue
            }
            var isStale = false
            guard let resolved = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope, .withoutUI, .withoutMounting],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) else {
                restored.append(entry)
                continue
            }
            _ = resolved.startAccessingSecurityScopedResource()
            let current = resolved.standardizedFileURL
            // A stale bookmark still resolved; renew it while access is live.
            // A moved or renamed folder keeps its place under its new path.
            if isStale || current.path != entry.path {
                bookmarks[entry.path] = nil
                rememberSandboxAccess(to: current)
                relocated = true
            }
            if !restored.contains(current) { restored.append(current) }
        }
        entries = restored
        if relocated { save() }
    }
}
