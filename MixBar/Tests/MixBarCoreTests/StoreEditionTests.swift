import AppKit
import SwiftUI
import XCTest
@testable import MixBarCore

/// The App Store edition: how it is recognised, and its own settings window.
/// With MIXBAR_SETTINGS_SNAPSHOT=/dir/name.png the render test also writes
/// name-{light,dark}-{empty,saved,many,denied}.png beside it.
final class StoreEditionTests: XCTestCase {
    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
    }

    func testSandboxIsReadFromTheContainerVariableTheSystemSets() {
        XCTAssertFalse(AppSandbox.isActive(environment: [:]))
        XCTAssertFalse(AppSandbox.isActive(environment: ["HOME": "/Users/someone"]))
        XCTAssertTrue(AppSandbox.isActive(environment: ["APP_SANDBOX_CONTAINER_ID": "dev.blumhardt.mixbar"]))
    }

    func testStoreEditionHasItsOwnIdentifierAndEveryOtherHostIsTheDirectBuild() {
        XCTAssertEqual(AppIdentity.bundleIdentifier(of: "dev.blumhardt.mixbar"), "dev.blumhardt.mixbar")
        XCTAssertEqual(AppIdentity.bundleIdentifier(of: "com.andrew.mixbar"), "com.andrew.mixbar")
        XCTAssertEqual(AppIdentity.bundleIdentifier(of: "com.apple.dt.xctest.tool"), "com.andrew.mixbar")
        XCTAssertEqual(AppIdentity.bundleIdentifier(of: nil), "com.andrew.mixbar")
        XCTAssertNotEqual(AppIdentity.storeBundleIdentifier, AppIdentity.directBundleIdentifier)
    }

    func testSummaryMatchesTheWordsMacToolsUses() {
        XCTAssertEqual(SavedVolumes.summary(AppVolume(bundleIdentifier: "a.b", name: "A", volume: 0.65)), "65%")
        XCTAssertEqual(SavedVolumes.summary(AppVolume(bundleIdentifier: "a.b", name: "A", volume: 2)), "200%")
        XCTAssertEqual(SavedVolumes.summary(AppVolume(bundleIdentifier: "a.b", name: "A", volume: 0.65, muted: true)), "Muted")
        XCTAssertEqual(SavedVolumes.summary(AppVolume(bundleIdentifier: "a.b", name: "A", volume: 1.2, outputDeviceUID: "airpods")), "120%, own output")
    }

    func testForgettingRemovesOnlyThatAppAndTheResultIsAPatchTheStoreAccepts() throws {
        let list = [AppVolume(bundleIdentifier: "com.apple.Music", name: "Music", volume: 0.5),
                    AppVolume(bundleIdentifier: "com.apple.Safari", name: "Safari", volume: 1.5, muted: true, outputDeviceUID: "airpods")]
        let kept = SavedVolumes.forgetting("com.apple.Music", in: list)
        XCTAssertEqual(kept.map(\.bundleIdentifier), ["com.apple.Safari"])
        XCTAssertEqual(SavedVolumes.forgetting("not.saved", in: list), list)

        let suite = "MixBarCoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        store.write(try SettingsPatch(data: SettingsPatch.data(appVolumes: list)), nameFor: { $0 == "com.apple.Music" ? "Music" : "Safari" })
        XCTAssertEqual(store.settings.appVolumes, list)
        store.write(try SettingsPatch(data: SettingsPatch.data(appVolumes: kept)))
        XCTAssertEqual(store.settings.appVolumes, kept, "the remaining app keeps its name, volume, mute and output")
        store.write(try SettingsPatch(data: SettingsPatch.data(appVolumes: [])))
        XCTAssertEqual(store.settings.appVolumes, [])
    }

    private func saved(_ count: Int) -> [AppVolume] {
        (0..<count).map { index in
            AppVolume(bundleIdentifier: "com.example.app\(index)", name: index == 0 ? "An App With A Name Far Too Long To Fit On One Row Of The Window" : "App \(index)",
                      volume: Double(index % 20) / 10, muted: index % 7 == 3, outputDeviceUID: index % 5 == 2 ? "airpods" : nil)
        }
    }

    func testSettingsWindowRendersAtItsWidthAndScrollsALongList() throws {
        let path = ProcessInfo.processInfo.environment["MIXBAR_SETTINGS_SNAPSHOT"]
        let empty = SettingsViewModel()
        let few = SettingsViewModel()
        few.appVolumes = saved(3)
        few.launchAtLogin = true
        let many = SettingsViewModel()
        many.appVolumes = saved(BundleIdentifier.maximumApps)
        let denied = SettingsViewModel()
        denied.appVolumes = saved(2)
        denied.captureStatus = .denied
        denied.loginNeedsApproval = true
        denied.message = "volume for com.example.app must be a number from 0 to 2."
        var heights: [String: CGFloat] = [:]
        for (name, model) in [("empty", empty), ("saved", few), ("many", many), ("denied", denied)] {
            for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
                let root = SettingsView(model: model).background(Color(nsColor: .windowBackgroundColor))
                let hosting = NSHostingView(rootView: root)
                hosting.appearance = NSAppearance(named: appearance)
                let size = hosting.fittingSize
                XCTAssertEqual(size.width, SettingsView.width, accuracy: 1, "\(name) \(mode)")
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
        let emptyHeight = try XCTUnwrap(heights["empty"]), savedHeight = try XCTUnwrap(heights["saved"])
        let manyHeight = try XCTUnwrap(heights["many"]), deniedHeight = try XCTUnwrap(heights["denied"])
        XCTAssertGreaterThan(emptyHeight, 150, "three sections shown")
        XCTAssertGreaterThan(savedHeight, emptyHeight, "three rows are taller than the empty note")
        // A hundred remembered apps scroll inside the window instead of growing it off the screen.
        XCTAssertLessThan(manyHeight, 700)
        XCTAssertGreaterThan(manyHeight, savedHeight)
        XCTAssertGreaterThan(deniedHeight, emptyHeight, "the access row, the approval row and the message all show")
    }
}
