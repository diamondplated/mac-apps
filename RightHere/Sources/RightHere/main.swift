import AppKit
import FinderSync
import SwiftUI
import RightHereCore

/// The app group in the Mac App Store edition; nil in the direct build.
let storeAppGroup = StoreEdition.appGroup()

if CommandLine.arguments.dropFirst().first == "--mac-tools-settings" {
    // The App Store edition keeps its settings in its own window and app group.
    if storeAppGroup != nil {
        FileHandle.standardError.write(Data("RightHere settings: this copy manages its own settings.\n".utf8))
        exit(EXIT_FAILURE)
    }
    exit(Preferences.runCommand(Array(CommandLine.arguments.dropFirst())))
}
if CommandLine.arguments.contains("--self-check") {
    // Pure checks only: no extension state, no Finder, no preferences, nothing outside a temporary folder.
    let terminals = [Terminal(bundleIdentifier: "com.apple.Terminal", name: "Terminal")]
    let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("righthere-selfcheck-\(UUID().uuidString)", isDirectory: true)
    guard (try? FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)) != nil else { exit(1) }
    defer { try? FileManager.default.removeItem(at: sandbox) }
    let first = try? NewFile.create(in: sandbox, ext: "txt")
    let second = try? NewFile.create(in: sandbox, ext: "txt")
    var off = RightHereSettings(); off.showsNewFile = false; off.showsCopyPath = false
    let a = URL(fileURLWithPath: "/tmp/a/x"), b = URL(fileURLWithPath: "/tmp/b/y")
    let suite = "RightHereSelfCheck.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    guard first?.lastPathComponent == "untitled.txt", second?.lastPathComponent == "untitled 2.txt",
          MenuModel.entries(settings: RightHereSettings(), kind: .container) == [.newFile(extensions: ["txt", "md"]), .openTerminal, .copyPath],
          MenuModel.entries(settings: off, kind: .items) == [.openTerminal],
          MenuModel.entries(settings: RightHereSettings(), kind: .sidebar).isEmpty,
          Target.newFileFolder(selection: [a, b], targeted: URL(fileURLWithPath: "/tmp")) == URL(fileURLWithPath: "/tmp"),
          CopyPath.text(selection: [a, b], targeted: nil) == "/tmp/a/x\n/tmp/b/y",
          Terminal.resolve(saved: "com.example.gone", available: terminals) == (Terminal.fallbackIdentifier, true),
          (try? SettingsPatch(data: Data("{\"launchAtLogin\":true}".utf8), availableTerminals: terminals)) == nil,
          (try? SettingsPatch(data: Data("{\"launchAtLogin\":false,\"newFileExtensions\":[\"txt\"]}".utf8), availableTerminals: terminals)) != nil,
          (try? SettingsPatch(data: Data("{\"extensionEnabled\":true}".utf8), availableTerminals: terminals)) == nil,
          SettingsStore(defaults: defaults).settings == RightHereSettings(),
          StoreEdition.appGroup(info: [:]) == nil,
          StoreEdition.appGroup(info: [StoreEdition.appGroupKey: "TEAM.example"]) == "TEAM.example",
          StoreEdition.settingsSuite(appGroup: nil) == RightHereSettings.domain,
          FolderPath.contains("/Users/ann", "/Users/ann/Documents"), !FolderPath.contains("/Users/ann", "/Users/anna"),
          GrantStore(defaults: defaults, key: StoreEdition.handoffsKey).grants.isEmpty,
          (try? NewFileTypes.adding(" .CSV ", to: ["txt"]).get()) == ["txt", "csv"]
    else { exit(1) }
    print("RightHere self-check passed (no extension, Finder or preference access).")
    exit(0)
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var observer: NSObjectProtocol?
    private var store: StoreWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Mac App Store edition: one window with the folders and the settings.
        if let group = storeAppGroup, let controller = StoreWindowController(group: group) {
            installStoreMenu()
            store = controller
            controller.show()
            return
        }
        installMenu()
        window = NSWindow(contentRect: NSRect(origin: .zero, size: StatusView.size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "RightHere"
        window.isReleasedWhenClosed = false
        window.center()
        refresh()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        // Switching the extension on happens in System Settings; look again when the user comes back.
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func refresh() {
        window.contentView = NSHostingView(rootView: StatusView(isEnabled: FIFinderSyncController.isExtensionEnabled) {
            FIFinderSyncController.showExtensionManagementInterface()
        })
    }

    private func installMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Quit RightHere", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        NSApp.mainMenu = main
    }

    /// The store edition is an ordinary app with a Dock icon, so it gets an ordinary menu
    /// bar; the Edit menu is what lets the "Add a type" field cut, copy and paste.
    private func installStoreMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About RightHere", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide RightHere", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit RightHere", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        main.addItem(fileItem)
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    // The direct build is a window with no Dock icon; the store edition is an ordinary app.
    app.setActivationPolicy(storeAppGroup == nil ? .accessory : .regular)
    app.run()
}
