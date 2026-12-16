import Cocoa
import FinderSync
import RightHereCore

/// The Finder Sync extension. Every decision lives in RightHereCore; this class reads Finder's
/// selection, builds the menu, and hands the result to AppKit. It observes no folder badges and
/// does nothing in the observation callbacks. The principal class named in the extension's Info.plist.
@objc(RightHereFinderSync)
final class RightHereFinderSync: FIFinderSync {
    /// The extensions offered by the menu last built; a submenu item's tag indexes into this.
    private var offeredExtensions: [String] = []
    /// The app group in the Mac App Store edition; nil in the direct build.
    private let appGroup = StoreEdition.appGroup()
    /// Store edition only: the folders the user chose in the RightHere app.
    private var access: FolderAccess?

    override init() {
        super.init()
        guard let appGroup else {
            // Register for "/" so the items appear everywhere Finder allows.
            FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
            return
        }
        // The App Store edition has no blanket file access. It registers, and can write to,
        // only the folders the user added in the app, which it learns from the app group.
        access = FolderAccess(own: GrantStore(defaults: .standard, key: StoreEdition.bookmarksKey))
        refreshFolders()
        // Finder keeps the extension in the background; without immediate delivery a newly
        // added folder would wait for the next menu.
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(foldersChanged(_:)),
                                                            name: StoreEdition.foldersChanged(appGroup: appGroup), object: nil,
                                                            suspensionBehavior: .deliverImmediately)
    }

    // MARK: Folders (App Store edition)

    @objc private func foldersChanged(_ notification: Notification) { refreshFolders() }

    /// Opens the folders the app lists, registers them with Finder and tells the app which
    /// ones are open. Does nothing in the direct build, and next to nothing when nothing changed.
    private func refreshFolders() {
        guard let appGroup, let access, let shared = UserDefaults(suiteName: appGroup) else { return }
        let urls = Set(access.refresh(handoffs: GrantStore(defaults: shared, key: StoreEdition.handoffsKey).grants))
        let controller = FIFinderSyncController.default()
        if controller.directoryURLs != urls { controller.directoryURLs = urls }
        guard shared.stringArray(forKey: StoreEdition.activeKey) != access.activePaths else { return }
        shared.set(access.activePaths, forKey: StoreEdition.activeKey)
        DistributedNotificationCenter.default().postNotificationName(StoreEdition.accessChanged(appGroup: appGroup), object: nil,
                                                                     userInfo: nil, deliverImmediately: true)
    }

    /// The settings: RightHere's own domain in the direct build, the app group in the store edition.
    private var settingsDefaults: UserDefaults? {
        UserDefaults(suiteName: StoreEdition.settingsSuite(appGroup: appGroup))
    }

    // MARK: Toolbar button

    override var toolbarItemName: String { "RightHere" }
    override var toolbarItemToolTip: String { "New File, Open Terminal Here and Copy Path" }
    override var toolbarItemImage: NSImage {
        NSImage(systemSymbolName: "contextualmenu.and.cursorarrow", accessibilityDescription: "RightHere") ?? NSImage()
    }

    // MARK: Menu

    override func menu(for menuKind: FIMenuKind) -> NSMenu {
        let menu = NSMenu(title: "")
        let kind: MenuKind
        switch menuKind {
        case .contextualMenuForItems: kind = .items
        case .contextualMenuForContainer: kind = .container
        case .toolbarItemMenu: kind = .toolbar
        default: kind = .sidebar
        }
        // A folder that could not be opened earlier (a drive that was away) gets another try.
        refreshFolders()
        // Read at each menu build, so a change in the settings shows up the next time a menu opens.
        let settings = settingsDefaults.map { SettingsStore(defaults: $0).settings } ?? RightHereSettings()
        for entry in MenuModel.entries(settings: settings, kind: kind) {
            switch entry {
            case .newFile(let extensions):
                offeredExtensions = extensions
                let submenu = NSMenu(title: entry.title)
                for (index, ext) in extensions.enumerated() {
                    let item = NSMenuItem(title: MenuModel.fileTitle(forExtension: ext), action: #selector(newFile(_:)), keyEquivalent: "")
                    item.tag = index
                    item.target = self
                    submenu.addItem(item)
                }
                let item = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
                item.submenu = submenu
                menu.addItem(item)
            case .openTerminal:
                let item = NSMenuItem(title: entry.title, action: #selector(openTerminal(_:)), keyEquivalent: "")
                item.target = self
                menu.addItem(item)
            case .copyPath:
                let item = NSMenuItem(title: entry.title, action: #selector(copyPath(_:)), keyEquivalent: "")
                item.target = self
                menu.addItem(item)
            }
        }
        return menu
    }

    // MARK: Actions

    private var selection: [URL] { FIFinderSyncController.default().selectedItemURLs() ?? [] }
    private var targeted: URL? { FIFinderSyncController.default().targetedURL() }

    @objc private func newFile(_ sender: NSMenuItem) {
        guard offeredExtensions.indices.contains(sender.tag),
              let folder = Target.newFileFolder(selection: selection, targeted: targeted) else { NSSound.beep(); return }
        do {
            let created = try NewFile.create(in: folder, ext: offeredExtensions[sender.tag])
            NSWorkspace.shared.activateFileViewerSelecting([created])
        } catch {
            NSSound.beep()
            NSLog("RightHere could not create a file: \(error.localizedDescription)")
        }
    }

    @objc private func openTerminal(_ sender: NSMenuItem) {
        let isDirectory: (URL) -> Bool = { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        guard let folder = Target.terminalFolder(selection: selection, targeted: targeted, isDirectory: isDirectory) else { NSSound.beep(); return }
        let saved = settingsDefaults.map { SettingsStore(defaults: $0).settings.terminalBundleIdentifier } ?? Terminal.fallbackIdentifier
        let available = Terminal.available { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
        let identifier = Terminal.resolve(saved: saved, available: available).identifier
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else { NSSound.beep(); return }
        NSWorkspace.shared.open([folder], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    @objc private func copyPath(_ sender: NSMenuItem) {
        guard let text = CopyPath.text(selection: selection, targeted: targeted) else { NSSound.beep(); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
