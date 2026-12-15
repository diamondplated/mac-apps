import AppKit
import XCTest
@testable import ScreenWren

final class CaptureSettingsWindowTests: XCTestCase {
    /// A window over throwaway defaults, with counters for change notices and refusals.
    @MainActor
    private func withWindow(
        prepare: (WorkflowPreferences) -> Void = { _ in },
        _ body: (CaptureSettingsWindowController, WorkflowPreferences, () -> (notices: Int, beeps: Int)) throws -> Void
    ) throws {
        _ = NSApplication.shared
        let name = "ScreenWrenTests.CaptureSettings.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        prepare(WorkflowPreferences(defaults: defaults))
        var notices = 0
        var beeps = 0
        let bridge = MacToolsSettingsBridge(
            defaults: defaults,
            loginState: { (false, "Off") },
            setLoginEnabled: { _ in XCTFail("Capture settings must never change launch at login") },
            notify: { shortcutsChanged in
                XCTAssertFalse(shortcutsChanged, "Capture settings must never touch shortcuts")
                notices += 1
            },
            permissionState: { ["screenRecording": false] })
        let controller = CaptureSettingsWindowController(bridge: bridge, beep: { beeps += 1 })
        try body(controller, WorkflowPreferences(defaults: defaults), { (notices, beeps) })
    }

    @MainActor
    private func views(in controller: CaptureSettingsWindowController) throws -> [NSView] {
        let root = try XCTUnwrap(controller.window?.contentViewController?.view)
        root.layoutSubtreeIfNeeded()
        var queue = [root]
        var found: [NSView] = []
        while let view = queue.popLast() {
            found.append(view)
            queue.append(contentsOf: view.subviews)
        }
        return found
    }

    @MainActor
    private func button(_ title: String, in controller: CaptureSettingsWindowController) throws -> NSButton {
        try XCTUnwrap(try views(in: controller).compactMap { $0 as? NSButton }.first { $0.title == title }, title)
    }

    @MainActor
    private func popUp(_ label: String, in controller: CaptureSettingsWindowController) throws -> NSPopUpButton {
        try XCTUnwrap(
            try views(in: controller).compactMap { $0 as? NSPopUpButton }.first { $0.accessibilityLabel() == label }, label)
    }

    @MainActor
    private func field(_ placeholder: String, in controller: CaptureSettingsWindowController) throws -> NSTextField {
        try XCTUnwrap(
            try views(in: controller).compactMap { $0 as? NSTextField }.first { $0.placeholderString == placeholder },
            placeholder)
    }

    func testSandboxIsReadFromTheContainerVariableTheSystemSets() {
        XCTAssertTrue(AppSandbox.isActive(environment: ["APP_SANDBOX_CONTAINER_ID": "io.github.diamondplated.ScreenWren"]))
        XCTAssertFalse(AppSandbox.isActive(environment: [:]))
        XCTAssertFalse(AppSandbox.isActive(environment: ["HOME": "/Users/someone", "APP_SANDBOX": "1"]))
    }

    @MainActor func testStoreEditionHasItsOwnIdentifierAndEveryOtherHostIsTheDirectBuild() {
        XCTAssertEqual(AppIdentity.bundleIdentifier(of: "dev.blumhardt.screenwren"), "dev.blumhardt.screenwren")
        XCTAssertEqual(AppIdentity.loginItemIdentifier(of: "dev.blumhardt.screenwren"), "dev.blumhardt.screenwren.LoginItem")
        for host in ["io.github.diamondplated.ScreenWren", "com.apple.dt.xctest.tool", "dev.blumhardt.screenwren.LoginItem", nil] {
            XCTAssertEqual(AppIdentity.bundleIdentifier(of: host), "io.github.diamondplated.ScreenWren")
            XCTAssertEqual(AppIdentity.loginItemIdentifier(of: host), "io.github.diamondplated.ScreenWren.LoginItem")
        }
        // The Mac Tools bridge belongs to the direct build alone.
        XCTAssertEqual(MacToolsSettingsBridge.bundleIdentifier, AppIdentity.directBundleIdentifier)
    }

