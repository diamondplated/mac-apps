import AppKit
import ServiceManagement
import SwiftUI

/// The App Store edition's settings window. The direct build never makes one: its
/// settings stay on LinkRoutes' page in Mac Tools.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let link: LinkModel
    private let model = StoreSettingsModel()
    private var window: NSWindow?
    private var hosting: NSHostingView<StoreSettingsView>?
    /// The saved rules as the last refresh read them: an edit starts from these.
    private var savedRules: [RouteRule] = []
    /// Names of apps that rules name, kept so an app that has quit keeps the name it had.
    private var names: [String: String] = [:]

    init(link: LinkModel) {
        self.link = link
        super.init()
        model.changeDefault = { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // The same flow as the menu: macOS asks the user to confirm.
                self.link.setDefault(router: !self.link.isDefault) { [weak self] failure in
                    self?.model.message = failure
                }
            }
        }
        model.setFallback = { [weak self] identifier in
            MainActor.assumeIsolated { _ = self?.apply(["defaultBrowserIdentifier": identifier]) }
        }
        model.addRule = { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let rule = RuleEdits.rule(website: self.model.newWebsite, includeSubdomains: self.model.newIncludesSubdomains,
                                          source: self.model.newSource, browser: self.model.newBrowser)
                // A refused rule stays in the row, with the reason under it, to be corrected.
                if self.applyRules(RuleEdits.adding(rule, to: self.savedRules)) { self.model.newWebsite = "" }
            }
        }
        model.removeRule = { [weak self] id in
            MainActor.assumeIsolated {
                guard let self else { return }
                _ = self.applyRules(RuleEdits.removing(id, from: self.savedRules))
            }
        }
        model.moveRule = { [weak self] id, offset in
            MainActor.assumeIsolated {
                guard let self, let moved = RuleEdits.moving(id, by: offset, in: self.savedRules) else { return }
                _ = self.applyRules(moved)
            }
        }
        model.setStripsTracking = { [weak self] on in
            MainActor.assumeIsolated { _ = self?.apply(["stripsTrackingParameters": on]) }
        }
        model.setUnwrapsRedirects = { [weak self] on in
            MainActor.assumeIsolated { _ = self?.apply(["unwrapsRedirects": on]) }
        }
        model.setLaunchAtLogin = { [weak self] on in
            MainActor.assumeIsolated { _ = self?.apply(["launchAtLogin": on]) }
        }
        model.openLoginItems = { SMAppService.openSystemSettingsLoginItems() }
    }

    func show() {
        if window == nil {
            Self.installEditMenu()
            let view = NSHostingView(rootView: StoreSettingsView(model: model))
            let panel = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
            panel.title = "LinkRoutes Settings"
            panel.isReleasedWhenClosed = false
            panel.contentView = view
            panel.delegate = self
            panel.center()
            hosting = view
            window = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        refresh()
    }

    /// Coming back from the default-browser prompt or System Settings: either may have changed.
    func windowDidBecomeKey(_ notification: Notification) { refresh() }

    /// Fills the window from the saved settings and from macOS. Nothing here writes.
    func refresh() {
        guard let window, window.isVisible else { return }
        let snapshot = Preferences.shared.snapshot()
        let browsers = snapshot.availableBrowsers.map { SettingsChoice(identifier: $0.identifier, name: $0.name) }
        let running = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }
        savedRules = snapshot.rules
        model.isDefault = snapshot.isDefaultBrowser
        model.browsers = browsers
        model.fallback = snapshot.defaultBrowserIdentifier
        model.rules = snapshot.rules.map { rule in
            RuleEdits.row(for: rule, browsers: browsers) { self.name(for: $0, running: running) }
        }
        let open = running.filter { $0.activationPolicy == .regular }.compactMap { candidate -> SettingsChoice? in
            guard let identifier = candidate.bundleIdentifier else { return nil }
            return SettingsChoice(identifier: identifier, name: candidate.localizedName ?? identifier)
        }
        model.sources = RuleEdits.sourceChoices(running: open, own: Bundle.main.bundleIdentifier)
        // A picker must hold one of its own choices: an app that quit, or a browser that
        // was removed, cannot stay selected in the Add Rule row.
        if !model.sources.contains(where: { $0.identifier == model.newSource }) { model.newSource = "" }
        if !browsers.contains(where: { $0.identifier == model.newBrowser }) {
            model.newBrowser = browsers.contains(where: { $0.identifier == snapshot.defaultBrowserIdentifier })
                ? snapshot.defaultBrowserIdentifier : (browsers.first?.identifier ?? "")
        }
        model.stripsTracking = snapshot.stripsTrackingParameters
        model.unwrapsRedirects = snapshot.unwrapsRedirects
        model.launchAtLogin = snapshot.launchAtLogin
        model.loginNeedsApproval = snapshot.loginStatus == "requiresApproval"
        fit()
        // SwiftUI may not have laid the new values out yet; measure again on the next turn.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.fit() }
        }
    }

    /// A running copy's name first, then the installed app's, then the identifier itself.
    private func name(for identifier: String, running: [NSRunningApplication]) -> String {
        if let name = running.first(where: { $0.bundleIdentifier == identifier })?.localizedName {
            names[identifier] = name
            return name
        }
        if let known = names[identifier] { return known }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else { return identifier }
        let name = url.deletingPathExtension().lastPathComponent
        names[identifier] = name
        return name
    }

    /// The rule list grows and shrinks; keep the title bar where it is.
    private func fit() {
        guard let window, let hosting, window.isVisible else { return }
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        guard frame != window.frame else { return }
        window.setFrame(frame, display: true)
    }

    private func applyRules(_ rules: [RouteRule]) -> Bool {
        do {
            return apply(["rules": try RuleEdits.patchValue(rules)])
        } catch {
            model.message = error.localizedDescription
            return false
        }
    }

    /// The whole patch is validated before anything is written; a refused change says why.
    /// Reloading the app's model also refreshes this window.
    private func apply(_ values: [String: Any]) -> Bool {
        var saved = true
        do {
            try Preferences.shared.applyOwnSettings(values)
            model.message = nil
        } catch {
            model.message = error.localizedDescription
            NSSound.beep()
            saved = false
        }
        link.reload()
        return saved
    }

    /// A menu bar app has no main menu, and without one a text field gets no Cut, Copy,
    /// Paste or Select All keys. The menu is never drawn; it only answers the keys.
    private static func installEditMenu() {
        guard NSApp.mainMenu == nil else { return }
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit LinkRoutes", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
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
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)
        NSApp.mainMenu = main
    }
}
