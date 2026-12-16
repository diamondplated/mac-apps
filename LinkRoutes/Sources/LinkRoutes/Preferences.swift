import AppKit
import Foundation
import ServiceManagement

final class BrowserCatalog {
    // URL-handler registration alone also discovers link routers and helper apps.
    // Explicit browser identities keep fallback routing out of those loops.
    static let supportedIdentifiers: Set<String> = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome", "com.google.Chrome.canary",
        "org.chromium.Chromium", "com.microsoft.edgemac", "com.brave.Browser", "org.mozilla.firefox",
        "org.mozilla.firefoxdeveloperedition", "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
        "company.thebrowser.Browser", "com.kagi.kagimacOS", "app.zen-browser.zen"
    ]
    #if !LINKROUTES_STORE
    static let profileRoots = ["com.google.Chrome": "Google/Chrome", "com.microsoft.edgemac": "Microsoft Edge", "com.brave.Browser": "BraveSoftware/Brave-Browser"]
    #endif
    /// A Chromium browser's profiles, read from its own Local State file. The App Store
    /// edition has none: its sandbox cannot read another app's files, and macOS drops the
    /// launch argument that would select a profile.
    static func profiles(of identifier: String) -> [BrowserProfile] {
        #if LINKROUTES_STORE
        return []
        #else
        guard let relative = profileRoots[identifier] else { return [] }
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support").appendingPathComponent(relative)
        let state = root.appendingPathComponent("Local State")
        guard let size = try? state.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 8_388_608, let data = try? Data(contentsOf: state) else { return [] }
        return Routing.profiles(data: data, root: root)
        #endif
    }
    static func application(_ identifier: String) -> URL? {
        guard supportedIdentifiers.contains(identifier), identifier != applicationIdentifier, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier),
              let bundle = Bundle(url: url), bundle.bundleIdentifier == identifier,
              let declarations = bundle.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]],
              declarations.contains(where: { declaration in
                  let schemes = (declaration["CFBundleURLSchemes"] as? [String] ?? []).map { $0.lowercased() }
                  return schemes.contains("http") || schemes.contains("https")
              }) else { return nil }
        return url
    }
    static func browsers() -> [Browser] {
        let workspace = NSWorkspace.shared
        let urls = workspace.urlsForApplications(toOpen: URL(string: "https://example.com")!)
        var seen = Set<String>()
        return urls.compactMap { url in
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, !seen.contains(id), application(id) != nil else { return nil }
            seen.insert(id)
            let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String ?? url.deletingPathExtension().lastPathComponent
            return Browser(identifier: id, name: name, profiles: BrowserCatalog.profiles(of: id))
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    static func systemDefault() -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!) else { return nil }
        return Bundle(url: url)?.bundleIdentifier
    }
    static var isDefault: Bool {
        ["http", "https"].contains { scheme in
            NSWorkspace.shared.urlForApplication(toOpen: URL(string: "\(scheme)://example.com")!).flatMap { Bundle(url: $0)?.bundleIdentifier } == applicationIdentifier
        }
    }
}
struct SettingsSnapshot: Encodable {
    let schemaVersion = 1
    let app = "linkRoutes"
    let launchAtLogin: Bool
    let loginStatus: String
    let defaultBrowserIdentifier: String
    let rules: [RouteRule]
    let availableBrowsers: [Browser]
    let isDefaultBrowser: Bool
    let stripsTrackingParameters: Bool
    let unwrapsRedirects: Bool
    let fileRules: [FileRule]
    /// Extensions LinkRoutes is currently the default app for. Read-only.
    let takenOverExtensions: [String]
    var configuration: Configuration {
        Configuration(defaultBrowserIdentifier: defaultBrowserIdentifier, rules: rules, stripsTrackingParameters: stripsTrackingParameters, unwrapsRedirects: unwrapsRedirects)
    }
}
struct SettingsPatch {
    var configuration: Configuration
    var launchAtLogin: Bool?
    /// The complete replacement list, already validated, when the patch carries one.
    var fileRules: [FileRule]?
    var stopRoutingFiles = false
    /// The App Store edition routes web links only: it has no file rules to write or stop.
    static func writableKeys(for edition: Edition) -> Set<String> {
        var keys: Set<String> = ["launchAtLogin", "defaultBrowserIdentifier", "rules", "stripsTrackingParameters", "unwrapsRedirects"]
        if edition.routesFiles { keys.formUnion(["fileRules", "stopRoutingFiles"]) }
        return keys
    }
    init(data: Data, current: Configuration, browsers: [Browser], fileService: FileDefaultsService = LaunchServicesFileDefaults(), edition: Edition = .current) throws {
        guard data.count <= 262_144, let values = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(values.keys).isSubset(of: Self.writableKeys(for: edition)) else { throw RouteError.invalid("Unknown or read-only setting, or oversized patch.") }
        if let value = values["launchAtLogin"] {
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { throw RouteError.invalid("launchAtLogin must be a Boolean.") }
            launchAtLogin = number.boolValue
        }
        if let value = values["stopRoutingFiles"] {
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { throw RouteError.invalid("stopRoutingFiles must be a Boolean.") }
            stopRoutingFiles = number.boolValue
        }
        if let value = values["fileRules"] {
            guard !stopRoutingFiles else { throw RouteError.invalid("Send either fileRules or stopRoutingFiles, not both.") }
            guard let rows = value as? [[String: Any]] else { throw RouteError.invalid("fileRules must be an array of file rule objects.") }
            var parsed: [FileRule] = []
            for row in rows {
                guard Set(row.keys).isSubset(of: ["id", "fileExtension", "folder", "applicationIdentifier"]),
                      let id = row["id"] as? String, let ext = row["fileExtension"] as? String, let app = row["applicationIdentifier"] as? String else {
                    throw RouteError.invalid("A file rule contains unknown fields or missing values.")
                }
                var folder: String?
                if let raw = row["folder"], !(raw is NSNull) {
                    guard let text = raw as? String else { throw RouteError.invalid("A file rule's folder must be a string.") }
                    folder = text
                }
                parsed.append(FileRule(id: id, fileExtension: ext, folder: folder, applicationIdentifier: app))
            }
            fileRules = try FileRouting.validate(parsed, service: fileService)
        }
        var config = current
        for (key, path) in [("stripsTrackingParameters", \Configuration.stripsTrackingParameters), ("unwrapsRedirects", \Configuration.unwrapsRedirects)] {
            guard let value = values[key] else { continue }
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { throw RouteError.invalid("\(key) must be a Boolean.") }
            config[keyPath: path] = number.boolValue
        }
        if let value = values["defaultBrowserIdentifier"] {
            guard let identifier = value as? String else { throw RouteError.invalid("defaultBrowserIdentifier must be a string.") }
            config.defaultBrowserIdentifier = identifier
        }
        if let value = values["rules"] {
            guard let rows = value as? [[String: Any]] else { throw RouteError.invalid("rules must be an array of rule objects.") }
            for row in rows {
                guard Set(row.keys).isSubset(of: ["id", "domain", "includeSubdomains", "browserIdentifier", "profileDirectory", "sourceBundleIdentifier"]),
                      let bool = row["includeSubdomains"] as? NSNumber, CFGetTypeID(bool) == CFBooleanGetTypeID() else { throw RouteError.invalid("A rule contains unknown fields or an invalid includeSubdomains value.") }
                if let source = row["sourceBundleIdentifier"], !(source is NSNull), !(source is String) { throw RouteError.invalid("sourceBundleIdentifier must be a string.") }
                // Refused by name, so the reason is not "unavailable profile": this edition has no profiles at all.
                if !edition.opensProfiles, let profile = row["profileDirectory"], !(profile is NSNull) { throw RouteError.invalid("The App Store edition cannot open a browser profile.") }
            }
            config.rules = try JSONDecoder().decode([RouteRule].self, from: JSONSerialization.data(withJSONObject: rows))
        }
        // Login-only changes remain possible when no browsers are installed or an
        // old selected browser was removed. Routing changes always validate fully.
        configuration = values["rules"] != nil || values["defaultBrowserIdentifier"] != nil ? try Routing.validate(config, browsers: browsers) : config
    }
}
final class Preferences {
    static let shared = Preferences()
    static let changed = Notification.Name("com.andrew.mactools.settingsChanged")
    private let defaults = UserDefaults.standard
    var fileStore: FileRoutingStore { FileRoutingStore(defaults: defaults) }
    func configuration(browsers: [Browser]) -> Configuration {
        defaults.synchronize()
        if let data = defaults.data(forKey: "routingConfiguration"), let configuration = try? JSONDecoder().decode(Configuration.self, from: data) { return configuration }
        let defaultID = BrowserCatalog.systemDefault().flatMap { id in browsers.contains(where: { $0.identifier == id }) ? id : nil }
        return Configuration(defaultBrowserIdentifier: defaultID ?? browsers.first(where: { $0.identifier == "com.apple.Safari" })?.identifier ?? browsers.first?.identifier ?? "", rules: [])
    }
    func snapshot() -> SettingsSnapshot {
        let browsers = BrowserCatalog.browsers(), config = configuration(browsers: browsers), status = SMAppService.mainApp.status
        let name: String
        switch status { case .enabled: name = "enabled"; case .notRegistered: name = "notRegistered"; case .requiresApproval: name = "requiresApproval"; case .notFound: name = "notFound"; @unknown default: name = "unknown" }
        let files = fileStore.load(), service = LaunchServicesFileDefaults()
        return SettingsSnapshot(launchAtLogin: status == .enabled, loginStatus: name, defaultBrowserIdentifier: config.defaultBrowserIdentifier, rules: config.rules, availableBrowsers: browsers, isDefaultBrowser: BrowserCatalog.isDefault, stripsTrackingParameters: config.stripsTrackingParameters, unwrapsRedirects: config.unwrapsRedirects, fileRules: files.rules, takenOverExtensions: FileTakeover.takenOver(files, service: service))
    }
    func apply(data: Data) throws {
        let browsers = BrowserCatalog.browsers()
        let patch = try SettingsPatch(data: data, current: configuration(browsers: browsers), browsers: browsers)
        let encoded = try JSONEncoder().encode(patch.configuration)
        if let enabled = patch.launchAtLogin {
            if enabled && SMAppService.mainApp.status != .enabled && SMAppService.mainApp.status != .requiresApproval { try SMAppService.mainApp.register() }
            if !enabled && SMAppService.mainApp.status != .notRegistered { try SMAppService.mainApp.unregister() }
        }
        // Taking over or handing back types happens only after the whole patch validated.
        var fileFailure: Error?
        do {
            if patch.stopRoutingFiles { try fileStore.stopRouting(service: LaunchServicesFileDefaults()) }
            else if let rules = patch.fileRules { try fileStore.replace(rules: rules, service: LaunchServicesFileDefaults()) }
        } catch let error as PartialRestore { fileFailure = error }
        // One data value commits the complete routing configuration atomically.
        defaults.set(encoded, forKey: "routingConfiguration")
        defaults.synchronize()
        announce()
        if let fileFailure { throw fileFailure }
    }
    /// A change from the App Store edition's own settings window: the same validated patch
    /// the bridge takes. A refused change throws and writes nothing.
    func applyOwnSettings(_ values: [String: Any]) throws {
        try apply(data: JSONSerialization.data(withJSONObject: values))
    }
    /// Tells Mac Tools and a running LinkRoutes that the settings changed. The App Store
    /// edition has no manager and no second process: its window tells the app directly.
    private func announce() {
        guard Edition.current.usesMacTools else { return }
        DistributedNotificationCenter.default().postNotificationName(Self.changed, object: applicationIdentifier, userInfo: nil, deliverImmediately: true)
    }
    /// The menu's "Stop Routing Files…": the same path as the bridge's `stopRoutingFiles`.
    func stopRoutingFiles() throws {
        defer { announce() }
        try fileStore.stopRouting(service: LaunchServicesFileDefaults())
    }
    #if !LINKROUTES_STORE
    static func runCommand(_ arguments: [String]) -> Int32 {
        do {
            guard arguments.count == 2, ["read", "write"].contains(arguments[1]) else { throw RouteError.invalid("Usage: --mac-tools-settings read|write") }
            if arguments[1] == "write" { try shared.apply(data: FileHandle.standardInput.readDataToEndOfFile()) }
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            var output = try encoder.encode(shared.snapshot()); output.append(10)
            FileHandle.standardOutput.write(output); return 0
        } catch {
            // Deliberately never echo supplied URLs or input JSON.
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8)); return 1
        }
    }
    #endif
}
