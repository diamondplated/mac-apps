import AppKit
import SwiftUI

/// A browser, or an app a link can be clicked in, as the settings window lists it.
struct SettingsChoice: Identifiable, Equatable {
    let identifier: String
    let name: String
    var id: String { identifier }
}

/// One saved rule as the settings window shows it.
struct RuleRow: Identifiable, Equatable {
    let id: UUID
    /// The site, "… and subdomains", or "Any website".
    let website: String
    /// The name of the app the link must be clicked in, when the rule has one.
    let source: String?
    let browser: String
}

/// Edits to the rule list from the settings window. Every result goes through the same
/// validated patch the settings bridge takes; nothing here writes.
enum RuleEdits {
    /// The site a typed or pasted website means: a pasted link gives its host.
    static func website(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("://"), let components = URLComponents(string: trimmed), let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = components.host, !host.isEmpty else { return trimmed }
        return host
    }

    /// The rule the Add Rule row describes. With an app chosen, an empty website means
    /// every website; without one it stays empty, and the patch says a site is needed.
    /// A rule made here never names a browser profile.
    static func rule(website text: String, includeSubdomains: Bool, source: String, browser: String) -> RouteRule {
        let site = website(text)
        let source: String? = source.isEmpty ? nil : source
        let any = source != nil && (site.isEmpty || site == Routing.anyWebsite)
        return RouteRule(domain: any ? Routing.anyWebsite : site, includeSubdomains: any ? false : includeSubdomains,
                         browserIdentifier: browser, profileDirectory: nil, sourceBundleIdentifier: source)
    }

    static func adding(_ rule: RouteRule, to rules: [RouteRule]) -> [RouteRule] { rules + [rule] }

    static func removing(_ id: UUID, from rules: [RouteRule]) -> [RouteRule] { rules.filter { $0.id != id } }

    /// The list with one rule moved up (-1) or down (1), or nil when it cannot move.
    /// Order matters: the first rule that matches wins.
    static func moving(_ id: UUID, by offset: Int, in rules: [RouteRule]) -> [RouteRule]? {
        guard let index = rules.firstIndex(where: { $0.id == id }), rules.indices.contains(index + offset), offset != 0 else { return nil }
        var moved = rules
        moved.swapAt(index, index + offset)
        return moved
    }

    /// The `rules` value of a settings patch: the JSON the bridge carries.
    static func patchValue(_ rules: [RouteRule]) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(rules))
    }

    static func row(for rule: RouteRule, browsers: [SettingsChoice], sourceName: (String) -> String) -> RuleRow {
        let website = rule.domain == Routing.anyWebsite ? "Any website" : (rule.includeSubdomains ? "\(rule.domain) and subdomains" : rule.domain)
        let browser = browsers.first { $0.identifier == rule.browserIdentifier }?.name ?? "Unavailable (\(rule.browserIdentifier))"
        return RuleRow(id: rule.id, website: website, source: rule.sourceBundleIdentifier.map(sourceName), browser: browser)
    }

    /// The apps a new rule can name: the open apps, once each, by name, without
    /// LinkRoutes itself, which never sends itself a link.
    static func sourceChoices(running: [SettingsChoice], own: String?) -> [SettingsChoice] {
        var seen = Set<String>()
        if let own { seen.insert(own) }
        return running
            .filter { (try? Routing.sourceBundleIdentifier($0.identifier)) != nil && seen.insert($0.identifier).inserted }
            .sorted { ($0.name.lowercased(), $0.identifier) < ($1.name.lowercased(), $1.identifier) }
    }
}

/// What the App Store edition's settings window shows. The app fills it from the saved
/// settings and applies each change through the same validated patch the bridge uses.
final class StoreSettingsModel: ObservableObject {
    @Published var isDefault = false
    @Published var browsers: [SettingsChoice] = []
    /// The browser for links no rule matches.
    @Published var fallback = ""
    @Published var rules: [RuleRow] = []
    /// Open apps a new rule can name.
    @Published var sources: [SettingsChoice] = []
    @Published var stripsTracking = true
    @Published var unwrapsRedirects = false
    @Published var launchAtLogin = false
    /// macOS is waiting for the login item to be allowed in System Settings.
    @Published var loginNeedsApproval = false
    /// Why the last change was not saved.
    @Published var message: String?

    // The Add Rule row. Nothing is saved until Add Rule is pressed.
    @Published var newWebsite = ""
    @Published var newIncludesSubdomains = true
    @Published var newSource = ""
    @Published var newBrowser = ""

    var changeDefault: () -> Void = {}
    var setFallback: (String) -> Void = { _ in }
    var addRule: () -> Void = {}
    var removeRule: (UUID) -> Void = { _ in }
    var moveRule: (UUID, Int) -> Void = { _, _ in }
    var setStripsTracking: (Bool) -> Void = { _ in }
    var setUnwrapsRedirects: (Bool) -> Void = { _ in }
    var setLaunchAtLogin: (Bool) -> Void = { _ in }
    var openLoginItems: () -> Void = {}

