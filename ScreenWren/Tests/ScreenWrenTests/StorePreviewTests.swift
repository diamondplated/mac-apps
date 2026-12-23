import AppKit
import PaperKit
import VisionKit
import XCTest
@testable import ScreenWren

private typealias WindowImageFunction = @convention(c) (CGRect, UInt32, CGWindowID, UInt32) -> CGImage?

/// Pictures of the app's real windows for its store listing and README.
///
/// With SCREENWREN_STORE_PREVIEWS=/dir the test shows each window on screen over a made-up
/// capture and writes two PNGs per window: `name.png` is the window as the window server
/// draws it, and `name-view.png` is its content view drawn offscreen, for when the first
/// cannot be had. Without the variable the test builds nothing and writes nothing.
final class StorePreviewTests: XCTestCase {
    private static let captureWidth = 1440
    private static let captureHeight = 900
    private static let rows: [(task: String, value: String)] = [
        ("Freeze the release branch", "Done"),
        ("Rotate the deploy key", "sk_live_4f9a2c7e81d0"),
        ("Email the beta group", "alex@example.com"),
        ("Publish the release notes", "Draft"),
        ("Turn on the feature flag", "Friday 9:00"),
    ]

    /// Baseline of a row's text, measured up from the bottom of the capture.
    private static func baseline(ofRow index: Int) -> CGFloat { 610 - CGFloat(index) * 96 }

    /// A made-up capture: a checklist card with one value worth redacting.
    @MainActor
    private func checklistCapture() throws -> CGImage {
        try renderCGImage(width: Self.captureWidth, height: Self.captureHeight) { context in
            context.setFillColor(CGColor(red: 0.93, green: 0.94, blue: 0.96, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: Self.captureWidth, height: Self.captureHeight))
            let card = CGRect(x: 120, y: 70, width: 1200, height: 760)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.addPath(CGPath(roundedRect: card, cornerWidth: 28, cornerHeight: 28, transform: nil))
            context.fillPath()

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            let ink = NSColor(srgbRed: 0.11, green: 0.12, blue: 0.14, alpha: 1)
            let quiet = NSColor(srgbRed: 0.42, green: 0.45, blue: 0.5, alpha: 1)
            ("Q3 launch checklist" as NSString).draw(at: CGPoint(x: 190, y: 728), withAttributes: [
                .font: NSFont.systemFont(ofSize: 46, weight: .bold), .foregroundColor: ink,
            ])
            ("Shared with the release team" as NSString).draw(at: CGPoint(x: 192, y: 688), withAttributes: [
                .font: NSFont.systemFont(ofSize: 24, weight: .regular), .foregroundColor: quiet,
            ])
            for (index, row) in Self.rows.enumerated() {
                let baseline = Self.baseline(ofRow: index)
                (row.task as NSString).draw(at: CGPoint(x: 250, y: baseline), withAttributes: [
                    .font: NSFont.systemFont(ofSize: 30, weight: .medium), .foregroundColor: ink,
                ])
                (row.value as NSString).draw(at: CGPoint(x: 860, y: baseline), withAttributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 26, weight: .regular), .foregroundColor: quiet,
                ])
            }
            NSGraphicsContext.restoreGraphicsState()

            for index in Self.rows.indices {
                let baseline = Self.baseline(ofRow: index)
                context.setStrokeColor(CGColor(red: 0.8, green: 0.82, blue: 0.86, alpha: 1))
                context.setLineWidth(3)
                context.strokeEllipse(in: CGRect(x: 192, y: baseline + 2, width: 34, height: 34))
                context.setFillColor(CGColor(red: 0.9, green: 0.91, blue: 0.93, alpha: 1))
                context.fill(CGRect(x: 190, y: baseline - 30, width: 1060, height: 2))
            }
            context.setFillColor(CGColor(red: 0.04, green: 0.48, blue: 1, alpha: 1))
            context.addPath(CGPath(
                roundedRect: CGRect(x: 1050, y: 110, width: 200, height: 64), cornerWidth: 18, cornerHeight: 18,
                transform: nil))
            context.fillPath()
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            ("Ship it" as NSString).draw(at: CGPoint(x: 1104, y: 126), withAttributes: [
                .font: NSFont.systemFont(ofSize: 28, weight: .semibold), .foregroundColor: NSColor.white,
            ])
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    @MainActor
    private func everyView(under root: NSView) -> [NSView] {
        var queue = [root]
        var found: [NSView] = []
        while let view = queue.popLast() {
            found.append(view)
            queue.append(contentsOf: view.subviews)
        }
        return found
    }

    /// The window as the window server draws it, title bar included and shadow left out.
    /// A process may always read its own windows, so this needs no Screen Recording grant.
    @MainActor
    private func windowServerImage(of window: NSWindow) -> CGImage? {
        guard window.windowNumber > 0,
              let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
              let symbol = dlsym(handle, "CGWindowListCreateImage") else { return nil }
        let function = unsafeBitCast(symbol, to: WindowImageFunction.self)
        // 8 lists only this window. 1 | 8 keeps its own bounds, without the shadow, at full resolution.
        return function(CGRect.null, 8, CGWindowID(window.windowNumber), 1 | 8)
    }

