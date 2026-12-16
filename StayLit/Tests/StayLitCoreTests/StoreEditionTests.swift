import AppKit
import SwiftUI
import XCTest
@testable import StayLitCore

/// The App Store edition: what it leaves out, and its own settings window.
/// With STAYLIT_SETTINGS_SNAPSHOT=/dir/name.png the render test also writes
/// name-{light,dark}-{empty,listed,many,busy}.png beside it.
final class StoreEditionTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        suiteName = "StayLitCoreTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testTestsRunAsTheDirectBuildAndTheStoreEditionHasItsOwnIdentifier() {
        XCTAssertEqual(Edition.current, .direct, "the suite is compiled without STAYLIT_STORE")
        XCTAssertEqual(Edition.direct.bundleIdentifier, "com.andrew.staylit")
        XCTAssertEqual(Edition.store.bundleIdentifier, "dev.blumhardt.staylit")
        XCTAssertTrue(Edition.direct.hasDisplayKeys)
        XCTAssertTrue(Edition.direct.usesMacTools)
        XCTAssertFalse(Edition.store.hasDisplayKeys)
        XCTAssertFalse(Edition.store.usesMacTools)
    }

    func testStoreEditionNeverWantsTheKeyTapWhateverThePreferencesHold() throws {
        let store = SettingsStore(defaults: defaults)
        store.write(try SettingsPatch(data: Data("""
        {"keepAwake":true,"keepAwakeApps":["com.apple.dt.Xcode"],"keepsDisplayAwake":true,
         "brightnessKeysControlDisplays":true,"volumeKeysControlDisplays":true}
        """.utf8), edition: .direct))
        let direct = store.settings(for: .direct)
        XCTAssertEqual(direct, store.settings)
        XCTAssertTrue(direct.wantsKeyTap)

        let limited = store.settings(for: .store)
        XCTAssertFalse(limited.brightnessKeysControlDisplays)
        XCTAssertFalse(limited.volumeKeysControlDisplays)
        XCTAssertFalse(limited.wantsKeyTap)
        // The keep-awake half is untouched.
        XCTAssertTrue(limited.keepAwake)
        XCTAssertTrue(limited.keepsDisplayAwake)
        XCTAssertEqual(limited.keepAwakeApps, ["com.apple.dt.Xcode"])
    }

    func testStorePatchRefusesTheDisplayKeysAndWritesNothingFromThatPatch() throws {
        for key in SettingsPatch.displayKeys {
            XCTAssertTrue(SettingsPatch.writableKeys(for: .direct).contains(key), key)
            XCTAssertFalse(SettingsPatch.writableKeys(for: .store).contains(key), key)
            XCTAssertThrowsError(try SettingsPatch(data: Data("{\"\(key)\":true}".utf8), edition: .store), key)
            XCTAssertThrowsError(try SettingsPatch(data: Data("{\"\(key)\":false}".utf8), edition: .store), key)
            XCTAssertNoThrow(try SettingsPatch(data: Data("{\"\(key)\":true}".utf8), edition: .direct), key)
            // One refused key refuses the whole patch, so the accepted key beside it is not written either.
            XCTAssertThrowsError(try SettingsPatch(data: Data("{\"keepsDisplayAwake\":true,\"\(key)\":true}".utf8), edition: .store), key)
        }
        XCTAssertEqual(SettingsPatch.writableKeys(for: .store), ["keepAwake", "keepAwakeApps", "keepsDisplayAwake", "launchAtLogin"])

        let store = SettingsStore(defaults: defaults)
        store.write(try SettingsPatch(data: Data("""
        {"keepAwake":true,"keepAwakeApps":["org.videolan.vlc"],"keepsDisplayAwake":true,"launchAtLogin":false}
        """.utf8), edition: .store))
        let saved = store.settings(for: .store)
        XCTAssertTrue(saved.keepAwake)
        XCTAssertTrue(saved.keepsDisplayAwake)
        XCTAssertEqual(saved.keepAwakeApps, ["org.videolan.vlc"])
    }

    func testListEditsFromTheWindowAreAlwaysListsThePatchAccepts() throws {
        let list = ["com.apple.dt.Xcode", "org.videolan.vlc"]
        XCTAssertEqual(AwakeAppList.removing("com.apple.dt.Xcode", from: list), ["org.videolan.vlc"])
        XCTAssertEqual(AwakeAppList.removing("not.listed", from: list), list)
        XCTAssertEqual(AwakeAppList.adding("com.apple.Safari", to: list), list + ["com.apple.Safari"])
        XCTAssertNil(AwakeAppList.adding("org.videolan.vlc", to: list), "already listed")
        XCTAssertNil(AwakeAppList.adding("has space", to: list), "not a bundle identifier")
        XCTAssertNil(AwakeAppList.adding("", to: list))

        let full = (0..<BundleIdentifier.maximumApps).map { "com.example.app\($0)" }
        XCTAssertNil(AwakeAppList.adding("com.apple.Safari", to: full), "the list holds fifty apps at most")
        let almost = Array(full.dropLast())
        let added = try XCTUnwrap(AwakeAppList.adding("com.apple.Safari", to: almost))
        XCTAssertEqual(added.count, BundleIdentifier.maximumApps)
        let data = try JSONSerialization.data(withJSONObject: ["keepAwakeApps": added])
        XCTAssertNoThrow(try SettingsPatch(data: data, edition: .store))
    }

    func testChoicesAreOpenAppsNotListedNotStayLitOncePerAppByName() {
        let running = [
            AwakeApp(identifier: "org.videolan.vlc", name: "VLC"),
            AwakeApp(identifier: "com.apple.Safari", name: "Safari"),
            AwakeApp(identifier: "com.apple.Safari", name: "Safari"),
            AwakeApp(identifier: "com.apple.dt.Xcode", name: "Xcode"),
            AwakeApp(identifier: "dev.blumhardt.staylit", name: "StayLit"),
            AwakeApp(identifier: "not a bundle identifier", name: "Broken"),
            AwakeApp(identifier: "com.example.notes", name: "notes")
        ]
        let choices = AwakeAppList.choices(running: running, listed: ["com.apple.dt.Xcode"], own: "dev.blumhardt.staylit")
        XCTAssertEqual(choices.map(\.identifier), ["com.example.notes", "com.apple.Safari", "org.videolan.vlc"])
        XCTAssertEqual(AwakeAppList.choices(running: running, listed: [], own: nil).count, 5, "without an own identifier only the broken one is left out")
        let full = (0..<BundleIdentifier.maximumApps).map { "com.example.app\($0)" }
        XCTAssertEqual(AwakeAppList.choices(running: running, listed: full, own: nil), [], "nothing can be added to a full list")
    }

    func testStoreEditionShowsItsSettingsOnceOnAFirstLaunchByHand() {
        XCTAssertTrue(SetupOffer.shouldShowSettings(alreadyShown: false, launchedAsLoginItem: false))
        XCTAssertFalse(SetupOffer.shouldShowSettings(alreadyShown: true, launchedAsLoginItem: false))
        XCTAssertFalse(SetupOffer.shouldShowSettings(alreadyShown: false, launchedAsLoginItem: true))
        XCTAssertFalse(SetupOffer.shouldShowSettings(alreadyShown: true, launchedAsLoginItem: true))
    }

    private func listed(_ count: Int) -> [AwakeApp] {
        (0..<count).map { index in
            AwakeApp(identifier: "com.example.app\(index)",
                     name: index == 0 ? "An App With A Name Far Too Long To Fit On One Row Of The Settings Window" : "App \(index)")
        }
    }

    func testSettingsWindowRendersAtItsWidthAndScrollsALongList() throws {
        let path = ProcessInfo.processInfo.environment["STAYLIT_SETTINGS_SNAPSHOT"]
        let empty = StoreSettingsModel()
        let few = StoreSettingsModel()
        few.apps = listed(3)
        few.choices = [AwakeApp(identifier: "com.apple.Safari", name: "Safari")]
        few.launchAtLogin = true
        let many = StoreSettingsModel()
        many.apps = listed(BundleIdentifier.maximumApps)
        let busy = StoreSettingsModel()
        busy.apps = listed(3)
        busy.keepAwake = true
        busy.keepsDisplayAwake = true
        busy.awakeReason = "Awake while An App With A Name Far Too Long To Fit On One Row Of The Settings Window and 2 other apps are running"
        busy.loginNeedsApproval = true
        busy.message = "keepAwakeApps holds more than 50 apps."
        var heights: [String: CGFloat] = [:]
        for (name, model) in [("empty", empty), ("listed", few), ("many", many), ("busy", busy)] {
            for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
                let root = StoreSettingsView(model: model).background(Color(nsColor: .windowBackgroundColor))
                let hosting = NSHostingView(rootView: root)
                hosting.appearance = NSAppearance(named: appearance)
                let size = hosting.fittingSize
                XCTAssertEqual(size.width, StoreSettingsView.width, accuracy: 1, "\(name) \(mode): a long name or sentence must not widen the window")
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
        XCTAssertGreaterThan(emptyHeight, 150, "three sections shown")
        XCTAssertGreaterThan(listedHeight, emptyHeight, "three rows are taller than the empty note")
        // Fifty listed apps scroll inside the window instead of growing it off the screen.
        XCTAssertLessThan(manyHeight, 700)
        XCTAssertGreaterThan(manyHeight, listedHeight)
        XCTAssertGreaterThan(busyHeight, listedHeight, "the reason, the approval row and the message all show")
    }
}
