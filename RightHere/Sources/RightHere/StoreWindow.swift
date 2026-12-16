import AppKit
import FinderSync
import SwiftUI
import RightHereCore

/// The user's real home folder. Inside the sandbox `NSHomeDirectory()` is the app's container.
enum RealHome {
    static var path: String {
        if let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir { return String(cString: directory) }
        return NSHomeDirectory()
    }
}

/// The App Store edition's window. The direct build never makes one: its settings stay on
/// RightHere's page in Mac Tools, and its extension needs no folders chosen.
@MainActor
final class StoreWindowController: NSObject, NSWindowDelegate {
    private let group: String
    private let shared: UserDefaults
    private let store: SettingsStore
    private let library: FolderLibrary
    private let model = StoreSettingsModel()
    private var window: NSWindow?
    private var hosting: NSHostingView<StoreSettingsView>?
    private var observers: [NSObjectProtocol] = []

    /// Nil when the app group's preferences cannot be opened; the caller falls back to the status window.
    init?(group: String) {
        guard let shared = UserDefaults(suiteName: group) else { return nil }
        self.group = group
        self.shared = shared
        store = SettingsStore(defaults: shared)
        library = FolderLibrary(own: GrantStore(defaults: .standard, key: StoreEdition.bookmarksKey),
                                shared: GrantStore(defaults: shared, key: StoreEdition.handoffsKey))
        super.init()
        model.openExtensionSettings = { FIFinderSyncController.showExtensionManagementInterface() }
        model.addFolder = { [weak self] in
            MainActor.assumeIsolated { self?.chooseFolders() }
        }
        model.removeFolder = { [weak self] path in
            MainActor.assumeIsolated { self?.remove(path) }
        }
        model.apply = { [weak self] values in
            MainActor.assumeIsolated { self?.apply(values) }
        }
    }

    func show() {
        // Every launch opens the saved folders again and hands them to the extension, which
        // may have started before the app ever ran or lost a folder since.
        library.publish()
        announce()
        if window == nil {
            let view = NSHostingView(rootView: StoreSettingsView(model: model))
            let panel = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                 styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            panel.title = "RightHere"
            panel.isReleasedWhenClosed = false
            panel.contentView = view
            panel.delegate = self
            panel.center()
            hosting = view
            window = panel
            // The extension answers a new folder a moment after it is added.
            observers.append(DistributedNotificationCenter.default().addObserver(
                forName: StoreEdition.accessChanged(appGroup: group), object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refresh() }
                })
            // Switching the extension on happens in System Settings; look again when the user comes back.
            observers.append(NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refresh() }
                })
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        refresh()
    }

    func windowDidBecomeKey(_ notification: Notification) { refresh() }

    private func refresh() {
        guard let window, window.isVisible else { return }
        let home = RealHome.path
        let enabled = FIFinderSyncController.isExtensionEnabled
        let active = Set(shared.stringArray(forKey: StoreEdition.activeKey) ?? [])
        model.extensionEnabled = enabled
        model.folders = library.paths.map {
            StoreSettingsModel.Folder(path: $0, label: FolderPath.display($0, home: home), isActive: enabled && active.contains($0))
        }
        model.terminals = Preferences.availableTerminals
        model.settings = store.settings
        fit()
        // SwiftUI may not have laid the new values out yet; measure again on the next turn.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.fit() }
        }
    }

    /// The lists grow and shrink; keep the title bar where it is.
    private func fit() {
        guard let window, let hosting, window.isVisible else { return }
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        guard frame != window.frame else { return }
        window.setFrame(frame, display: true)
    }

    /// The open panel is what grants access: the sandbox opens exactly what the user picks.
    private func chooseFolders() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.directoryURL = URL(fileURLWithPath: RealHome.path, isDirectory: true)
        panel.prompt = "Add"
        panel.message = "Choose a folder. RightHere’s Finder items work in it and in everything inside it."
        panel.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard let self, response == .OK else { return }
                var refused: [String] = []
                for url in panel.urls where !self.library.add(url) { refused.append(url.lastPathComponent) }
                self.model.message = refused.isEmpty ? nil : "macOS would not keep access to \(refused.joined(separator: ", "))."
                self.announce()
                self.refresh()
            }
        }
    }

    private func remove(_ path: String) {
        library.remove(path: path)
        model.message = nil
        announce()
        refresh()
    }

    /// Tells the Finder extension to read the folder list again. The sandbox allows a
    /// distributed notification no payload, so the list itself travels in the app group.
    private func announce() {
        shared.synchronize()
        DistributedNotificationCenter.default().postNotificationName(
            StoreEdition.foldersChanged(appGroup: group), object: nil, userInfo: nil, deliverImmediately: true)
    }

    /// The whole patch is validated before anything is written; a refused change says why.
    /// The extension reads the settings each time it builds a menu, so nothing is announced.
    private func apply(_ values: [String: Any]) {
        do {
            let data = try JSONSerialization.data(withJSONObject: values)
            store.write(try SettingsPatch(data: data, availableTerminals: Preferences.availableTerminals))
            model.message = nil
        } catch {
            model.message = error.localizedDescription
            NSSound.beep()
        }
        refresh()
    }
}
