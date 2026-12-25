import ApplicationServices
import Cocoa
import XCTest
@testable import DockPeek

final class PreviewPlacementTests: XCTestCase {
    private let visible = CGRect(x: 0, y: 76, width: 1710, height: 997)
    private let dock = CGRect(x: 800, y: 10, width: 60, height: 60)

    private func keeping(_ current: CGRect, pointer: CGPoint, width: CGFloat, height: CGFloat = 224, orientation: DockOrientation = .bottom) -> CGPoint {
        PreviewPlacement.origin(
            keeping: current, pointer: pointer, size: CGSize(width: width, height: height),
            dockFrame: dock, orientation: orientation, visibleFrame: visible
        )
    }

    func testANewPreviewCentresOverItsIcon() {
        let origin = PreviewPlacement.origin(size: CGSize(width: 700, height: 224), dockFrame: dock, orientation: .bottom, visibleFrame: visible)
        XCTAssertEqual(origin, CGPoint(x: 480, y: 84))
    }

    func testClosingAWindowLeavesTheOtherCardsWhereTheyWere() {
        let current = CGRect(x: 480, y: 84, width: 700, height: 224)
        XCTAssertEqual(keeping(current, pointer: CGPoint(x: 510, y: 280), width: 466).x, 480)
    }

    func testClosingTheLastCardBringsThePreviousOneUnderThePointer() {
        let current = CGRect(x: 480, y: 84, width: 700, height: 224)
        let pointer = CGPoint(x: 980, y: 280)
        let origin = keeping(current, pointer: pointer, width: 466)
        XCTAssertEqual(origin.x + 466, current.maxX)
        XCTAssertTrue(CGRect(origin: origin, size: CGSize(width: 466, height: 224)).contains(pointer))
    }

    func testSideDocksKeepTheTopEdge() {
        let current = CGRect(x: 80, y: 300, width: 300, height: 418)
        let origin = keeping(current, pointer: CGPoint(x: 100, y: 700), width: 246, orientation: .left)
        XCTAssertEqual(origin.y + 224, current.maxY)
    }

    func testAKeptPreviewStaysOnScreen() {
        let current = CGRect(x: 1200, y: 84, width: 494, height: 224)
        let origin = keeping(current, pointer: CGPoint(x: 1220, y: 200), width: 700)
        XCTAssertLessThanOrEqual(origin.x + 700, visible.maxX - 16)
    }
}

final class ControlThrottleTests: XCTestCase {
    func testADoubleClickCountsOnce() {
        var throttle = ControlThrottle()
        XCTAssertTrue(throttle.admit(at: 10))
        XCTAssertFalse(throttle.admit(at: 10.2))
        XCTAssertTrue(throttle.admit(at: 10.4))
    }

    func testAPressRightAfterTheCardsMovedIsIgnored() {
        var throttle = ControlThrottle()
        XCTAssertTrue(throttle.admit(at: 10))
        throttle.contentChanged(at: 11)
        XCTAssertFalse(throttle.admit(at: 11.1), "Another window has just slid under the pointer")
        XCTAssertTrue(throttle.admit(at: 11.4))
    }
}

final class TabCloseButtonTests: XCTestCase {
    private func button(_ label: String, subrole: String = "") -> TabCloseButton.Candidate {
        TabCloseButton.Candidate(subrole: subrole, label: label)
    }

    func testChromiumsLabelledButton() {
        XCTAssertEqual(TabCloseButton.index(in: [button("Close")]), 0)
        XCTAssertEqual(TabCloseButton.index(in: [button("Mute tab"), button("Close")]), 1)
    }

    func testNativeTabsMarkedButtonWinsOverLabels() {
        XCTAssertEqual(TabCloseButton.index(in: [button("Close other tabs"), button("", subrole: kAXCloseButtonSubrole)]), 1)
    }

    func testANarrowTabThatShowsOnlyMuteHasNoCloseButton() {
        XCTAssertNil(TabCloseButton.index(in: [button("Mute tab")]))
    }

    func testNeverGuessesBetweenUnknownButtons() {
        XCTAssertNil(TabCloseButton.index(in: [button("Couper le son"), button("Fermer")]))
        XCTAssertNil(TabCloseButton.index(in: []))
    }
}

/// Opt-in: works the controls of real windows, in a small app this test builds and runs.
/// They appear on screen for a few seconds. Needs a test host with Accessibility access.
final class WindowControlsIntegrationTests: XCTestCase {
    private static var fixture: FixtureApp?

    override class func setUp() {
        super.setUp()
        fixture = FixtureApp.start()
    }

    override class func tearDown() {
        fixture?.stop()
        super.tearDown()
    }

    private func window(_ title: String, tabs: Int = 0) async throws -> WindowInfo {
        try await FixtureApp.required(Self.fixture).window(title, tabs: tabs)
    }

    private func titles() throws -> [String] { try FixtureApp.required(Self.fixture).titles() }

    func testMinimizeRestoreAndClose() async throws {
        var target = try await window("Plain")
        XCTAssertTrue(target.controls.canClose && target.controls.canMinimize)

        let minimized = await WindowService.shared.perform(.minimize, on: target)
        XCTAssertEqual(minimized, .done)
        target = try await window("Plain")
        XCTAssertTrue(target.isMinimized)

        let restored = await WindowService.shared.perform(.restore, on: target)
        XCTAssertEqual(restored, .done)
        target = try await window("Plain")
        XCTAssertFalse(target.isMinimized)

        let closed = await WindowService.shared.perform(.close, on: target)
        XCTAssertEqual(closed, .done)
        XCTAssertFalse(try titles().contains("Plain"))
        let again = await WindowService.shared.perform(.close, on: target)
        XCTAssertNotEqual(again, .needsAttention, "It is already gone, so there is nothing to show the user")
    }

