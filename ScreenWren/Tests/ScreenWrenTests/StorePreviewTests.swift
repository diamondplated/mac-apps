import AppKit
import PaperKit
import XCTest
@testable import ScreenWren

/// Pictures of the app's real windows for its store listing.
///
/// With SCREENWREN_STORE_PREVIEWS=/dir the test builds each window over a made-up capture,
/// draws its content view offscreen, and writes two files per window: `name-view.png` is
/// the window's content as drawn, and `N-name.jpg` is that picture set on a 2880 x 1800
/// store screenshot with a line of text above it. Nothing is captured from the screen, so it
/// needs no Screen Recording grant. Without the variable the test builds nothing.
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

    /// The window's content view drawn offscreen, over the window's own background.
    @MainActor
    private func contentImage(of window: NSWindow) throws -> CGImage {
        let root = try XCTUnwrap(window.contentView)
        root.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
        root.cacheDisplay(in: root.bounds, to: bitmap)
        // Snapshots leave out the window's own background; paint it under the content.
        let composed = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: bitmap.pixelsWide, pixelsHigh: bitmap.pixelsHigh,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        composed.size = bitmap.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: composed)
        root.effectiveAppearance.performAsCurrentDrawingAppearance {
            (window.backgroundColor ?? .windowBackgroundColor).setFill()
            NSRect(origin: .zero, size: bitmap.size).fill()
        }
        bitmap.draw(in: NSRect(origin: .zero, size: bitmap.size), from: .zero, operation: .sourceOver,
                    fraction: 1, respectFlipped: false, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(composed.cgImage)
    }

    /// A 2880 x 1800 store screenshot: the picture on a plain backdrop under two lines of text.
    @MainActor
    private func storeScreenshot(of picture: CGImage, title: String, detail: String) throws -> CGImage {
        let width = 2880
        let height = 1800
        return try renderCGImage(width: width, height: height) { context in
            let colours = [
                CGColor(red: 0.95, green: 0.96, blue: 0.99, alpha: 1),
                CGColor(red: 0.80, green: 0.85, blue: 0.93, alpha: 1),
            ] as CFArray
            if let gradient = CGGradient(
                colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colours, locations: [0, 1]) {
                context.drawLinearGradient(
                    gradient, start: CGPoint(x: 0, y: height), end: CGPoint(x: 0, y: 0), options: [])
            }

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            let centred = NSMutableParagraphStyle()
            centred.alignment = .center
            (title as NSString).draw(in: CGRect(x: 140, y: 1586, width: 2600, height: 120), withAttributes: [
                .font: NSFont.systemFont(ofSize: 84, weight: .bold),
                .foregroundColor: NSColor(srgbRed: 0.09, green: 0.11, blue: 0.15, alpha: 1),
                .paragraphStyle: centred,
            ])
            (detail as NSString).draw(in: CGRect(x: 240, y: 1506, width: 2400, height: 64), withAttributes: [
                .font: NSFont.systemFont(ofSize: 42, weight: .regular),
                .foregroundColor: NSColor(srgbRed: 0.30, green: 0.34, blue: 0.42, alpha: 1),
                .paragraphStyle: centred,
            ])
            NSGraphicsContext.restoreGraphicsState()

            let area = CGRect(x: 200, y: 90, width: 2480, height: 1360)
            let scale = min(area.width / CGFloat(picture.width), area.height / CGFloat(picture.height), 1.5)
            let size = CGSize(width: CGFloat(picture.width) * scale, height: CGFloat(picture.height) * scale)
            let frame = CGRect(
                x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height
            ).integral
            let shape = CGPath(roundedRect: frame, cornerWidth: 28, cornerHeight: 28, transform: nil)
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -30), blur: 90, color: CGColor(gray: 0, alpha: 0.32))
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.addPath(shape)
            context.fillPath()
            context.restoreGState()
            context.saveGState()
            context.addPath(shape)
            context.clip()
            context.interpolationQuality = .high
            context.draw(picture, in: frame)
            context.restoreGState()
        }
    }

    @MainActor
    private func write(
        _ window: NSWindow, as name: String, number: Int, title: String, detail: String, to folder: URL
    ) throws {
        let picture = try contentImage(of: window)
        try pngData(for: picture).write(to: folder.appendingPathComponent(name + "-view.png"))
        let screenshot = try storeScreenshot(of: picture, title: title, detail: detail)
        // App Store Connect refuses a screenshot with an alpha channel, so these are JPEGs.
        let jpeg = try XCTUnwrap(NSBitmapImageRep(cgImage: screenshot).representation(
            using: .jpeg, properties: [.compressionFactor: 0.95]))
        try jpeg.write(to: folder.appendingPathComponent("\(number)-\(name).jpg"))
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
        // The deploy key's value, covered the way Redact covers it. Redact measures from the top.
        let keyBaseline = Self.baseline(ofRow: 1)
        let redacted = try redactedCGImage(plain, in: CGRect(
            x: 850, y: CGFloat(Self.captureHeight) - (keyBaseline + 36), width: 350, height: 44))

        // 1. The editor after Redact and three numbered steps. The offscreen drawing leaves out
        // PaperKit's live markup, so the steps are flattened into the capture by the editor's own
        // renderer, the one Copy uses, and the result is shown in a second editor.
        let marked: CGImage
        do {
            let (controller, editor, canvas) = try await shownEditor(redacted)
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
            try await Task.sleep(for: .milliseconds(300))
            marked = try await editor.renderEditedImage()
        }
        try pngData(for: marked).write(to: folder.appendingPathComponent("capture.png"))
        do {
            let (controller, _, _) = try await shownEditor(marked)
            defer { controller.close() }
            try await Task.sleep(for: .milliseconds(600))
            try write(
                try XCTUnwrap(controller.window), as: "editor", number: 1,
                title: "Mark it up. Redact what shouldn't be shared.",
                detail: "Numbered steps, arrows, text and solid redaction in a native editor.", to: folder)
        }

        // 2. Suggested redactions, and 3. export.
        let review = RedactionReviewWindow(image: plain, actionTitle: "Approve & Copy", onApply: { _, _ in })
        let export = ImageExportWindow(image: marked, sourceScale: 2)
        defer { review.close(); export.close() }
        for controller in [review as NSWindowController, export] {
            controller.window?.center()
            controller.window?.orderFrontRegardless()
        }
        // Long enough for the review's text recognition to finish.
        try await Task.sleep(for: .milliseconds(3_000))
        try write(
            try XCTUnwrap(review.window), as: "redaction-review", number: 2,
            title: "Suggested redactions before you copy",
            detail: "Emails and phone numbers are found on your Mac. You approve every mask.", to: folder)
        try write(
            try XCTUnwrap(export.window), as: "export", number: 3,
            title: "Export at the size and format you need",
            detail: "PNG or JPEG, with the file size shown before you save.", to: folder)

        // 4. Permissions & Shortcuts, as it reads once Screen Recording is allowed.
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
            try write(
                window, as: "permissions", number: 4,
                title: "One permission. Shortcuts that are yours.",
                detail: "Screen Recording is the only access ScreenWren asks for. It never records audio.", to: folder)
        }
    }
}