    @MainActor func testWindowShowsWhatIsSavedAndLaysOutWithoutClipping() throws {
        try withWindow(prepare: { saved in
            saved.destination = .pin
            saved.showsThumbnail = true
            saved.fixedSize = CGSize(width: 800, height: 600)
            saved.aspectRatio = 2.39
            saved.presets = [SelectionPreset(name: "Card", width: 800, height: 600)]
        }) { controller, _, _ in
            let window = try XCTUnwrap(controller.window)
            let root = try XCTUnwrap(window.contentViewController?.view)
            let all = try views(in: controller)
            XCTAssertEqual(window.title, "ScreenWren Settings")
            XCTAssertEqual(root.bounds.width, CaptureSettingsWindowController.contentWidth, accuracy: 1)
            XCTAssertEqual(all.filter { $0 is SemanticLayerView }.count, 2)

            XCTAssertEqual(try popUp("After capturing", in: controller).titleOfSelectedItem, CaptureDestination.pin.title)
            XCTAssertEqual(try button("Show a thumbnail with quick actions", in: controller).state, .on)
            XCTAssertEqual(try button("Adjust the selection before capturing", in: controller).state, .off)
            XCTAssertEqual(try field("Width", in: controller).stringValue, "800")
            XCTAssertEqual(try field("Height", in: controller).stringValue, "600")
            XCTAssertTrue(try button("Clear", in: controller).isEnabled)
            // A ratio that is not one of the named ones is still shown, never silently replaced.
            XCTAssertEqual(try popUp("Aspect ratio", in: controller).titleOfSelectedItem, "Custom (2.390)")
            let saved = try popUp("Saved sizes", in: controller).itemTitles
            XCTAssertEqual(saved.first, "Saved Sizes")
            XCTAssertTrue(saved.contains("Card (800 × 600)"), "\(saved)")
            XCTAssertTrue(saved.contains("Save This Size…"), "\(saved)")

            let text = all.compactMap { ($0 as? NSTextField)?.stringValue }.joined(separator: "\n")
            for expected in ["After Capturing", "Selection Size", "Fixed size", "Aspect ratio",
                             "A fixed size wins over the aspect ratio.", readinessMenuTitle] {
                XCTAssertTrue(text.contains(expected), expected)
            }
            for control in all where control is NSControl && !control.isHidden {
                XCTAssertTrue(
                    root.bounds.insetBy(dx: -1, dy: -1).contains(control.convert(control.bounds, to: root)),
                    "\(control) is clipped")
            }
            for title in ["Set", "Clear"] {
                let control = try button(title, in: controller)
                XCTAssertGreaterThanOrEqual(control.bounds.width + 1, control.intrinsicContentSize.width, "\(title) is truncated")
            }
        }
    }

    @MainActor func testControlsWriteThroughTheBridge() throws {
        try withWindow { controller, saved, counts in
            try button("Show a thumbnail with quick actions", in: controller).performClick(nil)
            XCTAssertTrue(saved.showsThumbnail)
            try button("Adjust the selection before capturing", in: controller).performClick(nil)
            XCTAssertTrue(saved.adjustBeforeCapture)

            let destination = try popUp("After capturing", in: controller)
            let review = try XCTUnwrap(CaptureDestination.allCases.firstIndex(of: .review))
            destination.selectItem(at: review)
            XCTAssertTrue(destination.sendAction(destination.action, to: destination.target))
            XCTAssertEqual(saved.destination, .review)

            let ratio = try popUp("Aspect ratio", in: controller)
            ratio.selectItem(withTitle: "16:9")
            XCTAssertTrue(ratio.sendAction(ratio.action, to: ratio.target))
            XCTAssertEqual(Double(try XCTUnwrap(saved.aspectRatio)), 16.0 / 9, accuracy: 0.0001)
            ratio.selectItem(withTitle: "Free")
            XCTAssertTrue(ratio.sendAction(ratio.action, to: ratio.target))
            XCTAssertNil(saved.aspectRatio)

            try field("Width", in: controller).stringValue = "1280"
            try field("Height", in: controller).stringValue = "720"
            try button("Set", in: controller).performClick(nil)
            XCTAssertEqual(saved.fixedSize, CGSize(width: 1280, height: 720))
            XCTAssertTrue(try button("Clear", in: controller).isEnabled)
            try button("Clear", in: controller).performClick(nil)
            XCTAssertNil(saved.fixedSize)
            XCTAssertFalse(try button("Clear", in: controller).isEnabled)
            XCTAssertEqual(try field("Width", in: controller).stringValue, "")

            XCTAssertEqual(counts().notices, 7)
            XCTAssertEqual(counts().beeps, 0)
            XCTAssertEqual(controller.message, "")
        }
    }

