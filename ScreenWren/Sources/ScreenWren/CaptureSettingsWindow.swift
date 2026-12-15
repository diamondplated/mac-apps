import AppKit

struct AspectRatioChoice: Equatable {
    let title: String
    let value: Double
}

/// ScreenWren's own capture settings, shown by sandboxed copies, which cannot use the
/// Mac Tools page. Every change goes through the settings bridge, so the whole patch is
/// validated before anything is written, exactly as a change made in Mac Tools is.
/// Shortcuts and launch at login stay in Permissions & Shortcuts.
@MainActor
final class CaptureSettingsWindowController: NSWindowController {
    static let contentWidth: CGFloat = 500
    static let aspectRatios = [
        AspectRatioChoice(title: "Free", value: 0),
        AspectRatioChoice(title: "Square", value: 1),
        AspectRatioChoice(title: "16:9", value: 16.0 / 9),
        AspectRatioChoice(title: "4:3", value: 4.0 / 3),
        AspectRatioChoice(title: "3:2", value: 1.5),
    ]
    static let sizeHint = "Enter a width and height from 4 to 16,000 pixels."

    private let bridge: MacToolsSettingsBridge
    private let beep: () -> Void
    private let destinationPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let thumbnailCheckbox = NSButton(
        checkboxWithTitle: "Show a thumbnail with quick actions", target: nil, action: nil)
    private let adjustCheckbox = NSButton(
        checkboxWithTitle: "Adjust the selection before capturing", target: nil, action: nil)
    private let widthField = NSTextField(string: "")
    private let heightField = NSTextField(string: "")
    private let clearSizeButton = NSButton(title: "Clear", target: nil, action: nil)
    private let ratioPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let savedSizesPopUp = NSPopUpButton(frame: .zero, pullsDown: true)
    private let messageLabel = NSTextField(labelWithString: "")
    private var ratioChoices = CaptureSettingsWindowController.aspectRatios

