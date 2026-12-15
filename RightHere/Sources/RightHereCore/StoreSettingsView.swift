import SwiftUI

/// What the App Store edition's window shows. The app fills it and applies each change
/// through the same validated patch the settings bridge uses.
public final class StoreSettingsModel: ObservableObject {
    public struct Folder: Equatable, Identifiable {
        public let path: String
        /// The path as shown: "~/Projects".
        public let label: String
        /// The Finder extension has this folder open.
        public let isActive: Bool
        public var id: String { path }
        public init(path: String, label: String, isActive: Bool) {
            self.path = path
            self.label = label
            self.isActive = isActive
        }
    }

    @Published public var extensionEnabled = false
    @Published public var folders: [Folder] = []
    @Published public var settings = RightHereSettings()
    @Published public var terminals: [Terminal] = []
    @Published public var newType = ""
    /// Why the last change was not saved.
    @Published public var message: String?

    public var openExtensionSettings: () -> Void = {}
    public var addFolder: () -> Void = {}
    public var removeFolder: (String) -> Void = { _ in }
    /// A settings patch, as the bridge would receive it.
    public var apply: ([String: Any]) -> Void = { _ in }

    public init() {}

    /// The terminal Open Terminal Here will use: the saved one if installed, otherwise Terminal.
    public var terminalIdentifier: String {
        Terminal.resolve(saved: settings.terminalBundleIdentifier, available: terminals).identifier
    }

    public func addType() {
        switch NewFileTypes.adding(newType, to: settings.newFileExtensions) {
        case .failure(let problem):
            message = problem.localizedDescription
        case .success(let list):
            newType = ""
            apply(["newFileExtensions": list])
        }
    }

    /// The last type stays: New File with nothing to offer is switched off with its toggle.
    public func removeType(_ ext: String) {
        let list = settings.newFileExtensions
        guard list.count > 1, list.contains(ext) else { return }
        apply(["newFileExtensions": list.filter { $0 != ext }])
    }
}

/// RightHere's own window, for the copy that Mac Tools does not manage. It holds the
/// settings from RightHere's page in Mac Tools, in the same words, plus the folders the
/// sandbox needs the user to choose.
public struct StoreSettingsView: View {
    public static let width: CGFloat = 460
    static let rowHeight: CGFloat = 28
    /// More folders, or more New File types, than this scroll inside the window, so the
    /// fullest window still fits a 13-inch display.
    static let visibleFolders = 4
    static let visibleTypes = 4
    @ObservedObject var model: StoreSettingsModel
    public init(model: StoreSettingsModel) { self.model = model }

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            status
            folders
            menuItems
            newFile
            terminal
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

    private var status: some View {
        HStack(spacing: 8) {
            Circle().fill(model.extensionEnabled ? Color.green : Color.secondary.opacity(0.5))
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(model.extensionEnabled ? "Finder Extension Is On" : "Finder Extension Is Off").font(.headline).lineLimit(1)
            Spacer(minLength: 4)
            Button(model.extensionEnabled ? "Open Extension Settings" : "Turn On in System Settings") { model.openExtensionSettings() }
        }
    }

    private var folders: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Folders").font(.headline)
            if model.folders.isEmpty {
                Text("No folders yet.").foregroundStyle(.secondary)
            } else if model.folders.count > Self.visibleFolders {
                ScrollView(.vertical) { folderRows }
                    .frame(height: Self.rowHeight * CGFloat(Self.visibleFolders))
            } else {
                folderRows
            }
            Button("Add Folder…") { model.addFolder() }
            footnote("New File, Open Terminal Here and Copy Path appear in the folders you add and in everything inside them. Add your home folder to use them everywhere in it.")
        }
    }

    private var folderRows: some View {
        VStack(spacing: 0) {
            ForEach(model.folders) { folder in
                HStack(spacing: 8) {
                    Image(systemName: "folder").foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(folder.label).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text(folder.isActive ? "On in Finder" : "Waiting for Finder")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                    Button(role: .destructive) { model.removeFolder(folder.path) } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove \(folder.label)")
                }
                .frame(height: Self.rowHeight)
            }
        }
    }

    private var menuItems: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Finder’s Right-Click Menu").font(.headline)
            Toggle("New File", isOn: toggle(model.settings.showsNewFile, key: "showsNewFile"))
            Toggle("Open Terminal Here", isOn: toggle(model.settings.showsOpenTerminal, key: "showsOpenTerminal"))
            Toggle("Copy Path", isOn: toggle(model.settings.showsCopyPath, key: "showsCopyPath"))
            footnote("These appear when you right-click a file, a folder, or the background of a Finder window.")
        }
    }

    private var newFile: some View {
        let types = model.settings.newFileExtensions
        return VStack(alignment: .leading, spacing: 8) {
            Text("New File").font(.headline)
            if types.count > Self.visibleTypes {
                ScrollView(.vertical) { typeRows(types) }
                    .frame(height: Self.rowHeight * CGFloat(Self.visibleTypes))
            } else {
                typeRows(types)
            }
            HStack(spacing: 6) {
                Text("Add a type")
                Spacer(minLength: 4)
                TextField("Extension", text: $model.newType, prompt: Text("csv"))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .frame(width: 90)
                    .accessibilityLabel("File extension to add")
                    .onSubmit { model.addType() }
                Button("Add") { model.addType() }
                    .disabled(NewFileTypes.cleaned(model.newType) == nil || types.count >= ExtensionName.maximumCount)
            }
            footnote("New files are empty and named untitled. An existing file is never replaced.")
        }
    }

    private func typeRows(_ types: [String]) -> some View {
        VStack(spacing: 0) {
            ForEach(types, id: \.self) { ext in
                HStack(spacing: 8) {
                    Text(MenuModel.fileTitle(forExtension: ext)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("." + ext).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                    Button(role: .destructive) { model.removeType(ext) } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .disabled(types.count <= 1)
                    .accessibilityLabel("Remove \(MenuModel.fileTitle(forExtension: ext))")
                }
                .frame(height: Self.rowHeight)
            }
        }
    }

    private var terminal: some View {
        let shown = model.terminalIdentifier
        return VStack(alignment: .leading, spacing: 8) {
            Text("Terminal").font(.headline)
            Picker("Open Terminal Here uses", selection: Binding(get: { shown }, set: { model.apply(["terminalBundleIdentifier": $0]) })) {
                ForEach(model.terminals, id: \.bundleIdentifier) { item in
                    Text(item.name).tag(item.bundleIdentifier)
                }
                if !model.terminals.contains(where: { $0.bundleIdentifier == shown }) {
                    Text("Terminal").tag(shown)
                }
            }
        }
    }

    private func toggle(_ value: Bool, key: String) -> Binding<Bool> {
        Binding(get: { value }, set: { model.apply([key: $0]) })
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