    @MainActor func testRefusedChangesWriteNothingAndSayWhy() throws {
        try withWindow(prepare: { $0.fixedSize = CGSize(width: 800, height: 600) }) { controller, saved, counts in
            // A size outside the range never reaches the bridge.
            try field("Width", in: controller).stringValue = "3"
            try button("Set", in: controller).performClick(nil)
            XCTAssertEqual(controller.message, CaptureSettingsWindowController.sizeHint)
            XCTAssertEqual(saved.fixedSize, CGSize(width: 800, height: 600))
            XCTAssertEqual(counts().notices, 0)
            XCTAssertEqual(counts().beeps, 1)

            // A patch the bridge refuses leaves every preference alone and restores the controls.
            XCTAssertFalse(controller.apply(["captureDestination": "pin", "aspectRatio": 1000]))
            XCTAssertEqual(saved.destination, .clipboard)
            XCTAssertNil(saved.aspectRatio)
            XCTAssertFalse(controller.message.isEmpty)
            XCTAssertEqual(try field("Width", in: controller).stringValue, "800")
            XCTAssertEqual(counts().notices, 0)
            XCTAssertEqual(counts().beeps, 2)

            // The next accepted change clears the message.
            XCTAssertTrue(controller.apply(["captureDestination": "pin"]))
            XCTAssertEqual(saved.destination, .pin)
            XCTAssertEqual(controller.message, "")
            XCTAssertEqual(counts().notices, 1)
        }
    }

    @MainActor func testSavedSizesReplaceByNameStopAtTwentyAndRemove() throws {
        try withWindow { controller, saved, counts in
            XCTAssertTrue(controller.savePreset(named: "  Card  ", width: 800, height: 600))
            XCTAssertEqual(saved.presets, [SelectionPreset(name: "Card", width: 800, height: 600)])
            XCTAssertTrue(controller.savePreset(named: "card", width: 400, height: 300))
            XCTAssertEqual(saved.presets, [SelectionPreset(name: "card", width: 400, height: 300)])
            XCTAssertTrue(controller.savePreset(named: "Banner", width: 1200, height: 300))
            XCTAssertEqual(saved.presets.map(\.name), ["Banner", "card"])

            XCTAssertFalse(controller.savePreset(named: "   ", width: 800, height: 600))
            XCTAssertFalse(controller.savePreset(named: String(repeating: "n", count: 61), width: 800, height: 600))
            XCTAssertFalse(controller.savePreset(named: "Tiny", width: 2, height: 600))
            XCTAssertEqual(saved.presets.count, 2)
            XCTAssertEqual(counts().beeps, 3)

            for index in 3...20 {
                XCTAssertTrue(controller.savePreset(named: "Size \(index)", width: 100 + index, height: 100))
            }
            XCTAssertEqual(saved.presets.count, 20)
            XCTAssertFalse(controller.savePreset(named: "One too many", width: 800, height: 600))
            XCTAssertEqual(saved.presets.count, 20)
            // Replacing an existing name is still allowed when the list is full.
            XCTAssertTrue(controller.savePreset(named: "Banner", width: 1500, height: 500))
            XCTAssertEqual(saved.presets.first, SelectionPreset(name: "Banner", width: 1500, height: 500))
            XCTAssertEqual(saved.presets.count, 20)

            XCTAssertTrue(controller.removePreset(named: "Banner"))
            XCTAssertFalse(saved.presets.contains { $0.name == "Banner" })
            XCTAssertEqual(saved.presets.count, 19)
            let titles = try popUp("Saved sizes", in: controller).itemTitles
            XCTAssertTrue(titles.contains("card (400 × 300)"), "\(titles)")
            XCTAssertFalse(titles.contains { $0.hasPrefix("Banner") }, "\(titles)")
            XCTAssertTrue(titles.contains("Remove"), "\(titles)")
        }
    }
}
