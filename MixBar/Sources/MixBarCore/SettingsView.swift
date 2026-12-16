import AppKit
import SwiftUI

/// What the store edition's settings window shows. The app fills it from the saved
/// settings and applies each change through the same validated patch the bridge uses.
public final class SettingsViewModel: ObservableObject {
    @Published public var remembersVolumes = true
    @Published public var appVolumes: [AppVolume] = []
    @Published public var launchAtLogin = false
    /// macOS is waiting for the login item to be allowed in System Settings.
    @Published public var loginNeedsApproval = false
    @Published public var available = true
    @Published public var captureStatus: CaptureStatus = .unknown
    /// Why the last change was not saved.
    @Published public var message: String?

    public var setRemembersVolumes: (Bool) -> Void = { _ in }
    public var setLaunchAtLogin: (Bool) -> Void = { _ in }
    public var forget: (String) -> Void = { _ in }
    public var forgetAll: () -> Void = {}
    public var openPrivacySettings: () -> Void = {}
    public var openLoginItems: () -> Void = {}

    public init() {}
}

public enum SavedVolumes {
    /// "65%", "Muted", and whether it plays somewhere other than the default output.
    public static func summary(_ entry: AppVolume) -> String {
        let level = entry.muted ? "Muted" : VolumeDetent.percent(entry.volume)
        return entry.outputDeviceUID == nil ? level : level + ", own output"
    }

    /// The saved list without one app. Writing it returns that app to normal volume.
    public static func forgetting(_ bundleIdentifier: String, in list: [AppVolume]) -> [AppVolume] {
        list.filter { $0.bundleIdentifier != bundleIdentifier }
    }
}

/// MixBar's own settings window, for the copy that Mac Tools does not manage. It holds
/// the same settings as MixBar's page in Mac Tools, in the same words.
public struct SettingsView: View {
    public static let width: CGFloat = 460
    static let rowHeight: CGFloat = 30
    /// More remembered apps than this scroll inside the window.
    static let visibleRows = 8
    @ObservedObject var model: SettingsViewModel
    public init(model: SettingsViewModel) { self.model = model }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            volume
            remembered
            general
            if let message = model.message {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(width: Self.width, alignment: .leading)
    }

    private var volume: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Volume").font(.headline)
            if !model.available {
                Label("Changing one app’s volume needs macOS 14.2 or later.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }
            if model.available && model.captureStatus == .denied {
                HStack(spacing: 10) {
                    Text("MixBar isn’t allowed to control app audio").lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Open Settings") { model.openPrivacySettings() }
                }
            }
            Toggle("Remember each app’s volume", isOn: Binding(get: { model.remembersVolumes }, set: { model.setRemembersVolumes($0) }))
            footnote("Set an app’s volume from MixBar’s menu bar icon. An app left at normal volume on the usual output is never touched, and everything plays normally if MixBar quits.")
        }
    }

    private var remembered: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Remembered Apps").font(.headline)
            if model.appVolumes.isEmpty {
                Text("No app has its own volume yet.").foregroundStyle(.secondary)
            } else if model.appVolumes.count > Self.visibleRows {
                ScrollView(.vertical) { rows }
                    .frame(height: Self.rowHeight * CGFloat(Self.visibleRows))
            } else {
                rows
            }
            if model.appVolumes.count > 1 {
                Button("Forget All") { model.forgetAll() }
            }
            footnote("Forgetting an app returns it to normal volume on the usual output.")
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(model.appVolumes, id: \.bundleIdentifier) { entry in
                HStack(spacing: 10) {
                    Text(entry.name).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text(SavedVolumes.summary(entry))
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                    Button(role: .destructive) { model.forget(entry.bundleIdentifier) } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Forget \(entry.name)")
                }
                .frame(height: Self.rowHeight)
            }
        }
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("General").font(.headline)
            Toggle("Open at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
            if model.loginNeedsApproval {
                HStack(spacing: 10) {
                    Text("Needs approval in System Settings").lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Open Login Items") { model.openLoginItems() }
                }
            }
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
