import AppKit
import StayLitCore

#if !STAYLIT_STORE
import ApplicationServices

/// The display-key half of StayLit: the media-key tap, the displays' DDC channels, the
/// sound-output listener and the on-screen indicator. The App Store edition is compiled
/// without any of it; its stand-in is at the end of this file.
@MainActor
final class DisplayKeys {
    private let displays = DisplayController()
    private let audio = AudioOutputMonitor()
    private let tap = MediaKeyTap()
    private let indicator = IndicatorPanel()
    private var settings = StayLitSettings()
    private var accessible = false
    private var accessPoll: Timer?
    private var screenChange: DispatchWorkItem?
    private var screenObserver: NSObjectProtocol?
    /// A display, the sound output or the tap changed, so the menu may read differently.
    var didChange: (() -> Void)?
    /// Accessibility was granted or revoked while a display-key switch is on.
    var accessChanged: (() -> Void)?

    var needsAccess: Bool { settings.wantsKeyTap && !accessible }

    /// What the running app tells the settings bridge about permissions and displays.
    var bridgeStatus: [String: Any] {
        ["permissions": ["accessibility": AXIsProcessTrusted()], "externalDisplays": displays.externalDisplays]
    }

    init() {
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
        displays.didChange = { [weak self] in MainActor.assumeIsolated { self?.didChange?() } }
        audio.onChange = { [weak self] in MainActor.assumeIsolated { self?.didChange?() } }
        tap.decide = { [weak self] key in
            MainActor.assumeIsolated {
                guard let self else { return .pass }
                let volumeDisplay = VolumeTarget.resolve(output: self.audio.output, displays: self.displays.displays)
                return KeyRouter.decide(key, pointerDisplay: self.displays.pointerDisplay(), volumeDisplay: volumeDisplay, displays: self.displays.displays,
                                        brightnessOn: self.settings.brightnessKeysControlDisplays, volumeOn: self.settings.volumeKeysControlDisplays)
            }
        }
        tap.perform = { [weak self] claim in MainActor.assumeIsolated { self?.perform(claim) } }
        tap.didChange = { [weak self] in MainActor.assumeIsolated { self?.didChange?() } }
    }

    /// Applies the two switches: the tap, the sound-output listener, a first read of any
    /// display not read yet, and the Accessibility poll.
    func apply(_ settings: StayLitSettings) {
        self.settings = settings
        accessible = AXIsProcessTrusted()
        tap.setWanted(settings.wantsKeyTap)
        if settings.volumeKeysControlDisplays { audio.start() } else { audio.stop() }
        if settings.wantsKeyTap && displays.needsProbe { displays.refresh(probe: true) }
        updateAccessPoll()
    }

    func refreshDisplays() { displays.refresh(probe: settings.wantsKeyTap) }

    /// Displays arrive in bursts when one connects; list them once the burst settles.
    private func screensChanged() {
        screenChange?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refreshDisplays() } }
        screenChange = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    /// Accessibility changes post no notification, so poll while a display-key switch is on:
    /// to install the tap once access is granted, and to remove it if access is revoked.
    private func updateAccessPoll() {
        if settings.wantsKeyTap, accessPoll == nil {
            accessPoll = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, AXIsProcessTrusted() != self.accessible else { return }
                    self.accessChanged?()
                }
            }
        } else if !settings.wantsKeyTap, let accessPoll {
            accessPoll.invalidate(); self.accessPoll = nil
        }
    }

    private func perform(_ claim: KeyClaim) {
        let model: IndicatorModel?
        let target: UInt32
        switch claim {
        case .pass: return
        case .brightness(let display, let up): model = displays.adjustBrightness(display, up: up); target = display
        case .volume(let display, let up): model = displays.adjustVolume(display, up: up); target = display
        case .mute(let display): model = displays.adjustVolume(display, up: nil); target = display
        }
        // Brightness shows on the display that changed; volume on the display under the pointer.
        let shownOn: UInt32
        if case .brightness = claim { shownOn = target } else { shownOn = displays.pointerDisplay()?.id ?? target }
        if let model { indicator.show(model, on: shownOn) }
    }

    func requestAccess() {
        // Native requests are restricted to this explicit user action.
        if !AXIsProcessTrusted() {
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
    }

    func stop() {
        accessPoll?.invalidate()
        tap.remove()
        audio.stop()
    }
}

#else

/// The App Store edition keeps the Mac awake and nothing else. The display keys need a
/// private display interface and an event tap, so that half is not compiled in: no tap,
/// no display access, no Accessibility request.
@MainActor
final class DisplayKeys {
    var didChange: (() -> Void)?
    var accessChanged: (() -> Void)?
    let needsAccess = false
    var bridgeStatus: [String: Any] { [:] }
    func apply(_ settings: StayLitSettings) {}
    func refreshDisplays() {}
    func requestAccess() {}
    func stop() {}
}

#endif
