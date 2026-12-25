import ApplicationServices
import Cocoa
import XCTest
@testable import DockPeek

/// A small app with real windows for the opt-in tests to work: "Plain", "Unsaved" (which
/// refuses to close, as if it had changes), native tabs "One", "Two" and "Three" and,
/// unless it is in the Dock, native tabs "Four" and "Five" and "Settings" with its own tabs.
final class FixtureApp {
    static let name = "DockPeekFixture"

    private static let source = """
    import Cocoa
    final class Reluctant: NSObject, NSWindowDelegate {
        func windowShouldClose(_ sender: NSWindow) -> Bool { false }
    }
    let app = NSApplication.shared
    app.setActivationPolicy(CommandLine.arguments.contains("--in-dock") ? .regular : .accessory)
    let reluctant = Reluctant()
    func open(_ title: String, x: CGFloat, y: CGFloat = 560, tabGroup: String? = nil) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: x, y: y, width: 420, height: 260),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
        )
        window.title = title
        window.isReleasedWhenClosed = false
        window.tabbingMode = tabGroup == nil ? .disallowed : .preferred
        // Without its own name, a second group would join the first.
        if let tabGroup { window.tabbingIdentifier = tabGroup }
        window.orderFrontRegardless()
        return window
    }
    let plain = open("Plain", x: 60)
    let unsaved = open("Unsaved", x: 500)
    unsaved.delegate = reluctant
    let tabs = ["One", "Two", "Three"].map { open($0, x: 940, tabGroup: "numbers") }
    tabs[0].addTabbedWindow(tabs[1], ordered: .above)
    tabs[1].addTabbedWindow(tabs[2], ordered: .above)
    tabs[0].makeKeyAndOrderFront(nil)
    if !CommandLine.arguments.contains("--in-dock") {
        let pair = ["Four", "Five"].map { open($0, x: 60, y: 240, tabGroup: "pair") }
        pair[0].addTabbedWindow(pair[1], ordered: .above)
        pair[0].makeKeyAndOrderFront(nil)
        let settings = open("Settings", x: 500, y: 240)
        let panes = NSTabView(frame: settings.contentView!.bounds)
        for label in ["General", "Advanced", "About"] {
            let pane = NSTabViewItem(identifier: label)
            pane.label = label
            panes.addTabViewItem(pane)
        }
        settings.contentView = panes
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 30) { exit(0) }
    app.run()
    """

    private let folder: URL
    private let process = Process()
    var pid: pid_t { process.processIdentifier }

    /// Nil unless the opt-in is set.
    static func start(inDock: Bool = false) -> FixtureApp? {
        guard ProcessInfo.processInfo.environment["DOCKPEEK_TEST_WINDOWS"] == "1" else { return nil }
        do { return try FixtureApp(inDock: inDock) } catch {
            XCTFail("Could not start the test windows: \(error)")
            return nil
        }
    }

    static func required(_ fixture: FixtureApp?) throws -> FixtureApp {
        guard ProcessInfo.processInfo.environment["DOCKPEEK_TEST_WINDOWS"] == "1" else {
            throw XCTSkip("Set DOCKPEEK_TEST_WINDOWS=1 to work real windows")
        }
        try requireUnlockedScreen()
        XCTAssertTrue(AXIsProcessTrusted(), "The test host needs existing Accessibility access")
        return try XCTUnwrap(fixture)
    }

    /// Accessibility lists no windows at all behind the lock screen.
    static func requireUnlockedScreen() throws {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        if session?["CGSSessionScreenIsLocked"] as? Bool == true { throw XCTSkip("Unlock the screen to work real windows") }
    }

    private init(inDock: Bool) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("dockpeek-fixture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("main.swift")
        try Self.source.write(to: file, atomically: true, encoding: .utf8)
        let binary = folder.appendingPathComponent(Self.name)
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", file.path, "-o", binary.path]
        try compiler.run()
        compiler.waitUntilExit()
        process.executableURL = binary
        process.arguments = inDock ? ["--in-dock"] : []
        try process.run()
    }

    func stop() {
        process.terminate()
        try? FileManager.default.removeItem(at: folder)
    }

    func titles() -> [String] { WindowService.accessibilityWindows(for: pid).map(\.title) }

    func window(_ title: String, tabs: Int = 0) async throws -> WindowInfo {
        for _ in 0..<60 {
            if let found = WindowService.accessibilityWindows(for: pid).first(where: { $0.title == title }) {
                let list = TabService.tabs(in: found.element)
                if list.count >= tabs {
                    return WindowInfo(
                        id: found.id, pid: pid, title: title, bounds: found.bounds, thumbnail: nil, appIcon: nil,
                        axElement: found.element, isMinimized: found.isMinimized, tabs: list, controls: found.controls
                    )
                }
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let open = WindowService.accessibilityWindows(for: pid).map { "\($0.title) \(TabService.tabs(in: $0.element).map(\.title))" }
        throw Missing(description: "No window \"\(title)\" with \(tabs) tabs or more among \(open)")
    }

    private struct Missing: Error, CustomStringConvertible { let description: String }
}