    func testAWindowThatWillNotCloseNeedsTheUser() async throws {
        let outcome = await WindowService.shared.perform(.close, on: try await window("Unsaved"))
        XCTAssertEqual(outcome, .needsAttention)
        XCTAssertTrue(try titles().contains("Unsaved"))
    }

    func testAWindowWithItsOwnTabsClosesOnce() async throws {
        let target = try await window("Settings")
        XCTAssertEqual(target.tabs.map(\.title), ["General", "Advanced", "About"])
        let outcome = await WindowService.shared.perform(.close, on: target)
        XCTAssertEqual(outcome, .done, "There is nothing to ask the user about")
        XCTAssertFalse(try titles().contains("Settings"))
    }

    func testClosingTheTabInFrontLeavesTheOthers() async throws {
        let target = try await window("Four", tabs: 2)
        XCTAssertEqual(target.tabs.map(\.title), ["Four", "Five"])
        let tab = try XCTUnwrap(target.tabs.first { $0.title == "Four" })
        XCTAssertTrue(tab.isSelected)
        let outcome = await WindowService.shared.perform(.closeTab(tab), on: target)
        XCTAssertEqual(outcome, .done)
        let left = try titles()
        XCTAssertFalse(left.contains("Four"))
        XCTAssertTrue(left.contains("Five"))
    }

    func testClosingANativeTabAndThenItsWindow() async throws {
        let target = try await window("One", tabs: 3)
        XCTAssertEqual(target.tabs.map(\.title), ["One", "Two", "Three"])
        let tab = try XCTUnwrap(target.tabs.first { $0.title == "Two" })
        XCTAssertNotNil(TabService.closeButton(of: tab))
        let outcome = await WindowService.shared.perform(.closeTab(tab), on: target)
        XCTAssertEqual(outcome, .done)
        let after = try await window("One")
        XCTAssertEqual(after.tabs.map(\.title), ["One", "Three"])
        XCTAssertEqual(after.tabs.first(where: \.isSelected)?.title, "One", "The tab the user was on is still in front")

        let window = await WindowService.shared.perform(.close, on: after)
        let left = try titles()
        XCTAssertEqual(window, .done)
        XCTAssertFalse(left.contains { ["One", "Three"].contains($0) }, "Closing the window closes every tab in it, not just \(left)")
    }
}

/// Closes tabs in a Chrome of its own, with an empty profile. Never in the one you use.
final class BrowserTabCloseTests: XCTestCase {
    func testClosingAChromeTabLeavesTheWindowAndTheOthers() async throws {
        guard ProcessInfo.processInfo.environment["DOCKPEEK_TEST_CHROME_TABS"] == "1" else {
            throw XCTSkip("Set DOCKPEEK_TEST_CHROME_TABS=1 to close tabs in a temporary Chrome")
        }
        try FixtureApp.requireUnlockedScreen()
        let profile = FileManager.default.temporaryDirectory.appendingPathComponent("dockpeek-chrome-\(UUID().uuidString)")
        let chrome = Process()
        chrome.executableURL = URL(fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
        chrome.arguments = [
            "--user-data-dir=\(profile.path)", "--no-first-run", "--no-default-browser-check", "--disable-sync", "--use-mock-keychain",
        ] + ["One", "Two", "Three"].map { "data:text/html,<title>\($0)</title>" }
        chrome.standardError = FileHandle.nullDevice
        try chrome.run()
        defer {
            chrome.terminate()
            chrome.waitUntilExit()
            try? FileManager.default.removeItem(at: profile)
        }
        func browser(tabs count: Int) async throws -> WindowInfo {
            for _ in 0..<100 {
                for found in WindowService.accessibilityWindows(for: chrome.processIdentifier) {
                    let tabs = TabService.tabs(in: found.element, bundleIdentifier: "com.google.Chrome")
                    // A tab is "Untitled" until its page has loaded.
                    guard tabs.count == count, !tabs.contains(where: { $0.title == "Untitled" }) else { continue }
                    return WindowInfo(
                        id: found.id, pid: chrome.processIdentifier, title: found.title, bounds: found.bounds, thumbnail: nil,
                        appIcon: nil, axElement: found.element, isMinimized: false, tabs: tabs, controls: found.controls
                    )
                }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            throw XCTestError(.timeoutWhileWaiting)
        }

        let window = try await browser(tabs: 3)
        let background = try XCTUnwrap(window.tabs.first { !$0.isSelected })
        let closed = await WindowService.shared.perform(.closeTab(background), on: window)
        XCTAssertEqual(closed, .done)
        let after = try await browser(tabs: 2)
        XCTAssertEqual(after.tabs.map(\.title), window.tabs.map(\.title).filter { $0 != background.title })
        XCTAssertEqual(after.tabs.first(where: \.isSelected)?.title, window.tabs.first(where: \.isSelected)?.title)

        let whole = await WindowService.shared.perform(.close, on: after)
        XCTAssertEqual(whole, .done)
        XCTAssertTrue(WindowService.accessibilityWindows(for: chrome.processIdentifier).isEmpty, "One press closes a browser window with all its tabs")
    }
}