    @MainActor
    private func write(_ window: NSWindow, named name: String, to folder: URL) throws {
        window.displayIfNeeded()
        if let image = windowServerImage(of: window), image.width > 1, image.height > 1 {
            try pngData(for: image).write(to: folder.appendingPathComponent(name + ".png"))
        }
        let root = try XCTUnwrap(window.contentView)
        root.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
        root.cacheDisplay(in: root.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
            to: folder.appendingPathComponent(name + "-view.png"))
    }

    @MainActor
    private func shownEditor(_ image: CGImage) async throws -> (EditorWindowController, EditorViewController, PaperMarkupViewController) {
        let controller = EditorWindowController(image: image, copied: true) { _ in }
        let editor = try XCTUnwrap(controller.contentViewController as? EditorViewController)
        controller.window?.setContentSize(NSSize(width: 1200, height: 800))
        controller.window?.center()
        controller.showWindow(nil)
        let canvas = try XCTUnwrap(editor.children.compactMap { $0 as? PaperMarkupViewController }.first)
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let deadline = Date().addingTimeInterval(5)
        while !canvas.contentVisibleFrame.contains(bounds), Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        return (controller, editor, canvas)
    }

    @MainActor
    func testWritesStorePreviewsWhenAsked() async throws {
        guard let directory = ProcessInfo.processInfo.environment["SCREENWREN_STORE_PREVIEWS"] else { return }
        _ = NSApplication.shared
        let folder = URL(fileURLWithPath: directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let previousAppearance = NSApp.appearance
        defer { NSApp.appearance = previousAppearance }
        NSApp.appearance = NSAppearance(named: .aqua)

        let plain = try checklistCapture()
        try pngData(for: plain).write(to: folder.appendingPathComponent("capture.png"))
        // The deploy key's value, covered the way Redact covers it. Redact measures from the top.
        let keyBaseline = Self.baseline(ofRow: 1)
        let redacted = try redactedCGImage(plain, in: CGRect(
            x: 850, y: CGFloat(Self.captureHeight) - (keyBaseline + 36), width: 350, height: 44))

        // 1. The editor with three numbered steps and a redaction.
        do {
            let (controller, _, canvas) = try await shownEditor(redacted)
            defer { controller.close() }
            var markup = try XCTUnwrap(canvas.markup)
            for (index, marker) in ["❶", "❷", "❸"].enumerated() {
                let side: CGFloat = 72
                // Markup measures from the top of the capture.
                let centre = CGFloat(Self.captureHeight) - (Self.baseline(ofRow: index) + 18)
                let text = NSAttributedString(string: marker, attributes: [
                    .font: NSFont.systemFont(ofSize: side * 0.72, weight: .bold),
                    .foregroundColor: NSColor.systemRed,
                ])
                markup.insertNewTextbox(
                    attributedText: text, frame: CGRect(x: 100, y: centre - side / 2, width: side, height: side))
            }
            canvas.markup = markup
            try await Task.sleep(for: .milliseconds(1_200))
            try write(try XCTUnwrap(controller.window), named: "editor-steps", to: folder)
        }

        // 2. Inspect, with one line of the capture's text selected.
        do {
            let (controller, editor, _) = try await shownEditor(plain)
            defer { controller.close() }
            let inspect = try XCTUnwrap(everyView(under: editor.view).compactMap { $0 as? NSButton }
                .first { $0.toolTip?.hasPrefix("Inspect") == true })
            inspect.performClick(nil)
            let window = try XCTUnwrap(controller.window)
            let root = try XCTUnwrap(window.contentView)
            let deadline = Date().addingTimeInterval(12)
            var overlay: ImageAnalysisOverlayView?
            while Date() < deadline {
                overlay = everyView(under: root).compactMap { $0 as? ImageAnalysisOverlayView }.first
                if overlay?.analysis != nil { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            if let overlay, overlay.analysis != nil {
                let text = overlay.text
                if let range = text.range(of: "Rotate the deploy key") {
                    overlay.selectedRanges = [range]
                } else {
                    overlay.selectableItemsHighlighted = true
                }
            }
            try await Task.sleep(for: .milliseconds(1_200))
            try write(window, named: "editor-inspect", to: folder)
        }

        // 3. Permissions & Shortcuts, as it reads once Screen Recording is allowed.
        do {
            let suite = "ScreenWrenTests.StorePreview.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let manager = ShortcutManager(store: ShortcutStore(defaults: defaults), actions: [:])
            let readiness = ReadinessWindowController(
                shortcutManager: manager, launchAtLogin: LaunchAtLoginController(),
                accessCheck: { true }, accessRequest: { true }, settingsOpener: { false })
            defer { readiness.close() }
            let window = try XCTUnwrap(readiness.window)
            window.center()
            window.orderFrontRegardless()
            try await Task.sleep(for: .milliseconds(600))
            try write(window, named: "permissions", to: folder)
        }

        // 4. Suggested redactions, and 5. export.
        let review = RedactionReviewWindow(image: plain, actionTitle: "Approve & Copy", onApply: { _, _ in })
        let export = ImageExportWindow(image: redacted, sourceScale: 2)
        defer { review.close(); export.close() }
        for controller in [review as NSWindowController, export] {
            controller.window?.center()
            controller.window?.orderFrontRegardless()
        }
        // Long enough for the review's text recognition to finish.
        try await Task.sleep(for: .milliseconds(3_000))
        try write(try XCTUnwrap(review.window), named: "redaction-review", to: folder)
        try write(try XCTUnwrap(export.window), named: "export", to: folder)
    }
}
