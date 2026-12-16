import AppKit
import SwiftUI
import XCTest
@testable import LinkRoutes

/// The App Store edition: what it leaves out, and its own settings window.
/// With LINKROUTES_SETTINGS_SNAPSHOT=/dir/name.png the render test also writes
/// name-{light,dark}-{empty,listed,many,busy}.png beside it.
final class StoreEditionTests: XCTestCase {
    let safari = Browser(identifier: "com.apple.Safari", name: "Safari", profiles: [])
    let chrome = Browser(identifier: "com.google.Chrome", name: "Chrome", profiles: [BrowserProfile(directory: "Profile 1", name: "Work")])
    var browsers: [Browser] { [safari, chrome] }
    var choices: [SettingsChoice] { browsers.map { SettingsChoice(identifier: $0.identifier, name: $0.name) } }
    let slack = "com.tinyspeck.slackmacgap"

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
    }

    func config(_ rules: [RouteRule] = []) -> Configuration { Configuration(defaultBrowserIdentifier: safari.identifier, rules: rules) }

    func patch(_ json: String, _ edition: Edition, current: [RouteRule] = []) throws -> SettingsPatch {
        try SettingsPatch(data: Data(json.utf8), current: config(current), browsers: browsers, fileService: FakeDefaults(), edition: edition)
    }

    /// The patch the settings window would send for this rule list.
    func patch(rules: [RouteRule], _ edition: Edition) throws -> SettingsPatch {
        let data = try JSONSerialization.data(withJSONObject: ["rules": try RuleEdits.patchValue(rules)])
        return try SettingsPatch(data: data, current: config(), browsers: browsers, fileService: FakeDefaults(), edition: edition)
    }

    func testTestsRunAsTheDirectBuildAndTheStoreEditionHasItsOwnIdentifier() {
        XCTAssertEqual(Edition.current, .direct, "the suite is compiled without LINKROUTES_STORE")
        XCTAssertEqual(applicationIdentifier, "com.andrew.linkroutes")
        XCTAssertEqual(Edition.direct.bundleIdentifier, "com.andrew.linkroutes")
        XCTAssertEqual(Edition.store.bundleIdentifier, "dev.blumhardt.linkroutes")
        XCTAssertTrue(Edition.direct.opensProfiles)
        XCTAssertTrue(Edition.direct.routesFiles)
        XCTAssertTrue(Edition.direct.usesMacTools)
        XCTAssertFalse(Edition.store.opensProfiles)
        XCTAssertFalse(Edition.store.routesFiles)
        XCTAssertFalse(Edition.store.usesMacTools)
    }

    func testStorePatchRefusesFileSettingsAndWritesNothingFromThatPatch() throws {
        let fileRules = #"{"fileRules":[{"id":"a","fileExtension":"md","folder":null,"applicationIdentifier":"com.example.editor"}]}"#
        XCTAssertNoThrow(try patch(fileRules, .direct))
        XCTAssertThrowsError(try patch(fileRules, .store))
        XCTAssertNoThrow(try patch(#"{"stopRoutingFiles":true}"#, .direct))
        XCTAssertThrowsError(try patch(#"{"stopRoutingFiles":true}"#, .store))
        XCTAssertThrowsError(try patch(#"{"stopRoutingFiles":false}"#, .store))
        XCTAssertThrowsError(try patch(#"{"fileRules":[]}"#, .store))
        // One refused key refuses the whole patch, so the accepted key beside it is not written either.
        XCTAssertThrowsError(try patch(#"{"unwrapsRedirects":true,"stopRoutingFiles":true}"#, .store))
        XCTAssertEqual(SettingsPatch.writableKeys(for: .store), ["launchAtLogin", "defaultBrowserIdentifier", "rules", "stripsTrackingParameters", "unwrapsRedirects"])
        XCTAssertEqual(SettingsPatch.writableKeys(for: .direct), SettingsPatch.writableKeys(for: .store).union(["fileRules", "stopRoutingFiles"]))

        let accepted = try patch(#"{"unwrapsRedirects":true,"stripsTrackingParameters":false,"defaultBrowserIdentifier":"com.google.Chrome","launchAtLogin":true}"#, .store)
        XCTAssertTrue(accepted.configuration.unwrapsRedirects)
        XCTAssertFalse(accepted.configuration.stripsTrackingParameters)
        XCTAssertEqual(accepted.configuration.defaultBrowserIdentifier, chrome.identifier)
        XCTAssertEqual(accepted.launchAtLogin, true)
        XCTAssertNil(accepted.fileRules)
        XCTAssertFalse(accepted.stopRoutingFiles)
    }

    func testStorePatchRefusesARuleThatNamesABrowserProfile() throws {
        let id = UUID().uuidString
        func rules(_ extra: String) -> String {
            "{\"rules\":[{\"id\":\"\(id)\",\"domain\":\"example.com\",\"includeSubdomains\":true,\"browserIdentifier\":\"com.google.Chrome\"\(extra)}]}"
        }
        // The profile exists, so the direct build takes the rule; only the edition refuses it.
        XCTAssertEqual(try patch(rules(",\"profileDirectory\":\"Profile 1\""), .direct).configuration.rules.first?.profileDirectory, "Profile 1")
        XCTAssertThrowsError(try patch(rules(",\"profileDirectory\":\"Profile 1\""), .store)) { error in
            XCTAssertEqual(error.localizedDescription, "The App Store edition cannot open a browser profile.")
        }
        XCTAssertThrowsError(try patch(rules(",\"profileDirectory\":\"Missing\""), .store))
        XCTAssertThrowsError(try patch(rules(",\"profileDirectory\":7"), .store))
        // No profile, written either way, is fine.
        XCTAssertNil(try patch(rules(""), .store).configuration.rules.first?.profileDirectory)
        XCTAssertNil(try patch(rules(",\"profileDirectory\":null"), .store).configuration.rules.first?.profileDirectory)
        // A source app is not a profile.
        XCTAssertEqual(try patch(rules(",\"sourceBundleIdentifier\":\"\(slack)\""), .store).configuration.rules.first?.sourceBundleIdentifier, slack)

        // One profile rule refuses the whole list, so the good rule beside it is not saved.
        let good = RouteRule(domain: "example.org", includeSubdomains: false, browserIdentifier: safari.identifier)
        let profile = RouteRule(domain: "example.com", includeSubdomains: true, browserIdentifier: chrome.identifier, profileDirectory: "Profile 1")
        XCTAssertNoThrow(try patch(rules: [good, profile], .direct))
        XCTAssertThrowsError(try patch(rules: [good, profile], .store))
        XCTAssertNoThrow(try patch(rules: [good], .store))
    }

    func testARuleFromTheAddRowIsOneThePatchAccepts() throws {
        let site = RuleEdits.rule(website: "  Example.com ", includeSubdomains: true, source: "", browser: chrome.identifier)
        XCTAssertEqual(site.domain, "Example.com")
        XCTAssertTrue(site.includeSubdomains)
        XCTAssertNil(site.sourceBundleIdentifier)
        XCTAssertNil(site.profileDirectory, "a rule made in this window never names a profile")
        XCTAssertEqual(try patch(rules: [site], .store).configuration.rules, [RouteRule(id: site.id, domain: "example.com", includeSubdomains: true, browserIdentifier: chrome.identifier)])

        // With an app chosen, an empty website means every website.
        let everything = RuleEdits.rule(website: " ", includeSubdomains: true, source: slack, browser: safari.identifier)
        XCTAssertEqual(everything.domain, Routing.anyWebsite)
        XCTAssertFalse(everything.includeSubdomains)
        XCTAssertEqual(everything.sourceBundleIdentifier, slack)
        XCTAssertNoThrow(try patch(rules: [everything], .store))
        XCTAssertEqual(RuleEdits.rule(website: "*", includeSubdomains: true, source: slack, browser: safari.identifier).domain, Routing.anyWebsite)

        let both = RuleEdits.rule(website: "example.com", includeSubdomains: false, source: slack, browser: chrome.identifier)
        XCTAssertEqual(both.domain, "example.com")
        XCTAssertEqual(both.sourceBundleIdentifier, slack)
        XCTAssertNoThrow(try patch(rules: [site, everything, both], .store))

        // Without an app, a rule needs a site: the patch says so and nothing is saved.
        XCTAssertThrowsError(try patch(rules: [RuleEdits.rule(website: "", includeSubdomains: true, source: "", browser: chrome.identifier)], .store))
        XCTAssertThrowsError(try patch(rules: [RuleEdits.rule(website: "*", includeSubdomains: true, source: "", browser: chrome.identifier)], .store))
        XCTAssertThrowsError(try patch(rules: [RuleEdits.rule(website: "not a site", includeSubdomains: true, source: "", browser: chrome.identifier)], .store))
        // No browser chosen, or the same rule twice.
        XCTAssertThrowsError(try patch(rules: [RuleEdits.rule(website: "example.com", includeSubdomains: true, source: "", browser: "")], .store))
        let again = RuleEdits.rule(website: "example.com", includeSubdomains: true, source: "", browser: safari.identifier)
        XCTAssertThrowsError(try patch(rules: RuleEdits.adding(again, to: [site]), .store))
    }

    func testAPastedLinkBecomesItsSite() throws {
        XCTAssertEqual(RuleEdits.website("https://work.example.com/a/b?q=1#top"), "work.example.com")
        XCTAssertEqual(RuleEdits.website(" http://example.com:8080/ "), "example.com")
        XCTAssertEqual(RuleEdits.website("example.com"), "example.com")
        XCTAssertEqual(RuleEdits.website("  example.com  "), "example.com")
        XCTAssertEqual(RuleEdits.website(""), "")
        // Not a web link: left as typed, for the patch to refuse.
        XCTAssertEqual(RuleEdits.website("ftp://example.com/file"), "ftp://example.com/file")
        XCTAssertThrowsError(try patch(rules: [RuleEdits.rule(website: "ftp://example.com/file", includeSubdomains: true, source: "", browser: chrome.identifier)], .store))
        let pasted = RuleEdits.rule(website: "https://Work.Example.com/a?utm_source=x", includeSubdomains: false, source: "", browser: chrome.identifier)
        XCTAssertEqual(try patch(rules: [pasted], .store).configuration.rules.first?.domain, "work.example.com")
    }

    func testRemovingAndMovingKeepEveryOtherRuleAndItsOrder() throws {
        let a = RouteRule(domain: "a.example", includeSubdomains: true, browserIdentifier: safari.identifier)
        let b = RouteRule(domain: "b.example", includeSubdomains: false, browserIdentifier: chrome.identifier)
        let c = RouteRule(domain: "*", includeSubdomains: false, browserIdentifier: chrome.identifier, sourceBundleIdentifier: slack)
        let rules = [a, b, c]
        XCTAssertEqual(RuleEdits.adding(c, to: [a, b]), rules, "a new rule goes last, so it never overrides an older one")
        XCTAssertEqual(RuleEdits.removing(b.id, from: rules), [a, c])
        XCTAssertEqual(RuleEdits.removing(UUID(), from: rules), rules)
        XCTAssertEqual(RuleEdits.moving(b.id, by: -1, in: rules), [b, a, c])
        XCTAssertEqual(RuleEdits.moving(b.id, by: 1, in: rules), [a, c, b])
        XCTAssertNil(RuleEdits.moving(a.id, by: -1, in: rules), "the first rule cannot move up")
        XCTAssertNil(RuleEdits.moving(c.id, by: 1, in: rules), "the last rule cannot move down")
        XCTAssertNil(RuleEdits.moving(b.id, by: 0, in: rules))
        XCTAssertNil(RuleEdits.moving(UUID(), by: 1, in: rules))
        // The patch carries every field of every rule: what is saved is what was edited.
        XCTAssertEqual(try patch(rules: rules, .store).configuration.rules, rules)
        let moved = try XCTUnwrap(RuleEdits.moving(c.id, by: -1, in: rules))
        XCTAssertEqual(try patch(rules: moved, .store).configuration.rules, [a, c, b])
        XCTAssertEqual(try patch(rules: [], .store).configuration.rules, [])
    }

    func testRowsSayWhatEachRuleMatches() {
        let names = [slack: "Slack"]
        func row(_ rule: RouteRule) -> RuleRow { RuleEdits.row(for: rule, browsers: choices) { names[$0] ?? $0 } }
        let sub = RouteRule(domain: "example.com", includeSubdomains: true, browserIdentifier: chrome.identifier)
        XCTAssertEqual(row(sub), RuleRow(id: sub.id, website: "example.com and subdomains", source: nil, browser: "Chrome"))
        let exact = RouteRule(domain: "example.com", includeSubdomains: false, browserIdentifier: safari.identifier)
        XCTAssertEqual(row(exact).website, "example.com")
        XCTAssertEqual(row(exact).browser, "Safari")
        let any = RouteRule(domain: "*", includeSubdomains: false, browserIdentifier: safari.identifier, sourceBundleIdentifier: slack)
        XCTAssertEqual(row(any).website, "Any website")
        XCTAssertEqual(row(any).source, "Slack")
        let unknown = RouteRule(domain: "example.com", includeSubdomains: false, browserIdentifier: "com.example.gone", sourceBundleIdentifier: "com.example.quit")
        XCTAssertEqual(row(unknown).browser, "Unavailable (com.example.gone)")
        XCTAssertEqual(row(unknown).source, "com.example.quit", "an app with no known name shows its identifier")
    }

    func testSourceChoicesAreOpenAppsOncePerAppByNameWithoutLinkRoutes() {
        let running = [
            SettingsChoice(identifier: slack, name: "Slack"),
            SettingsChoice(identifier: "com.apple.mail", name: "Mail"),
            SettingsChoice(identifier: "com.apple.mail", name: "Mail"),
            SettingsChoice(identifier: "dev.blumhardt.linkroutes", name: "LinkRoutes"),
            SettingsChoice(identifier: "not a bundle identifier", name: "Broken"),
            SettingsChoice(identifier: "com.example.notes", name: "notes")
        ]
        let found = RuleEdits.sourceChoices(running: running, own: "dev.blumhardt.linkroutes")
        XCTAssertEqual(found.map(\.identifier), ["com.apple.mail", "com.example.notes", slack])
        XCTAssertEqual(RuleEdits.sourceChoices(running: running, own: nil).count, 4, "without an own identifier only the broken one is left out")
        XCTAssertEqual(RuleEdits.sourceChoices(running: [], own: nil), [])
        // Every choice is a source the patch accepts.
        for choice in found {
            XCTAssertNoThrow(try patch(rules: [RuleEdits.rule(website: "", includeSubdomains: true, source: choice.identifier, browser: safari.identifier)], .store), choice.identifier)
        }
    }

    func testStoreEditionShowsItsSettingsOnceOnAFirstLaunchByHand() {
        XCTAssertTrue(SetupOffer.shouldShowSettings(alreadyShown: false, launchedAsLoginItem: false, receivedLink: false))
        XCTAssertFalse(SetupOffer.shouldShowSettings(alreadyShown: true, launchedAsLoginItem: false, receivedLink: false))
        XCTAssertFalse(SetupOffer.shouldShowSettings(alreadyShown: false, launchedAsLoginItem: true, receivedLink: false))
        XCTAssertFalse(SetupOffer.shouldShowSettings(alreadyShown: false, launchedAsLoginItem: false, receivedLink: true), "a link that started the app is routed, not interrupted")
        XCTAssertFalse(SetupOffer.shouldShowSettings(alreadyShown: true, launchedAsLoginItem: true, receivedLink: true))
    }

    private func rows(_ count: Int) -> [RuleRow] {
        (0..<count).map { index in
            RuleRow(id: UUID(),
                    website: index == 0 ? "a-very-long-subdomain.of-a-very-long-site-name.that-cannot-fit-on-one-row.example.com and subdomains" : "site\(index).example.com",
                    source: index % 2 == 0 ? "An App With A Name Far Too Long To Fit On One Row" : nil,
                    browser: index == 0 ? "A Browser With A Very Long Name Indeed" : "Chrome")
        }
    }

    func testSettingsWindowRendersAtItsWidthAndScrollsALongList() throws {
        let path = ProcessInfo.processInfo.environment["LINKROUTES_SETTINGS_SNAPSHOT"]
        let empty = StoreSettingsModel()
        let few = StoreSettingsModel()
        few.browsers = choices
        few.fallback = safari.identifier
        few.newBrowser = safari.identifier
        few.rules = rows(3)
        few.sources = [SettingsChoice(identifier: slack, name: "Slack")]
        few.isDefault = true
        few.launchAtLogin = true
        let many = StoreSettingsModel()
        many.browsers = choices
        many.fallback = safari.identifier
        many.newBrowser = safari.identifier
        many.rules = rows(60)
        let busy = StoreSettingsModel()
        busy.browsers = choices
        busy.fallback = "com.example.gone"
        busy.rules = rows(3)
        busy.newSource = slack
        busy.sources = [SettingsChoice(identifier: slack, name: "Slack")]
        busy.unwrapsRedirects = true
        busy.loginNeedsApproval = true
        busy.message = "Enter a hostname such as example.com, without a scheme, path, or wildcard. Use punycode for international domains."
        var heights: [String: CGFloat] = [:]
        for (name, model) in [("empty", empty), ("listed", few), ("many", many), ("busy", busy)] {
            for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
                let root = StoreSettingsView(model: model).background(Color(nsColor: .windowBackgroundColor))
                let hosting = NSHostingView(rootView: root)
                hosting.appearance = NSAppearance(named: appearance)
                let size = hosting.fittingSize
                XCTAssertEqual(size.width, StoreSettingsView.width, accuracy: 1, "\(name) \(mode): a long name or message must not widen the window")
                heights[name] = size.height
                hosting.frame = NSRect(origin: .zero, size: size)
                let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: appearance)
                window.contentView = hosting
                defer { window.contentView = nil }
                hosting.layoutSubtreeIfNeeded()
                guard let path else { continue }
                let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
                hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
                let base = URL(fileURLWithPath: path).deletingPathExtension().path
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "\(base)-\(mode)-\(name).png"))
            }
        }
        let emptyHeight = try XCTUnwrap(heights["empty"]), listedHeight = try XCTUnwrap(heights["listed"])
        let manyHeight = try XCTUnwrap(heights["many"]), busyHeight = try XCTUnwrap(heights["busy"])
        XCTAssertGreaterThan(emptyHeight, 300, "four sections shown")
        XCTAssertGreaterThan(listedHeight, emptyHeight, "three rows are taller than the empty note")
        // Sixty rules scroll inside the window instead of growing it off the screen.
        XCTAssertLessThan(manyHeight, 800)
        XCTAssertGreaterThan(manyHeight, listedHeight)
        XCTAssertGreaterThan(busyHeight, listedHeight, "the approval row and the message both show")
    }
}
