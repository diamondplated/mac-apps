import AppKit
import ServiceManagement
import SwiftUI
import MixBarCore

/// The App Store edition's settings window. The direct build never makes one: its
/// settings stay on MixBar's page in Mac Tools.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let mixer: MixerController
    private let model = SettingsViewModel()
    private var window: NSWindow?
    private var hosting: NSHostingView<SettingsView>?
    var openPrivacySettings: () -> Void = {}

    init(mixer: MixerController) {
        self.mixer = mixer
        super.init()
        model.setRemembersVolumes = { [weak self] value in
            MainActor.assumeIsolated { self?.apply(["remembersVolumes": value]) }
        }
        model.setLaunchAtLogin = { [weak self] value in
            MainActor.assumeIsolated { self?.apply(["launchAtLogin": value]) }
        }
        model.forget = { [weak self] identifier in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.save(SavedVolumes.forgetting(identifier, in: self.mixer.settings.appVolumes))
            }
        }
        model.forgetAll = { [weak self] in
            MainActor.assumeIsolated { self?.save([]) }
        }
        model.openPrivacySettings = { [weak self] in
            MainActor.assumeIsolated { self?.openPrivacySettings() }
        }
        model.openLoginItems = { SMAppService.openSystemSettingsLoginItems() }
        // Fires on every step of a volume drag in the mixer, so it reads nothing from the system.
        mixer.onSettingsChanged = { [weak self] in
            MainActor.assumeIsolated { self?.refresh(system: false) }
        }
    }

    func show() {
        if window == nil {
            let view = NSHostingView(rootView: SettingsView(model: model))
            let panel = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
            panel.title = "MixBar Settings"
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

    /// Coming back from System Settings: the login item or audio access may have changed.
    func windowDidBecomeKey(_ notification: Notification) { refresh() }

    /// `system` also asks macOS for the login item's state.
    private func refresh(system: Bool = true) {
        guard let window, window.isVisible else { return }
        let settings = mixer.settings
        model.remembersVolumes = settings.remembersVolumes
        model.appVolumes = settings.appVolumes
        model.available = mixer.audio.tapsAvailable
        model.captureStatus = mixer.engine.captureStatus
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

    private func save(_ list: [AppVolume]) {
        write(SettingsPatch.data(appVolumes: list))
    }

    private func apply(_ values: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: values) else { return }
        write(data)
    }

    /// The whole patch is validated before anything is written; a refused change says why.
    private func write(_ data: Data) {
        do {
            try mixer.applyOwnSettings(SettingsPatch(data: data))
            model.message = nil
        } catch {
            model.message = error.localizedDescription
            NSSound.beep()
        }
        refresh()
    }
}