    init() {}
}

/// LinkRoutes' own settings window, for the copy that Mac Tools does not manage. It holds
/// the link settings from LinkRoutes' page in Mac Tools, in the same words, without
/// browser profiles and file rules.
struct StoreSettingsView: View {
    static let width: CGFloat = 540
    static let rowHeight: CGFloat = 30
    /// More rules than this scroll inside the window.
    static let visibleRows = 6
    @ObservedObject var model: StoreSettingsModel
    init(model: StoreSettingsModel) { self.model = model }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            browser
            rules
            cleaning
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

    private var browser: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Browser").font(.headline)
            HStack(spacing: 10) {
                Text(model.isDefault ? "LinkRoutes is your default browser" : "LinkRoutes isn't your default browser yet").lineLimit(1)
                Spacer(minLength: 4)
                Button(model.isDefault ? "Restore Default Browser…" : "Make Default Browser…") { model.changeDefault() }
            }
            Picker("Open everything else in", selection: Binding(get: { model.fallback }, set: { model.setFallback($0) })) {
                if model.fallback.isEmpty { Text("Choose a browser").tag("") }
                ForEach(model.browsers) { browser in Text(browser.name).tag(browser.identifier) }
                if !model.fallback.isEmpty, !model.browsers.contains(where: { $0.identifier == model.fallback }) {
                    Text("Unavailable (\(model.fallback))").tag(model.fallback)
                }
            }
            footnote("LinkRoutes lives in the menu bar. While it is the default browser, each web link you click opens in the browser your rules choose.")
        }
    }

    private var rules: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Rules").font(.headline)
            if model.rules.isEmpty {
                Text("No rules yet.").foregroundStyle(.secondary)
            } else if model.rules.count > Self.visibleRows {
                ScrollView(.vertical) { rows }
                    .frame(height: Self.rowHeight * CGFloat(Self.visibleRows))
            } else {
                rows
            }
            newRule
            footnote("The first rule that matches wins. A rule can also depend on the app a link was clicked in: open that app to choose it, and leave the website empty to match every link from it.")
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(model.rules) { rule in
                HStack(spacing: 8) {
                    if let source = rule.source {
                        Text("From \(source)").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Text(rule.website).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                    Text(rule.browser).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    Button { model.moveRule(rule.id, -1) } label: {
                        Image(systemName: "chevron.up")
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.rules.first?.id == rule.id)
                    .accessibilityLabel("Move the rule for \(rule.website) up")
                    Button { model.moveRule(rule.id, 1) } label: {
                        Image(systemName: "chevron.down")
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.rules.last?.id == rule.id)
                    .accessibilityLabel("Move the rule for \(rule.website) down")
                    Button(role: .destructive) { model.removeRule(rule.id) } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove the rule for \(rule.website)")
                }
                .frame(height: Self.rowHeight)
            }
        }
    }

    /// Two lines: what to match, then where it goes.
    private var newRule: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                TextField("Website", text: $model.newWebsite, prompt: Text(model.newSource.isEmpty ? "example.com" : "Any website"))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .accessibilityLabel("Website")
                    .onSubmit { model.addRule() }
                Toggle("Include subdomains", isOn: $model.newIncludesSubdomains).fixedSize()
            }
            HStack(spacing: 8) {
                Picker("Links from", selection: $model.newSource) {
                    Text("Any App").tag("")
                    ForEach(model.sources) { source in Text(source.name).tag(source.identifier) }
                }
                .labelsHidden()
                .frame(width: 170)
                .accessibilityLabel("Links from")
                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                Picker("Browser", selection: $model.newBrowser) {
                    if model.newBrowser.isEmpty { Text("Choose a browser").tag("") }
                    ForEach(model.browsers) { browser in Text(browser.name).tag(browser.identifier) }
                }
                .labelsHidden()
                .frame(width: 170)
                .accessibilityLabel("Browser")
                Spacer(minLength: 4)
                Button("Add Rule") { model.addRule() }
                    .disabled(model.newBrowser.isEmpty)
            }
        }
    }

    private var cleaning: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Link Cleaning").font(.headline)
            Toggle("Remove tracking parameters", isOn: Binding(get: { model.stripsTracking }, set: { model.setStripsTracking($0) }))
            Toggle("Open the real destination of wrapped links", isOn: Binding(get: { model.unwrapsRedirects }, set: { model.setUnwrapsRedirects($0) }))
            footnote("Wrapped links include Outlook Safe Links, which let an organisation scan a link first. Unwrapping skips that.")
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
