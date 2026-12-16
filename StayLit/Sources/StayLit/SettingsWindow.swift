import AppKit
import ServiceManagement
import SwiftUI
import StayLitCore

/// The App Store edition's settings window. The direct build never makes one: its
/// settings stay on StayLit's page in Mac Tools.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let app: AppModel
    private let model = StoreSettingsModel()
    private var window: NSWindow?
    private var hosting: NSHostingView<StoreSettingsView>?
    /// Names of listed apps, kept so an app that has quit keeps the name it had.
    private var names: [String: String] = [:]

    init(app: AppModel) {
        self.app = app
        super.init()
        model.setKeepAwake = { [weak self] on in
            MainActor.assumeIsolated {
                guard let self else { return }
                // The same two actions as the menu's Keep Awake switch.
                if on { self.app.keepAwakeUntilTurnedOff() } else { self.app.turnOff() }
                self.model.message = nil
                self.refresh(system: false)
            }
        }
        model.setKeepsDisplayAwake = { [weak self] on in
            MainActor.assumeIsolated { self?.apply(["keepsDisplayAwake": on]) }
        }
        model.setLaunchAtLogin = { [weak self] on in
            MainActor.assumeIsolated { self?.apply(["launchAtLogin": on]) }
        }
        model.add = { [weak self] identifier in
            MainActor.assumeIsolated {
                guard let self, let list = AwakeAppList.adding(identifier, to: self.app.settings.keepAwakeApps) else { return }
                self.apply(["keepAwakeApps": list])
            }
        }
        model.remove = { [weak self] identifier in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.apply(["keepAwakeApps": AwakeAppList.removing(identifier, from: self.app.settings.keepAwakeApps)])
            }
        }
        model.openLoginItems = { SMAppService.openSystemSettingsLoginItems() }
    }

    func show() {
        if window == nil {
            let view = NSHostingView(rootView: StoreSettingsView(model: model))
            let panel = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
            panel.title = "StayLit Settings"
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

    /// Coming back from System Settings: the login item may have changed.
    func windowDidBecomeKey(_ notification: Notification) { refresh() }

    /// Fills the window from the app's state. `system` also asks macOS for the login item's state.
    func refresh(system: Bool = true) {
        guard let window, window.isVisible else { return }
        let settings = app.settings
        let running = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }
        model.keepAwake = settings.keepAwake
        model.keepsDisplayAwake = settings.keepsDisplayAwake
        model.awakeReason = app.sentence
        model.apps = settings.keepAwakeApps.map { AwakeApp(identifier: $0, name: name(for: $0, running: running)) }
        let open = running.filter { $0.activationPolicy == .regular }.compactMap { candidate -> AwakeApp? in
            guard let identifier = candidate.bundleIdentifier else { return nil }
            return AwakeApp(identifier: identifier, name: candidate.localizedName ?? identifier)
        }
        model.choices = AwakeAppList.choices(running: open, listed: settings.keepAwakeApps, own: Bundle.main.bundleIdentifier)
        if system {
            let status = SMAppService.mainApp.status
            model.launchAtLogin = status == .enabled
            model.loginNeedsApproval = status == .requiresApproval
        }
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

    /// The list grows and shrinks; keep the title bar where it is.
    private func fit() {
        guard let window, let hosting, window.isVisible else { return }
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        guard frame != window.frame else { return }
        window.setFrame(frame, display: true)
    }

    /// The whole patch is validated before anything is written; a refused change says why.
    private func apply(_ values: [String: Any]) {
        do {
            try app.applyOwnSettings(values)
            model.message = nil
        } catch {
            model.message = error.localizedDescription
            NSSound.beep()
        }
        refresh()
    }
}
