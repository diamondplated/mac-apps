import AppKit
import SiftCore
import SiftEngine
import SiftUI
import SwiftUI

// Thin by construction. A SwiftPM test target cannot import an `executableTarget`, so nothing with
// a decision in it may live here: this file owns the window, the menu bar, the title-bar controls,
// the open panel and the LaunchServices plumbing, and every piece of state and every transformation
// lives in `SiftUI` where `SiftUITests` can reach it. Every menu action below is one call into
// `AppState`, and every keystroke is one call into `KeyNav`. If something here starts wanting a
// test, it is in the wrong target.
//
// AppKit owns `@main` rather than SwiftUI's `App`, deliberately (design spec §9): the recent-
// documents menu, the proxy icon, the title-bar controls and `application(_:open:)` all survive
// from the shipping shell, and none of them has a SwiftUI spelling that keeps its behaviour.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var state: AppState?
    private var window: NSWindow?
    private let termination = TerminationCoordinator()

    /// Paths that arrived before the window existed. LaunchServices can deliver a Dock drop's
    /// `open` event before `applicationDidFinishLaunching` has returned, and the shell carried the
    /// same buffer for the same reason.
    /// File > Open Recent's submenu, rebuilt on the way open. See `menuNeedsUpdate`.
    private let recentsMenu = NSMenu(title: "Open Recent")

    private var pending: [String] = []
    private var keyMonitor: Any?
    /// Re-entrancy guard for ⌘G. The key monitor still fires inside the alert's modal session, so
    /// without this a second ⌘G stacks another alert on top of the first.
    private var prompting = false

    // MARK: - lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 🔴 Before any text view exists. macOS rewrites "straight quotes" into curly ones and
        // `--` into a dash as you type, in every text view that has not opted out — and every
        // text view in this app holds a filter value, a path or SQL, where `WHERE name = ’x’` is
        // a syntax error the user did not type. SwiftUI's `TextEditor` has no switch for it, but
        // AppKit reads these defaults when it builds one. Set in the app's own domain rather
        // than registered, because the user's global setting outranks a registered default.
        for key in typingSubstitutionDefaults {
            UserDefaults.standard.set(false, forKey: key)
        }

        let state: AppState
        do {
            // Exactly one `Session` for the whole process. Task 2 makes that structural.
            state = AppState(session: try Session())
        } catch {
            presentFatal(error)
            return
        }
        self.state = state
        // Before the window is built: `RootView` hands this StoreKit's request as it appears.
        state.reviewPrompter = ReviewPrompter(
            defaults: UserDefaults.standard, distribution: state.session.distribution)
        state.startPolling()

        buildMenu()

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1480, height: 940),
            // `.fullSizeContentView` is safe HERE and nowhere earlier in this plan: it needs a
            // toolbar, because the toolbar occupies the title-bar area and provides the drag
            // region. WITHOUT one the content view covers the title bar, swallows every mouse
            // event, and the window cannot be moved at all. Task 1 was given the plain style mask
            // for exactly that reason; the toolbar arrives four lines below, in the same breath.
            // 🔴 That bare `NSToolbar` must stay even though `NavigationSplitView` replaces it a
            // moment later with its own: the replacement happens when the hosting view lays out,
            // and between window creation and that moment there would be no toolbar at all.
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Sift"
        window.minSize = NSSize(width: 760, height: 520)
        window.tabbingMode = .disallowed
        // 🔴 Restore first, and centre ONLY a window that has never been placed. This used to set
        // the autosave name and then call `center()` unconditionally a few lines down, which kept
        // the saved size and threw the saved position away on every launch.
        let restored = window.setFrameUsingName("SiftMainWindow")
        window.setFrameAutosaveName("SiftMainWindow")
        window.toolbar = NSToolbar(identifier: "SiftToolbar")
        window.toolbarStyle = .unified
        window.contentView = NSHostingView(
            rootView: TerminationContent(termination: termination) {
                RootView(state: state, onOpen: { [weak self] in self?.showOpenPanel() })
            }
        )

        if !restored { window.center() }
        window.makeKeyAndOrderFront(nil)
        self.window = window

        installKeyMonitor()
        trackChrome()

        if !pending.isEmpty {
            let paths = pending
            pending.removeAll()
            Task { await state.open(paths: paths) }
        }

        NSApp.activate(ignoringOtherApps: true)
    }

    /// Carried over from the shell (`shell/Sources/Sift/AppDelegate.swift:36`). One window, and
    /// closing it means you are done — there is no document to leave the app open for.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        termination.request(
            stopAdmission: { [self] in state?.stopPolling() },
            drain: { [self] in await state?.session.shutdown() },
            reply: { sender.reply(toApplicationShouldTerminate: true) }
        )
        return .terminateLater
    }

    /// Dock-icon drops, Finder "Open With", `open -a Sift.app file`, and File > Open Recent — all
    /// arrive here with real filesystem URLs, the thing a browser can never provide.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard !termination.isClosing else { return }
        note(urls)
        // `openArguments`, not `urls.map(\.path)` — see its doc comment in `SiftUI`. `.path` on a
        // non-file URL throws the scheme and host away and leaves a plausible-looking local path.
        let paths = openArguments(urls)
        guard let state else {
            pending.append(contentsOf: paths)
            return
        }
        Task { await state.open(paths: paths) }
    }

    /// Every path the app opens goes through here, so File > Open Recent is populated by the act of
    /// opening rather than by a second list kept in parallel with it.
    ///
    /// The file-URL filter is `recentDocuments`', applied HERE rather than at the one call site that
    /// can currently pass a non-file URL, so the open panel, a Dock drop, Finder "Open With" and
    /// Open Recent itself all get the rule from the same place.
    private func note(_ urls: [URL]) {
        recentDocuments(urls).forEach { NSDocumentController.shared.noteNewRecentDocumentURL($0) }
    }

    // MARK: - menu

    private func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Sift", action: #selector(about), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Hide Sift", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(
            title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(
            withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quit Sift", action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Open…", action: #selector(showOpenPanel), keyEquivalent: "o")
        // Not in the Mac App Store edition: see `AppState.presentOpenLocation`.
        if Distribution.current.reachesNetwork {
            fileMenu.addItem(
                withTitle: "Open Location…", action: #selector(openLocationAction),
                keyEquivalent: "l")
        }
        let recents = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        // 🔴 NOT the `NSRecentDocumentsMenu` identifier the shell used, and that is MEASURED, not a
        // preference. With the identifier set, AppKit adopts the submenu — and then lists nothing:
        // `NSDocumentController.shared.recentDocumentURLs` was `["small.csv", "mid.csv"]` at the
        // same moment the open submenu contained only "Clear Menu". AppKit populates that menu from
        // the app's *document classes*, and this app has none (it declares `CFBundleDocumentTypes`
        // with no `NSDocumentClass`, which is what lets it appear in "Open With" without becoming
        // document-based). So the shell's Open Recent has been permanently empty, and carrying that
        // over verbatim would have carried over a menu that does nothing.
        //
        // The list itself is still AppKit's — `noteNewRecentDocumentURL` records, prunes and
        // persists it, and `recentDocumentURLs` is what is drawn. Only the drawing is ours.
        recentsMenu.delegate = self
        recents.submenu = recentsMenu
        fileMenu.addItem(recents)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Export…", action: #selector(exportAction), keyEquivalent: "e")
        fileMenu.addItem(
            withTitle: "Close Table", action: #selector(closeTableAction), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        main.addItem(fileItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        // Nil-targeted, so they reach whatever text field is first responder — the filter bar, the
        // SQL box, ⌘G's own number field. `undo:`/`redo:` are spelled as raw selectors because
        // `NSUndoManager`'s are not methods a `#selector` can be taken of.
        for (title, action, key) in [
            ("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"),
            ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v"),
            ("Select All", #selector(NSText.selectAll(_:)), "a"),
        ] as [(String, Selector, String)] {
            editMenu.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        // Copy As: the current view as code, for a notebook. Greyed with no table open.
        editMenu.addItem(.separator())
        let copyAs = NSMenuItem(title: "Copy As", action: nil, keyEquivalent: "")
        let copyAsMenu = NSMenu(title: "Copy As")
        for dialect in SnippetDialect.allCases {
            let item = NSMenuItem(
                title: dialect.title, action: #selector(copySnippetAction(_:)), keyEquivalent: "")
            item.representedObject = dialect.rawValue
            copyAsMenu.addItem(item)
        }
        copyAs.submenu = copyAsMenu
        editMenu.addItem(copyAs)
        editItem.submenu = editMenu
        main.addItem(editItem)

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        // AppKit retitles this to "Hide Sidebar"/"Show Sidebar" itself, because the selector is the
        // standard one — which is what a Mac user expects to read, so it is left to do so.
        let sidebar = NSMenuItem(
            title: "Toggle Sidebar", action: #selector(toggleSidebar(_:)), keyEquivalent: "s")
        sidebar.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(sidebar)
        let inspector = NSMenuItem(
            title: "Toggle Inspector", action: #selector(toggleInspectorAction), keyEquivalent: "i")
        inspector.keyEquivalentModifierMask = [.command, .option]
        viewMenu.addItem(inspector)
        // ⌘G has always worked and was written down nowhere: the key monitor handled it and no
        // menu named it. The monitor still gets the key first; this is where a person finds it.
        viewMenu.addItem(.separator())
        viewMenu.addItem(
            withTitle: "Go to Row\u{2026}", action: #selector(goToRowAction), keyEquivalent: "g")
        // View > Reload is gone on purpose: it reloaded a `WKWebView` that no longer exists.
        // Re-reading a file from disk is unstage/reopen, which the Source tab already offers.
        viewMenu.addItem(.separator())
        let fullScreen = NSMenuItem(
            title: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)),
            keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(fullScreen)
        viewItem.submenu = viewMenu
        main.addItem(viewItem)

        // The relocated homes for what used to be toolbar icons.
        let dataItem = NSMenuItem()
        let dataMenu = NSMenu(title: "Data")
        let merge = NSMenuItem(
            title: "Merge Tables…", action: #selector(mergeAction), keyEquivalent: "m")
        merge.keyEquivalentModifierMask = [.command, .shift]
        dataMenu.addItem(merge)
        dataMenu.addItem(
            withTitle: "Manage Staged Data…", action: #selector(stagedAction), keyEquivalent: "")
        // 🔴 The title is load-bearing, not decorative. `Session.checkRemotePosture` and
        // `checkRemoteExtension` both refuse a URL with a sentence naming "Data → Connections…" — so
        // until this item existed the engine's own instructions pointed at a place that was not in
        // the product. `validateMenuItem` needs no case for it: it is always available, by design.
        //
        // Left out of the Mac App Store edition, where the engine's refusal names no such place
        // (`storeEditionRemoteRefusal`): that copy opens files on this Mac only.
        if Distribution.current.reachesNetwork {
            dataMenu.addItem(
                withTitle: "Connections…", action: #selector(connectionsAction), keyEquivalent: "")
        }
        dataItem.submenu = dataMenu
        main.addItem(dataItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(
            withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m")
        windowMenu.addItem(
            withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(
            withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)),
            keyEquivalent: "")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu

        let helpItem = NSMenuItem()
        let helpMenu = NSMenu(title: "Help")
        helpMenu.addItem(
            withTitle: "Sift Documentation", action: #selector(openDocumentation), keyEquivalent: "")
        helpMenu.addItem(
            withTitle: "Report an Issue\u{2026}", action: #selector(reportIssue), keyEquivalent: "")
        // Only in a built bundle: `swift run` has no Resources, and an item that opens nothing
        // is worse than no item.
        if acknowledgementsURL != nil {
            helpMenu.addItem(.separator())
            helpMenu.addItem(
                withTitle: "Acknowledgements", action: #selector(showAcknowledgements),
                keyEquivalent: "")
        }
        helpItem.submenu = helpMenu
        main.addItem(helpItem)
        NSApp.helpMenu = helpMenu

        NSApp.mainMenu = main
    }

    // MARK: - actions
    //
    // One line each, into `AppState`. Anything longer than one line here is a decision that belongs
    // in `SiftUI`, where it can be tested.

    @objc private func toggleSidebar(_ sender: Any?) { state?.toggleSidebar() }
    @objc private func toggleInspectorAction() { state?.toggleInspector() }
    @objc private func exportAction() { state?.presentExport() }
    @objc private func mergeAction() { state?.presentMerge() }
    @objc private func stagedAction() { state?.presentStaged() }
    @objc private func connectionsAction() { state?.presentConnections() }
    @objc private func openLocationAction() { state?.presentOpenLocation() }
    @objc private func copySnippetAction(_ sender: NSMenuItem) {
        guard let state, let raw = sender.representedObject as? String,
            let dialect = SnippetDialect(rawValue: raw)
        else { return }
        Task { await state.copySnippet(dialect) }
    }
    @objc private func openDocumentation() {
        NSWorkspace.shared.open(URL(string: "https://github.com/diamondplated/mac-apps/tree/main/Sift")!)
    }
    @objc private func reportIssue() {
        NSWorkspace.shared.open(URL(string: "https://github.com/diamondplated/mac-apps/issues")!)
    }
    /// The licences of DuckDB and everything inside it, copied into the bundle by `build-app.sh`.
    private var acknowledgementsURL: URL? {
        Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "txt")
    }
    @objc private func showAcknowledgements() {
        if let acknowledgementsURL { NSWorkspace.shared.open(acknowledgementsURL) }
    }
    // `badRowsAction` is gone with the title-bar accessory that was its only caller. The way into
    // the bad-rows sheet is the toolbar's row phrase (`RootView.RowSummaryItem`), which calls
    // `presentBadRows()` directly — a dead `@objc` selector kept "in case" is how a menu ends up
    // wired to a method nothing reaches.
    @objc private func closeTableAction() {
        guard let state else { return }
        // ⌘W with nothing open closes the window, which is what the key means everywhere else on
        // the Mac. It used to be greyed out, so the reflex key did nothing at all.
        guard state.canExport else {
            window?.performClose(nil)
            return
        }
        Task { await state.closeActive() }
    }
    @objc private func goToRowAction() {
        guard sheetFree else { return }
        promptForRow()
    }

    /// Whether the main window is the one taking keys, with nothing attached to it.
    ///
    /// 🔴 A SwiftUI `.sheet` or `.alert` is a window attached to this one, and while it is up the
    /// keys belong to it. The key monitor is app-wide, so without this ⌘3 switched the table
    /// under an open Export sheet and ⌘G raised a second modal on top of the first.
    private var sheetFree: Bool {
        guard let window else { return false }
        return window.isKeyWindow && window.attachedSheet == nil
    }

    /// A recent item opens by the same path as a Dock drop: `note` first, so choosing it moves it
    /// back to the top of the list.
    @objc private func openRecent(_ sender: NSMenuItem) {
        guard !termination.isClosing else { return }
        guard let state, let url = sender.representedObject as? URL else { return }
        // In the sandboxed Mac App Store edition the recents list hands back security-scoped URLs,
        // and the file behind one cannot be read until access is started. Outside the sandbox the
        // call answers false and changes nothing, so it is made in both editions rather than
        // branched on. Never balanced with a stop on purpose: the engine keeps reading the file for
        // as long as its table is open, which this method cannot see the end of.
        _ = url.startAccessingSecurityScopedResource()
        note([url])
        Task { await state.open(paths: [url.path]) }
    }

    /// The standard About panel: name, icon and version come from Info.plist, and the credit line
    /// names the engine and says where the full credits are.
    @objc private func about() {
        let credits = NSAttributedString(
            string: "Built on DuckDB \(state?.engine.duckdbVersion ?? "")"
                + (acknowledgementsURL == nil ? "" : "\nFull credits are in Help > Acknowledgements"),
            attributes: [
                .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor,
            ])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    @objc private func showOpenPanel() {
        guard !termination.isClosing else { return }
        guard let state else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        // A folder of parquet/CSV and a Delta table are both directories the engine opens as one
        // table, so the panel has to allow picking one.
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = openPanelMessage(Distribution.current)
        guard panel.runModal() == .OK, !termination.isClosing else { return }
        note(panel.urls)
        let paths = panel.urls.map(\.path)
        Task { await state.open(paths: paths) }
    }

    // MARK: - title bar

    /// Keep the window title and the proxy icon following the catalog.
    ///
    /// `withObservationTracking` re-arms itself: `onChange` fires once, *before* the write lands,
    /// so the re-read is hopped to the next main-actor turn and re-registers for whatever
    /// `applyChrome` touches next time. AppKit has no `@Observable` binding of its own, and a timer
    /// polling `AppState` would be a second poll loop on top of the one it already runs.
    ///
    /// 🔴 The Open button and the row count are NOT here any more. They lived in an
    /// `NSTitlebarAccessoryViewController` because Task 13 measured `NavigationSplitView` replacing
    /// `window.toolbar` wholesale and could not reach the replacement from this target; the accessory
    /// was the one strip in the window SwiftUI does not manage, and it cost an `NSStackView` whose
    /// frame had to be re-fitted by hand on every catalog change (left to itself it measured 2 pt
    /// wide — present, in the right place, invisible). The toolbar is now `RootView`'s, built with
    /// `.toolbar {}` inside SwiftUI, so all of that goes.
    private func trackChrome() {
        withObservationTracking {
            applyChrome()
        } onChange: { [weak self] in
            Task { @MainActor in self?.trackChrome() }
        }
    }

    private func applyChrome() {
        guard let state, let window else { return }
        let active = state.active
        window.title = active?.name ?? "Sift"
        // The proxy icon and its ⌘-click path popup, since this is effectively a document window.
        // Only for a table that still has a file behind it — a merge is derived from two others and
        // has no path of its own, and a proxy icon pointing at nothing is worse than none.
        let path = active?.spec.key.path
        window.representedURL = path.flatMap {
            FileManager.default.fileExists(atPath: $0) ? URL(fileURLWithPath: $0) : nil
        }
    }

    // MARK: - keyboard

    /// Arrows, page keys, ⌘↑/⌘↓ (and ⌘Home/⌘End), ⌘G, and ⌘1–⌘9.
    ///
    /// A local monitor rather than a responder-chain override, because the grid is an
    /// `NSTableView` inside an `NSHostingView` and neither is this target's to subclass. Every
    /// decision it makes — which key means what, where the jump lands, which table ⌘4 is — is in
    /// `KeyNav`; what is left here is finding the scroll view and moving it.
    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Only the two `Sendable` facts about the keystroke cross into the main actor —
            // `NSEvent` itself is explicitly non-`Sendable`, and nothing below needs it. Only the
            // four modifiers a shortcut is spelled with are kept: arrow and page keys also carry
            // `.function` and `.numericPad`, so comparing the raw mask would never match anything.
            let typed = event.charactersIgnoringModifiers ?? ""
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let handled = MainActor.assumeIsolated { self?.handle(typed, modifiers) ?? false }
            return handled ? nil : event
        }
    }

    /// Returns whether the keystroke was consumed. Everything it decides is in `KeyNav`.
    private func handle(_ typed: String, _ modifiers: NSEvent.ModifierFlags) -> Bool {
        guard !termination.isClosing else { return true }
        guard !prompting, sheetFree, let state, let character = typed.first else { return false }
        let command = modifiers == .command

        if command, let index = tableIndex(forCommandKey: character) {
            state.selectTable(atIndex: index)
            return true
        }
        if command, character == "g" {
            promptForRow()
            return true
        }
        // Scrolling keys act on the grid, and only when the grid has focus. Otherwise they belong
        // to whatever does have it: arrows move the sidebar's selection, and a text field keeps its
        // own. That is the native shape of the web's `if (tag === "input") return`.
        guard modifiers.isEmpty || command, let scroll = focusedGridScrollView(),
            let key = navKey(for: character, command: command), let viewport = viewport(of: scroll)
        else { return false }
        // 🔴 Consumed whether or not it moves anything. `rowTarget` returning nil means "already
        // there", not "not ours" — and letting it fall through instead sends ⌘↓ at the bottom of
        // the table on to AppKit, which MEASURED scrolls the grid back to row 0.
        if let target = rowTarget(
            for: key, firstRow: viewport.firstRow, rowsOnScreen: viewport.rowsOnScreen,
            total: viewport.total) {
            jump(scroll, to: target)
        }
        return true
    }

    /// ⌘G. An `NSAlert` with a number field, because the web's `prompt()` has no AppKit equivalent
    /// and a sheet would need a view in `SiftUI` that only this one shortcut would ever use.
    private func promptForRow() {
        guard !prompting, let scroll = gridScrollView(), let viewport = viewport(of: scroll),
            viewport.total > 0
        else { return }

        let alert = NSAlert()
        alert.messageText = "Go to Row"
        alert.informativeText = "1 – \(groupDigits(String(viewport.total)))"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.placeholderString = "Row number"
        alert.accessoryView = field
        alert.addButton(withTitle: "Go")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field

        prompting = true
        let response = alert.runModal()
        prompting = false
        guard response == .alertFirstButtonReturn,
            let target = gotoRowTarget(
                field.stringValue, rowsOnScreen: viewport.rowsOnScreen, total: viewport.total)
        else { return }
        jump(scroll, to: target)
    }

    /// The grid's scroll view, wherever SwiftUI put it in the view tree.
    ///
    /// Identified by the row-number gutter, because the sidebar's `List` is also an `NSTableView`
    /// in an `NSScrollView` and taking "the first one" would hand the arrow keys to it. The
    /// identifier is `TableGridView`'s `gutterID`, quoted rather than shared because that file is
    /// `SiftUI`'s and this string is the whole of the coupling.
    private func gridScrollView() -> NSScrollView? {
        func find(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView,
                let table = scroll.documentView as? NSTableView,
                table.tableColumns.first?.identifier.rawValue == "__rownum__" {
                return scroll
            }
            for subview in view.subviews {
                if let found = find(subview) { return found }
            }
            return nil
        }
        guard let content = window?.contentView else { return nil }
        return find(content)
    }

    private func focusedGridScrollView() -> NSScrollView? {
        guard let scroll = gridScrollView(), let responder = window?.firstResponder as? NSView,
            responder.isDescendant(of: scroll)
        else { return nil }
        return scroll
    }

    /// Where the grid is and how much of it is showing — the same `scrollTop / ROW_H` and
    /// `ceil(clientHeight / ROW_H)` the grid's own `GridBridge.viewport` computes (that one is
    /// `internal` to `SiftUI`, so it cannot be shared with this target).
    private func viewport(of scroll: NSScrollView) -> (firstRow: Int, rowsOnScreen: Int, total: Int)?
    {
        guard let table = scroll.documentView as? NSTableView else { return nil }
        let rect = scroll.documentVisibleRect
        return (
            max(0, Int((rect.minY / gridRowHeight).rounded(.down))),
            max(1, Int((rect.height / gridRowHeight).rounded(.up))),
            table.numberOfRows
        )
    }

    private func jump(_ scroll: NSScrollView, to row: Int) {
        scroll.contentView.scroll(
            to: NSPoint(x: scroll.contentView.bounds.minX, y: CGFloat(row) * gridRowHeight))
        // Without this the clip view moves and the scroller does not — and, more importantly, no
        // bounds-changed notification reaches `GridBridge`, so the rows jumped to are never
        // fetched and the screen fills with skeletons that never resolve.
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    // MARK: - failure to start

    /// The engine failing to open its store is the one error there is no window to show. Written
    /// fresh here rather than reused from `shell/**`, which is untouchable until Plan 5.
    private func presentFatal(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Sift could not start its engine"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "Quit")
        alert.runModal()
        NSApp.terminate(nil)
    }
}

// MARK: - open recent

extension AppDelegate: NSMenuDelegate {
    /// Rebuilt every time the submenu opens, so it is never a stale copy of the list.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === recentsMenu else { return }
        menu.removeAllItems()
        let urls = NSDocumentController.shared.recentDocumentURLs
        for url in urls {
            let item = NSMenuItem(
                title: url.lastPathComponent, action: #selector(openRecent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            // Two files can share a name and differ only in their folder, which the title cannot
            // show and this can.
            item.toolTip = url.path
            menu.addItem(item)
        }
        if urls.isEmpty {
            menu.addItem(withTitle: "No Recent Files", action: nil, keyEquivalent: "")
        } else {
            menu.addItem(.separator())
            menu.addItem(
                withTitle: "Clear Menu",
                action: #selector(NSDocumentController.clearRecentDocuments(_:)), keyEquivalent: "")
        }
    }
}

// MARK: - what can be done right now

extension AppDelegate: NSMenuItemValidation {
    /// Grey out what cannot be done rather than letting the click do nothing. Reached because the
    /// File and Data items are nil-targeted, and this delegate is the end of the responder chain.
    ///
    /// 🔴 The rules are `AppState`'s properties, not restated here. The toolbar's Merge and Export
    /// buttons read the SAME two, which is what makes "greyed exactly as the menu items grey" a fact
    /// rather than a hope — and it puts the rule in the target a test can import, which this one is
    /// not.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard !termination.isClosing else { return false }
        guard let state else { return false }
        switch menuItem.action {
        // Acts on the open table, which is what `canExport` is.
        case #selector(exportAction):
            return state.canExport
        // Never greyed: with a table open it closes the table, with none it closes the window,
        // and the title says which.
        case #selector(closeTableAction):
            menuItem.title = closeCommandTitle(hasTable: state.canExport)
            return true
        case #selector(goToRowAction):
            return state.canExport && sheetFree
        case #selector(copySnippetAction(_:)):
            return state.canCopySnippet
        case #selector(mergeAction):
            return state.canMerge
        default:
            return true
        }
    }
}
