import AppKit
import SwiftUI

/// One app on the keep-awake list, or one that could be added to it.
public struct AwakeApp: Identifiable, Equatable {
    public let identifier: String
    public let name: String
    public var id: String { identifier }
    public init(identifier: String, name: String) { self.identifier = identifier; self.name = name }
}

/// Edits to the keep-awake list from the settings window. Every result is a list the
/// settings patch accepts.
public enum AwakeAppList {
    public static func removing(_ identifier: String, from list: [String]) -> [String] {
        list.filter { $0 != identifier }
    }

    /// The list with one more app at the end, or nil when it is already there, is not a
    /// bundle identifier the patch accepts, or the list is full.
    public static func adding(_ identifier: String, to list: [String]) -> [String]? {
        guard BundleIdentifier.isValid(identifier), !list.contains(identifier), list.count < BundleIdentifier.maximumApps else { return nil }
        return list + [identifier]
    }

    /// The open apps that can be added: one entry per app, by name, without the apps
    /// already listed and without StayLit itself. Empty when the list is full.
    public static func choices(running: [AwakeApp], listed: [String], own: String?) -> [AwakeApp] {
        guard listed.count < BundleIdentifier.maximumApps else { return [] }
        var seen = Set(listed)
        if let own { seen.insert(own) }
        return running
            .filter { BundleIdentifier.isValid($0.identifier) && seen.insert($0.identifier).inserted }
            .sorted { ($0.name.lowercased(), $0.identifier) < ($1.name.lowercased(), $1.identifier) }
    }
}

/// What the App Store edition's settings window shows. The app fills it from the saved
/// settings and applies each change through the same validated patch the bridge uses.
public final class StoreSettingsModel: ObservableObject {
    @Published public var keepAwake = false
    @Published public var keepsDisplayAwake = false
    /// The sentence the menu's first line shows, or nil when nothing keeps the Mac awake.
    @Published public var awakeReason: String?
    @Published public var apps: [AwakeApp] = []
    /// Open apps that can be added to the list.
    @Published public var choices: [AwakeApp] = []
    @Published public var launchAtLogin = false
    /// macOS is waiting for the login item to be allowed in System Settings.
    @Published public var loginNeedsApproval = false
    /// Why the last change was not saved.
    @Published public var message: String?

    public var setKeepAwake: (Bool) -> Void = { _ in }
    public var setKeepsDisplayAwake: (Bool) -> Void = { _ in }
    public var setLaunchAtLogin: (Bool) -> Void = { _ in }
    public var add: (String) -> Void = { _ in }
    public var remove: (String) -> Void = { _ in }
    public var openLoginItems: () -> Void = {}

    public init() {}
}

/// StayLit's own settings window, for the copy that Mac Tools does not manage. It holds
/// the keep-awake settings from StayLit's page in Mac Tools, in the same words.
public struct StoreSettingsView: View {
    public static let width: CGFloat = 460
    static let rowHeight: CGFloat = 30
    /// More listed apps than this scroll inside the window.
    static let visibleRows = 8
    @ObservedObject var model: StoreSettingsModel
    public init(model: StoreSettingsModel) { self.model = model }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            keepAwake
            apps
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

    private var keepAwake: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Keep Awake").font(.headline)
            Toggle("Keep the Mac awake", isOn: Binding(get: { model.keepAwake }, set: { model.setKeepAwake($0) }))
            Toggle("Keep the display on too", isOn: Binding(get: { model.keepsDisplayAwake }, set: { model.setKeepsDisplayAwake($0) }))
            if let reason = model.awakeReason {
                HStack(spacing: 10) {
                    Text("Right now").fixedSize()
                    Spacer(minLength: 4)
                    Text(reason).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                }
            }
            footnote("StayLit lives in the menu bar. Use its menu to keep the Mac awake for a set time. On battery below 20 percent it lets the Mac sleep.")
        }
    }

    private var apps: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Awake While These Apps Run").font(.headline)
            if model.apps.isEmpty {
                Text("No apps yet.").foregroundStyle(.secondary)
            } else if model.apps.count > Self.visibleRows {
                ScrollView(.vertical) { rows }
                    .frame(height: Self.rowHeight * CGFloat(Self.visibleRows))
            } else {
                rows
            }
            Menu("Add App") {
                if model.choices.isEmpty { Text("No other apps are open") }
                ForEach(model.choices) { choice in
                    Button(choice.name) { model.add(choice.identifier) }
                }
            }
            .fixedSize()
            .disabled(model.apps.count >= BundleIdentifier.maximumApps)
            footnote("Open an app to add it here. The Mac stays awake while any app on the list is running.")
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(model.apps) { app in
                HStack(spacing: 10) {
                    Text(app.name).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    Button(role: .destructive) { model.remove(app.identifier) } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove \(app.name)")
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