    init(bridge: MacToolsSettingsBridge, beep: @escaping () -> Void = { NSSound.beep() }) {
        self.bridge = bridge
        self.beep = beep
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: Self.contentWidth, height: 320),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "ScreenWren Settings"
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        super.init(window: window)
        let controller = makeContentController()
        window.contentViewController = controller
        refresh()
        controller.view.layoutSubtreeIfNeeded()
        window.setContentSize(NSSize(width: Self.contentWidth, height: controller.view.fittingSize.height))
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show() {
        refresh()
        showWindow(nil)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// The message under the cards: empty, or why the last change was refused.
    var message: String { messageLabel.stringValue }

    // MARK: Reading

    private var preferences: WorkflowPreferences { WorkflowPreferences(defaults: bridge.defaults) }

    /// Shows what is saved. Called after every change, accepted or not.
    func refresh() {
        let saved = preferences
        destinationPopUp.selectItem(at: CaptureDestination.allCases.firstIndex(of: saved.destination) ?? 0)
        thumbnailCheckbox.state = saved.showsThumbnail ? .on : .off
        adjustCheckbox.state = saved.adjustBeforeCapture ? .on : .off
        let size = saved.fixedSize
        widthField.stringValue = size.map { String(Int($0.width)) } ?? ""
        heightField.stringValue = size.map { String(Int($0.height)) } ?? ""
        clearSizeButton.isEnabled = size != nil
        rebuildRatioItems(current: saved.aspectRatio.map { Double($0) } ?? 0)
        rebuildSavedSizes(saved.presets)
    }

    private func rebuildRatioItems(current: Double) {
        var choices = Self.aspectRatios
        if !choices.contains(where: { abs($0.value - current) < 0.0005 }) {
            choices.append(AspectRatioChoice(title: String(format: "Custom (%.3f)", current), value: current))
        }
        ratioChoices = choices
        ratioPopUp.removeAllItems()
        ratioPopUp.addItems(withTitles: choices.map { $0.title })
        ratioPopUp.selectItem(at: choices.firstIndex(where: { abs($0.value - current) < 0.0005 }) ?? 0)
    }

    /// A pull-down: its first item is the button's title, the rest are the saved sizes,
    /// then saving the entered size and removing a saved one.
    private func rebuildSavedSizes(_ presets: [SelectionPreset]) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(NSMenuItem(title: "Saved Sizes", action: nil, keyEquivalent: ""))
        for preset in presets {
            let item = NSMenuItem(
                title: "\(preset.name) (\(preset.width) × \(preset.height))",
                action: #selector(usePreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = preset.name
            menu.addItem(item)
        }
        if !presets.isEmpty { menu.addItem(.separator()) }
        let save = NSMenuItem(title: "Save This Size…", action: #selector(promptToSavePreset), keyEquivalent: "")
        save.target = self
        menu.addItem(save)
        if !presets.isEmpty {
            let remove = NSMenuItem(title: "Remove", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            submenu.autoenablesItems = false
            for preset in presets {
                let item = NSMenuItem(title: preset.name, action: #selector(removePreset(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = preset.name
                submenu.addItem(item)
            }
            remove.submenu = submenu
            menu.addItem(remove)
        }
        savedSizesPopUp.menu = menu
    }

    // MARK: Writing

    /// Sends one patch through the bridge. A refused patch writes nothing and says why.
    @discardableResult
    func apply(_ patch: [String: Any]) -> Bool {
        do {
            _ = try bridge.write(JSONSerialization.data(withJSONObject: patch))
            messageLabel.stringValue = ""
            messageLabel.toolTip = nil
            refresh()
            return true
        } catch {
            refresh()
            fail(error.localizedDescription)
            return false
        }
    }

    /// Saves a named size at the front of the list, replacing one of the same name.
    @discardableResult
    func savePreset(named rawName: String, width: Int, height: Int) -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60 else {
            fail("Give the size a name of at most 60 characters.")
            return false
        }
        let others = preferences.presets.filter { !Self.sameName($0.name, name) }
        guard others.count < 20 else {
            fail("You can save up to 20 sizes. Remove one first.")
            return false
        }
        return apply(["presets": Self.objects(for: [SelectionPreset(name: name, width: width, height: height)] + others)])
    }

    @discardableResult
    func removePreset(named name: String) -> Bool {
        apply(["presets": Self.objects(for: preferences.presets.filter { $0.name != name })])
    }

    /// The bridge compares names trimmed and without case, so this does too.
    private static func sameName(_ first: String, _ second: String) -> Bool {
        first.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            == second.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func objects(for presets: [SelectionPreset]) -> [[String: Any]] {
        presets.map { ["name": $0.name, "width": $0.width, "height": $0.height] as [String: Any] }
    }

    private func enteredSize() -> (width: Int, height: Int)? {
        guard let width = Int(widthField.stringValue.trimmingCharacters(in: .whitespaces)),
              let height = Int(heightField.stringValue.trimmingCharacters(in: .whitespaces)),
              (4...16_000).contains(width), (4...16_000).contains(height) else { return nil }
        return (width, height)
    }

    private func fail(_ message: String) {
        beep()
        messageLabel.stringValue = message
        messageLabel.toolTip = message
    }

    // MARK: Actions

    @objc private func destinationChanged() {
        let index = destinationPopUp.indexOfSelectedItem
        guard CaptureDestination.allCases.indices.contains(index) else { return }
        apply(["captureDestination": CaptureDestination.allCases[index].rawValue])
    }

    @objc private func thumbnailChanged() {
        apply(["showsThumbnail": thumbnailCheckbox.state == .on])
    }

    @objc private func adjustChanged() {
        apply(["adjustBeforeCapture": adjustCheckbox.state == .on])
    }

    @objc private func setSize() {
        guard let size = enteredSize() else {
            fail(Self.sizeHint)
            return
        }
        apply(["selectionWidth": size.width, "selectionHeight": size.height])
    }

    @objc private func clearSize() {
        apply(["selectionWidth": 0, "selectionHeight": 0])
    }

    @objc private func ratioChanged() {
        let index = ratioPopUp.indexOfSelectedItem
        guard ratioChoices.indices.contains(index) else { return }
        apply(["aspectRatio": ratioChoices[index].value])
    }

    @objc private func usePreset(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String,
              let preset = preferences.presets.first(where: { $0.name == name }) else { return }
        apply(["selectionWidth": preset.width, "selectionHeight": preset.height])
    }

    @objc private func removePreset(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        removePreset(named: name)
    }

    @objc private func promptToSavePreset() {
        guard let size = enteredSize() else {
            fail(Self.sizeHint)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Save \(size.width) × \(size.height) as"
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: "")
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        field.placeholderString = "Name"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        savePreset(named: field.stringValue, width: size.width, height: size.height)
    }

    // MARK: Layout

    private func makeContentController() -> NSViewController {
        let controller = NSViewController()
        let content = NSView()
        controller.view = content

        destinationPopUp.addItems(withTitles: CaptureDestination.allCases.map { $0.title })
        destinationPopUp.target = self
        destinationPopUp.action = #selector(destinationChanged)
        destinationPopUp.setAccessibilityLabel("After capturing")
        thumbnailCheckbox.target = self
        thumbnailCheckbox.action = #selector(thumbnailChanged)
        adjustCheckbox.target = self
        adjustCheckbox.action = #selector(adjustChanged)
        let captureCard = card(
            header: label("After Capturing", style: .headline),
            accessory: destinationPopUp,
            body: [thumbnailCheckbox, adjustCheckbox])

        for (field, name) in [(widthField, "Width"), (heightField, "Height")] {
            field.placeholderString = name
            field.alignment = .right
            field.setAccessibilityLabel("Selection \(name.lowercased()) in pixels")
            field.target = self
            field.action = #selector(setSize)
            field.translatesAutoresizingMaskIntoConstraints = false
            field.widthAnchor.constraint(equalToConstant: 72).isActive = true
        }
        let setButton = NSButton(title: "Set", target: self, action: #selector(setSize))
        clearSizeButton.target = self
        clearSizeButton.action = #selector(clearSize)
        let sizeRow = row(
            label("Fixed size", style: .body),
            [widthField, label("×", style: .body, color: .secondaryLabelColor), heightField, setButton, clearSizeButton])

        ratioPopUp.target = self
        ratioPopUp.action = #selector(ratioChanged)
        ratioPopUp.setAccessibilityLabel("Aspect ratio")
        let ratioRow = row(label("Aspect ratio", style: .body), [ratioPopUp])
        let sizeNote = label("A fixed size wins over the aspect ratio.", style: .callout, color: .secondaryLabelColor)

        savedSizesPopUp.autoenablesItems = false
        savedSizesPopUp.setAccessibilityLabel("Saved sizes")
        let selectionCard = card(
            header: label("Selection Size", style: .headline),
            accessory: savedSizesPopUp,
            body: [sizeRow, ratioRow, sizeNote])

        let elsewhere = label(
            "Shortcuts and launch at login are in \(readinessMenuTitle)",
            style: .callout, color: .secondaryLabelColor)
        messageLabel.font = .preferredFont(forTextStyle: .callout)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.lineBreakMode = .byTruncatingTail
        messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [captureCard, selectionCard, elsewhere, messageLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(equalToConstant: Self.contentWidth),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            captureCard.widthAnchor.constraint(equalTo: stack.widthAnchor),
            selectionCard.widthAnchor.constraint(equalTo: stack.widthAnchor),
            messageLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            messageLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 16),
        ])
        return controller
    }

    /// A label at the leading edge and its controls at the trailing edge.
    private func row(_ leading: NSView, _ trailing: [NSView]) -> NSStackView {
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let row = NSStackView(views: [leading, spacer] + trailing)
        row.orientation = .horizontal
        row.distribution = .fill
        row.alignment = .centerY
        row.spacing = 8
        return row
    }

    /// The same grouped card as Permissions & Shortcuts: a header row over its body rows,
    /// with semantic colours that follow light and dark mode live.
    private func card(header: NSView, accessory: NSView?, body: [NSView]) -> NSView {
        let container = SemanticLayerView(
            fill: .quaternarySystemFill, border: .separatorColor, borderWidth: 1, cornerRadius: CornerRadius.card)
        container.setAccessibilityElement(true)
        container.setAccessibilityRole(.group)
        var headerViews = [header]
        if let accessory {
            let spacer = NSView()
            spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
            headerViews += [spacer, accessory]
        }
        let headerRow = NSStackView(views: headerViews)
        headerRow.distribution = .fill
        headerRow.alignment = .centerY
        headerRow.spacing = 8
        let column = NSStackView(views: [headerRow] + body)
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 10
        column.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            column.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            column.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            column.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14),
            headerRow.widthAnchor.constraint(equalTo: column.widthAnchor),
        ])
        for view in body where view is NSStackView {
            view.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        return container
    }

    private func label(_ text: String, style: NSFont.TextStyle, color: NSColor = .labelColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .preferredFont(forTextStyle: style)
        field.textColor = color
        field.lineBreakMode = .byTruncatingTail
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }
}
