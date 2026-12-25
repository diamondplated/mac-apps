import ApplicationServices
import Cocoa
import XCTest
@testable import DockPeek

/// Opt-in: the whole preview over a real Dock icon and real windows, with a stand-in for
/// the pointer so the real one stays where it is. Needs Accessibility and Screen Recording.
@MainActor
final class HoverFlowTests: XCTestCase {
    private var fixture: FixtureApp!
    private var app: AppDelegate!
    private var pointer = NSPoint.zero
    private var icon = CGRect.zero
    private var panel: PreviewPanel { app.previewPanel }

    override func setUp() async throws {
        _ = NSApplication.shared
        fixture = try FixtureApp.required(FixtureApp.start(inDock: true))
        app = AppDelegate()
        app.setupPreviewPanel()
        app.dockObserver.pointerLocation = { [unowned self] in self.pointer }
        panel.pointerLocation = { [unowned self] in self.pointer }
        _ = try await fixture.window("One", tabs: 3)
        try await until("its Dock icon appears") { self.dockIcon() != nil }
        // The icon grows into place.
        try await pause(0.6)
        icon = try XCTUnwrap(dockIcon())
        pointer = away
    }

    override func tearDown() async throws {
        app?.dockObserver.stop()
        app?.previewPanel.orderOut(nil)
        fixture?.stop()
    }

    // MARK: - The pointer

    private var away: NSPoint { NSPoint(x: icon.midX, y: 900) }

    private func move(to point: NSPoint) {
        pointer = point
        app.dockObserver.pointerMoved()
    }

    private func dockIcon() -> CGRect? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        func value(_ name: String, _ element: AXUIElement) -> AnyObject? {
            var value: AnyObject?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        for list in value(kAXChildrenAttribute, AXUIElementCreateApplication(dock.processIdentifier)) as? [AXUIElement] ?? [] {
            for item in value(kAXChildrenAttribute, list) as? [AXUIElement] ?? [] where value(kAXTitleAttribute, item) as? String == FixtureApp.name {
                var frame = CGRect.zero
                guard let position = value(kAXPositionAttribute, item), let size = value(kAXSizeAttribute, item),
                      AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin),
                      AXValueGetValue(size as! AXValue, .cgSize, &frame.size) else { return nil }
                return DockObserver.cocoaRect(fromCarbonRect: frame)
            }
        }
        return nil
    }

    // MARK: - Waiting

    private func pause(_ seconds: TimeInterval) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private func until(_ what: String, limit: TimeInterval = 5, _ isTrue: () -> Bool) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + limit
        while !isTrue() {
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                XCTFail("Waited \(limit) s until \(what)")
                throw XCTestError(.timeoutWhileWaiting)
            }
            try await pause(0.02)
        }
    }

    private func openPreview() async throws {
        move(to: NSPoint(x: icon.midX, y: icon.midY))
        try await until("the preview opens") { self.panel.isShowing && self.panel.alphaValue == 1 }
    }

    // MARK: - Tests

    func testStaysOutOfTheWay() async throws {
        // Brushing past the icon opens nothing, however late the windows are read.
        move(to: NSPoint(x: icon.midX, y: icon.midY))
        try await pause(0.06)
        move(to: away)
        try await pause(0.8)
        XCTAssertFalse(panel.isShowing)

        // Resting on it does, with a live picture of every window.
        try await openPreview()
        try await until("live pictures arrive") { self.panel.live.images.count >= 3 }

        // Moving up past the cards closes it well inside the usual grace period.
        let left = ProcessInfo.processInfo.systemUptime
        move(to: away)
        try await until("it closes", limit: 1) { !self.panel.isShowing }
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - left, 0.45)
        XCTAssertTrue(panel.ignoresMouseEvents)

        // A click on the icon closes it, and it stays closed until the pointer leaves.
        try await openPreview()
        app.dockObserver.dismissNow()
        XCTAssertFalse(panel.isShowing)
        for step in 0..<5 {
            move(to: NSPoint(x: icon.midX + CGFloat(step), y: icon.midY))
            try await pause(0.1)
        }
        XCTAssertFalse(panel.isShowing, "It must not come back over the window that click brought forward")
        move(to: away)
        try await openPreview()
    }

    func testControlsKeepThePreviewOpenForTheNextOne() async throws {
        try await openPreview()
        let before = panel.frame
        let shown = try XCTUnwrap(panel.windows)
        let actions = try XCTUnwrap(panel.actions)
        let plain = try XCTUnwrap(shown.first { $0.title == "Plain" })
        // Resting where Plain's red light is.
        move(to: NSPoint(x: before.minX + 39, y: before.maxY - 73))

        actions.control(.close, plain)
        XCTAssertEqual(panel.live.busy, [plain.id])
        actions.control(.close, try XCTUnwrap(shown.first { $0.title == "One" }))
        try await until("the closed window leaves the preview") { self.panel.windows?.count == shown.count - 1 }
        XCTAssertFalse(fixture.titles().contains("Plain"))
        XCTAssertTrue(fixture.titles().contains("One"), "The second half of a double-click must not close another window")
        XCTAssertTrue(panel.live.busy.isEmpty)
        try await pause(1)
        XCTAssertTrue(panel.isShowing, "The pointer has not moved, so the preview is still there for the next window")
        XCTAssertEqual(panel.frame.minX, before.minX, "The cards stay where they were")
        XCTAssertLessThan(panel.frame.width, before.width)

        // A window that asks something first is brought forward, with the preview out of its way.
        try XCTUnwrap(panel.actions).control(.close, try XCTUnwrap(panel.windows?.first { $0.title == "Unsaved" }))
        try await until("the preview makes room for the question") { !self.panel.isShowing }
        XCTAssertTrue(fixture.titles().contains("Unsaved"))
    }

    func testLeavingRightAfterAPressStillClosesThePreview() async throws {
        try await openPreview()
        let frame = panel.frame
        let plain = try XCTUnwrap(panel.windows?.first { $0.title == "Plain" })
        move(to: NSPoint(x: frame.minX + 39, y: frame.maxY - 73))
        try XCTUnwrap(panel.actions).control(.close, plain)
        // Off its side before the cards have been read again, and stop there.
        move(to: NSPoint(x: frame.maxX + 60, y: frame.midY))
        try await until("the preview closes", limit: 1.5) { !self.panel.isShowing }
    }

    func testAnAppsQuestionDoesNotCloseALaterPreview() async throws {
        try await openPreview()
        let unsaved = try XCTUnwrap(panel.windows?.first { $0.title == "Unsaved" })
        try XCTUnwrap(panel.actions).control(.close, unsaved)
        move(to: away)
        try await until("the first preview closes", limit: 0.6) { !self.panel.isShowing }
        try await openPreview()
        try await until("the app has answered") { self.panel.live.busy.isEmpty }
        try await pause(0.3)
        XCTAssertTrue(panel.isShowing, "This preview was opened after the press")
    }
}
