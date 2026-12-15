import AppKit
import SwiftUI
import XCTest
@testable import RightHereCore

/// Bookmarks as two sandboxed processes would see them, without a sandbox. A scoped
/// bookmark names the process that made it and resolves nowhere else; a handoff resolves
/// anywhere until `handoffsExpired`, which is what a restart with the app closed does.
private final class FakeBookmarks {
    let process: String
    /// Folders that will not resolve right now: a drive that is not connected.
    var unreachable: Set<String> = []
    /// Folders macOS will not make a scoped bookmark for.
    var refusesScoped: Set<String> = []
    var stale: Set<String> = []
    var handoffsExpired = false
    private(set) var started: [String] = []
    private(set) var stopped: [String] = []
    private(set) var scopedMade: [String] = []
    private(set) var handoffsResolved: [String] = []
    /// Counted across every fake, so a bookmark made again never equals the one it replaces.
    private static var generation = 0

    init(process: String) { self.process = process }

    private static func parts(_ data: Data) -> [String] {
        String(decoding: data, as: UTF8.self).components(separatedBy: "|")
    }

    var system: BookmarkSystem {
        BookmarkSystem(
            resolveScoped: { data in
                let parts = Self.parts(data)
                guard parts.count == 4, parts[0] == "scoped", parts[1] == self.process, !self.unreachable.contains(parts[2]) else { return nil }
                return (url: URL(fileURLWithPath: parts[2], isDirectory: true), stale: self.stale.contains(parts[2]))
            },
            resolveHandoff: { data in
                let parts = Self.parts(data)
                guard parts.count == 2, parts[0] == "handoff", !self.handoffsExpired, !self.unreachable.contains(parts[1]) else { return nil }
                self.handoffsResolved.append(parts[1])
                return URL(fileURLWithPath: parts[1], isDirectory: true)
            },
            makeScoped: { url in
                let path = FolderPath.normalized(url)
                guard !self.refusesScoped.contains(path) else { return nil }
                Self.generation += 1
                self.scopedMade.append(path)
                return Data("scoped|\(self.process)|\(path)|\(Self.generation)".utf8)
            },
            makeHandoff: { url in
                Data("handoff|\(FolderPath.normalized(url))".utf8)
            },
            start: { url in
                self.started.append(FolderPath.normalized(url))
                return true
            },
            stop: { url in
                self.stopped.append(FolderPath.normalized(url))
            })
    }
}

/// The App Store edition: how it is recognised, how a folder travels from the app's open
/// panel to the Finder extension, and its own window. With RIGHTHERE_STORE_SNAPSHOT=/dir/name.png
/// the render test also writes name-{light,dark}-{empty,some,full}.png beside it.
final class StoreEditionTests: XCTestCase {
    private let projects = "/Users/ann/Projects"
    private let drive = "/Volumes/Work"
    private var suites: [String] = []
    private var appOwn: GrantStore!
    private var shared: GrantStore!
    private var finderOwn: GrantStore!

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        appOwn = GrantStore(defaults: makeDefaults(), key: StoreEdition.bookmarksKey)
        shared = GrantStore(defaults: makeDefaults(), key: StoreEdition.handoffsKey)
        finderOwn = GrantStore(defaults: makeDefaults(), key: StoreEdition.bookmarksKey)
    }

    override func tearDown() {
        for suite in suites { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        suites = []
        super.tearDown()
    }

    private func makeDefaults() -> UserDefaults {
        let suite = "RightHereStoreTests.\(UUID().uuidString)"
        suites.append(suite)
        return UserDefaults(suiteName: suite)!
    }

    private func folder(_ path: String) -> URL { URL(fileURLWithPath: path, isDirectory: true) }
    private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    // MARK: Which edition

    func testOnlyTheInfoPlistKeyMakesAStoreEdition() {
        XCTAssertNil(StoreEdition.appGroup(info: nil))
        XCTAssertNil(StoreEdition.appGroup(info: [:]))
        XCTAssertNil(StoreEdition.appGroup(info: ["CFBundleIdentifier": StoreEdition.bundleIdentifier]), "the identifier alone is not the switch")
        XCTAssertNil(StoreEdition.appGroup(info: [StoreEdition.appGroupKey: ""]))
        XCTAssertNil(StoreEdition.appGroup(info: [StoreEdition.appGroupKey: 7]))
        XCTAssertEqual(StoreEdition.appGroup(info: [StoreEdition.appGroupKey: "TEAM123456.dev.blumhardt.righthere"]), "TEAM123456.dev.blumhardt.righthere")
        XCTAssertNil(StoreEdition.appGroup(), "the test host is not the store edition")
    }

    func testSettingsMoveToTheGroupAndTheTwoDirectionsHaveTheirOwnNotifications() {
        XCTAssertEqual(StoreEdition.settingsSuite(appGroup: nil), "com.andrew.righthere")
        XCTAssertEqual(StoreEdition.settingsSuite(appGroup: "T.group"), "T.group")
        XCTAssertNotEqual(StoreEdition.bundleIdentifier, RightHereSettings.domain)
        XCTAssertNotEqual(StoreEdition.foldersChanged(appGroup: "T.group"), StoreEdition.accessChanged(appGroup: "T.group"))
        XCTAssertNotEqual(StoreEdition.foldersChanged(appGroup: "T.group"), StoreEdition.foldersChanged(appGroup: "U.group"))
    }

    // MARK: Paths

    func testPaths() {
        XCTAssertEqual(FolderPath.normalized(URL(fileURLWithPath: "/Users/ann/Projects/", isDirectory: true)), projects)
        XCTAssertEqual(FolderPath.normalized(URL(fileURLWithPath: "/Users/ann/Notes/../Projects")), projects)
        XCTAssertEqual(FolderPath.normalized(URL(fileURLWithPath: "/", isDirectory: true)), "/")
        XCTAssertTrue(FolderPath.contains("/Users/ann", "/Users/ann"))
        XCTAssertTrue(FolderPath.contains("/Users/ann", projects))
        XCTAssertFalse(FolderPath.contains("/Users/ann", "/Users/anna"), "a name that only starts the same is another folder")
        XCTAssertFalse(FolderPath.contains(projects, "/Users/ann"))
        XCTAssertTrue(FolderPath.contains("/", drive))
        XCTAssertEqual(FolderPath.display(projects, home: "/Users/ann"), "~/Projects")
        XCTAssertEqual(FolderPath.display("/Users/ann", home: "/Users/ann"), "~")
        XCTAssertEqual(FolderPath.display("/Users/anna/Projects", home: "/Users/ann"), "/Users/anna/Projects")
        XCTAssertEqual(FolderPath.display(drive, home: "/Users/ann"), drive)
        XCTAssertEqual(FolderPath.display(drive, home: "/"), drive)
    }

    func testGrantStoreRoundTripsAndSkipsGarbage() {
        XCTAssertEqual(shared.grants, [])
        let grants = [FolderGrant(path: projects, bookmark: Data([1, 2, 3])), FolderGrant(path: drive, bookmark: Data([4]))]
        shared.save(grants)
        XCTAssertEqual(shared.grants, grants)
        XCTAssertEqual(GrantStore(defaults: shared.defaults, key: StoreEdition.bookmarksKey).grants, [], "each list has its own key")
        let garbage: [Any] = [
            ["path": projects, "bookmark": Data([9])] as [String: Any],
            ["path": projects, "bookmark": Data([8])] as [String: Any],              // the same folder twice
            ["path": "relative/path", "bookmark": Data([7])] as [String: Any],
            ["path": drive, "bookmark": Data()] as [String: Any],
            ["path": drive, "bookmark": "not data"] as [String: Any],
            ["path": 12, "bookmark": Data([6])] as [String: Any],
            "not a dictionary"
        ]
        shared.defaults.set(garbage, forKey: StoreEdition.handoffsKey)
        XCTAssertEqual(shared.grants, [FolderGrant(path: projects, bookmark: Data([9]))])
        shared.defaults.set("not a list", forKey: StoreEdition.handoffsKey)
        XCTAssertEqual(shared.grants, [])
    }

    // MARK: From the open panel to the extension

    func testAFolderAddedInTheAppReachesTheExtensionAndOutlivesTheHandoff() {
        let app = FakeBookmarks(process: "app")
        let library = FolderLibrary(own: appOwn, shared: shared, system: app.system)
        XCTAssertTrue(library.add(folder(projects)))
        XCTAssertEqual(library.paths, [projects])
        XCTAssertTrue(text(appOwn.grants[0].bookmark).hasPrefix("scoped|app|"), "the app keeps its own bookmark for the next launch")
        XCTAssertEqual(shared.grants.map { text($0.bookmark) }, ["handoff|\(projects)"], "what crosses to the extension is a plain bookmark")
        XCTAssertEqual(app.started, [], "the open panel's folder is already open")

        let finder = FakeBookmarks(process: "finder")
        let access = FolderAccess(own: finderOwn, system: finder.system)
        XCTAssertEqual(access.refresh(handoffs: shared.grants).map(\.path), [projects])
        XCTAssertEqual(access.activePaths, [projects])
        XCTAssertEqual(finder.handoffsResolved, [projects])
        XCTAssertTrue(text(finderOwn.grants[0].bookmark).hasPrefix("scoped|finder|"), "the extension makes a bookmark of its own")

        // Every menu refreshes; nothing is resolved or bookmarked twice.
        XCTAssertEqual(access.refresh(handoffs: shared.grants).map(\.path), [projects])
        XCTAssertEqual(finder.handoffsResolved.count, 1)
        XCTAssertEqual(finder.scopedMade.count, 1)

        // Finder restarts with the app closed: the handoff is dead, the extension's own bookmark is not.
        let restarted = FakeBookmarks(process: "finder")
        restarted.handoffsExpired = true
        let again = FolderAccess(own: finderOwn, system: restarted.system)
        XCTAssertEqual(again.refresh(handoffs: shared.grants).map(\.path), [projects])
        XCTAssertEqual(restarted.started, [projects])
        XCTAssertEqual(restarted.scopedMade, [])
    }

    func testTheExtensionCannotUseTheAppsOwnBookmarkOnlyTheHandoff() {
        let app = FakeBookmarks(process: "app")
        FolderLibrary(own: appOwn, shared: shared, system: app.system).add(folder(projects))
        let finder = FakeBookmarks(process: "finder")
        // The app's scoped bookmark, offered where the extension looks for its own or for a handoff.
        finderOwn.save(appOwn.grants)
        let access = FolderAccess(own: finderOwn, system: finder.system)
        XCTAssertEqual(access.refresh(handoffs: appOwn.grants), [])
        XCTAssertEqual(access.activePaths, [])
        XCTAssertEqual(finder.started, [])
    }

    func testAnExpiredHandoffWaitsForTheAppToRunAgain() {
        let app = FakeBookmarks(process: "app")
        FolderLibrary(own: appOwn, shared: shared, system: app.system).add(folder(projects))
        // The extension first runs after a restart, before the app has been opened again.
        let finder = FakeBookmarks(process: "finder")
        finder.handoffsExpired = true
        let access = FolderAccess(own: finderOwn, system: finder.system)
        XCTAssertEqual(access.refresh(handoffs: shared.grants), [])
        XCTAssertEqual(access.activePaths, [])
        // Opening the app publishes again; the same extension picks the folder up.
        let relaunched = FakeBookmarks(process: "app")
        FolderLibrary(own: appOwn, shared: shared, system: relaunched.system).publish()
        XCTAssertEqual(relaunched.started, [projects], "a relaunched app opens the folder from its own bookmark")
        finder.handoffsExpired = false
        XCTAssertEqual(access.refresh(handoffs: shared.grants).map(\.path), [projects])
        XCTAssertEqual(finderOwn.grants.map(\.path), [projects])
    }

    func testRemovingAFolderClosesItInTheExtensionAndDropsItsBookmark() {
        let app = FakeBookmarks(process: "app")
        let library = FolderLibrary(own: appOwn, shared: shared, system: app.system)
        library.add(folder(projects))
        library.add(folder(drive))
        let first = FakeBookmarks(process: "finder")
        _ = FolderAccess(own: finderOwn, system: first.system).refresh(handoffs: shared.grants)
        XCTAssertEqual(finderOwn.grants.map(\.path), [projects, drive])
        // A later run of the extension opened both from its own bookmarks, so it owes each a stop.
        let finder = FakeBookmarks(process: "finder")
        let access = FolderAccess(own: finderOwn, system: finder.system)
        XCTAssertEqual(access.refresh(handoffs: shared.grants).map(\.path), [projects, drive])
        XCTAssertEqual(finder.started, [projects, drive])

        library.remove(path: projects)
        XCTAssertEqual(library.paths, [drive])
        XCTAssertEqual(shared.grants.map(\.path), [drive])
        XCTAssertEqual(access.refresh(handoffs: shared.grants).map(\.path), [drive])
        XCTAssertEqual(access.activePaths, [drive])
        XCTAssertEqual(finder.stopped, [projects])
        XCTAssertEqual(finderOwn.grants.map(\.path), [drive], "a removed folder leaves no bookmark behind")

        library.remove(path: drive)
        XCTAssertEqual(access.refresh(handoffs: shared.grants), [])
        XCTAssertEqual(finder.stopped, [projects, drive])
        XCTAssertEqual(finderOwn.grants, [])
        XCTAssertEqual(appOwn.grants, [])
    }

    func testAParentReplacesItsChildrenAndAChildOfAnAddedFolderChangesNothing() {
        let app = FakeBookmarks(process: "app")
        let library = FolderLibrary(own: appOwn, shared: shared, system: app.system)
        library.add(folder(projects))
        library.add(folder("/Users/ann/Notes"))
        library.add(folder("/Users/anna"))
        XCTAssertTrue(library.add(folder("/Users/ann")))
        XCTAssertEqual(library.paths, ["/Users/anna", "/Users/ann"], "the home folder covers Projects and Notes, not the neighbour")
        XCTAssertEqual(shared.grants.map(\.path), ["/Users/anna", "/Users/ann"])
        let made = app.scopedMade.count
        XCTAssertTrue(library.add(folder(projects)), "already covered counts as added")
        XCTAssertTrue(library.add(folder("/Users/ann")))
        XCTAssertEqual(library.paths, ["/Users/anna", "/Users/ann"])
        XCTAssertEqual(app.scopedMade.count, made, "nothing new is bookmarked for a folder already covered")
    }

    func testAReplacedChildThatTheAppHadStartedIsStopped() {
        let first = FakeBookmarks(process: "app")
        FolderLibrary(own: appOwn, shared: shared, system: first.system).add(folder(projects))
        let app = FakeBookmarks(process: "app")
        let library = FolderLibrary(own: appOwn, shared: shared, system: app.system)
        library.publish()
        XCTAssertEqual(app.started, [projects])
        library.add(folder("/Users/ann"))
        XCTAssertEqual(app.stopped, [projects])
        XCTAssertEqual(library.paths, ["/Users/ann"])
    }

    func testEveryLaunchOpensTheSavedFoldersAndWritesTheHandoffsAgain() {
        let first = FakeBookmarks(process: "app")
        let library = FolderLibrary(own: appOwn, shared: shared, system: first.system)
        library.add(folder(projects))
        library.add(folder(drive))
        shared.save([])
        let app = FakeBookmarks(process: "app")
        let relaunched = FolderLibrary(own: appOwn, shared: shared, system: app.system)
        relaunched.publish()
        XCTAssertEqual(app.started, [projects, drive])
        XCTAssertEqual(shared.grants.map { text($0.bookmark) }, ["handoff|\(projects)", "handoff|\(drive)"])
        relaunched.publish()
        XCTAssertEqual(app.started, [projects, drive], "a folder already open is not started twice")
    }

    func testADriveThatIsAwayKeepsItsPlaceItsHandoffAndTheExtensionsBookmark() {
        let first = FakeBookmarks(process: "app")
        let library = FolderLibrary(own: appOwn, shared: shared, system: first.system)
        library.add(folder(projects))
        library.add(folder(drive))
        let earlier = FakeBookmarks(process: "finder")
        _ = FolderAccess(own: finderOwn, system: earlier.system).refresh(handoffs: shared.grants)

        let app = FakeBookmarks(process: "app")
        app.unreachable = [drive]
        let relaunched = FolderLibrary(own: appOwn, shared: shared, system: app.system)
        relaunched.publish()
        XCTAssertEqual(app.started, [projects])
        XCTAssertEqual(relaunched.paths, [projects, drive], "the folder stays in the list")
        XCTAssertEqual(shared.grants.map(\.path), [projects, drive], "and is still handed to the extension")

        let finder = FakeBookmarks(process: "finder")
        finder.unreachable = [drive]
        let access = FolderAccess(own: finderOwn, system: finder.system)
        XCTAssertEqual(access.refresh(handoffs: shared.grants).map(\.path), [projects])
        XCTAssertEqual(access.activePaths, [projects])
        XCTAssertEqual(finderOwn.grants.map(\.path), [projects, drive], "the bookmark for the drive is kept for its return")
        finder.unreachable = []
        XCTAssertEqual(access.refresh(handoffs: shared.grants).map(\.path), [projects, drive])
    }

    func testAStaleBookmarkIsReplacedOnBothSides() {
        let first = FakeBookmarks(process: "app")
        FolderLibrary(own: appOwn, shared: shared, system: first.system).add(folder(projects))
        let earlier = FakeBookmarks(process: "finder")
        _ = FolderAccess(own: finderOwn, system: earlier.system).refresh(handoffs: shared.grants)
        let appBefore = appOwn.grants, finderBefore = finderOwn.grants

        let app = FakeBookmarks(process: "app")
        app.stale = [projects]
        FolderLibrary(own: appOwn, shared: shared, system: app.system).publish()
        XCTAssertEqual(app.scopedMade, [projects])
        XCTAssertNotEqual(appOwn.grants, appBefore)
        XCTAssertEqual(appOwn.grants.map(\.path), [projects])

        let finder = FakeBookmarks(process: "finder")
        finder.stale = [projects]
        _ = FolderAccess(own: finderOwn, system: finder.system).refresh(handoffs: shared.grants)
        XCTAssertEqual(finder.scopedMade, [projects])
        XCTAssertNotEqual(finderOwn.grants, finderBefore)
        XCTAssertEqual(finderOwn.grants.map(\.path), [projects])
    }

    func testAFolderMacOSWillNotBookmarkIsNotAdded() {
        let app = FakeBookmarks(process: "app")
        app.refusesScoped = [projects]
        let library = FolderLibrary(own: appOwn, shared: shared, system: app.system)
        XCTAssertFalse(library.add(folder(projects)))
        XCTAssertEqual(library.paths, [])
        XCTAssertEqual(shared.grants, [])
        XCTAssertTrue(library.add(folder(drive)))
        XCTAssertEqual(library.paths, [drive])
    }

    // MARK: Settings window

    func testNewFileTypesFollowMacToolsRulesAndWords() throws {
        XCTAssertEqual(NewFileTypes.cleaned("  .CSV "), "csv")
        XCTAssertEqual(NewFileTypes.cleaned("*.py"), "py")
        XCTAssertNil(NewFileTypes.cleaned(""))
        XCTAssertNil(NewFileTypes.cleaned("."))
        XCTAssertNil(NewFileTypes.cleaned("tar.gz"))
        XCTAssertNil(NewFileTypes.cleaned("abcdefghijk"))
        XCTAssertNil(NewFileTypes.cleaned("a b"))
        XCTAssertEqual(try NewFileTypes.adding("JSON", to: ["txt", "md"]).get(), ["txt", "md", "json"])
        let full = ["a", "b", "c", "d", "e", "f", "g", "h"]
        for (typed, list, words) in [("no good", ["txt"], "Enter a file extension of up to 10 letters and digits, like txt."),
                                     (".md", ["txt", "md"], "New File already offers .md."),
                                     ("zip", full, "New File can offer up to 8 types. Remove one first.")] {
            switch NewFileTypes.adding(typed, to: list) {
            case .success: XCTFail("\(typed) should be refused")
            case .failure(let problem): XCTAssertEqual(problem.localizedDescription, words)
            }
        }
    }

    func testTheWindowWritesOnlyPatchesTheBridgeAccepts() throws {
        let terminals = [Terminal(bundleIdentifier: "com.apple.Terminal", name: "Terminal")]
        let model = StoreSettingsModel()
        var patches: [[String: Any]] = []
        model.apply = { patches.append($0) }

        model.newType = " .CSV"
        model.addType()
        XCTAssertEqual(patches.count, 1)
        XCTAssertEqual(patches[0]["newFileExtensions"] as? [String], ["txt", "md", "csv"])
        XCTAssertEqual(model.newType, "", "an accepted type clears the field")
        XCTAssertNoThrow(try SettingsPatch(data: JSONSerialization.data(withJSONObject: patches[0]), availableTerminals: terminals))

        model.newType = "md"
        model.addType()
        XCTAssertEqual(model.message, "New File already offers .md.")
        XCTAssertEqual(model.newType, "md", "a refused type stays to be corrected")
        XCTAssertEqual(patches.count, 1, "a refused type writes nothing")

        model.removeType("md")
        XCTAssertEqual(patches.count, 2)
        XCTAssertEqual(patches[1]["newFileExtensions"] as? [String], ["txt"])
        model.removeType("never offered")
        model.settings.newFileExtensions = ["txt"]
        model.removeType("txt")
        XCTAssertEqual(patches.count, 2, "the last type cannot be removed")
    }

    func testTheTerminalShownIsTheOneThatWillOpen() {
        let model = StoreSettingsModel()
        model.terminals = [Terminal(bundleIdentifier: "com.apple.Terminal", name: "Terminal"),
                           Terminal(bundleIdentifier: "com.googlecode.iterm2", name: "iTerm")]
        XCTAssertEqual(model.terminalIdentifier, "com.apple.Terminal")
        model.settings.terminalBundleIdentifier = "com.googlecode.iterm2"
        XCTAssertEqual(model.terminalIdentifier, "com.googlecode.iterm2")
        model.settings.terminalBundleIdentifier = "com.example.uninstalled"
        XCTAssertEqual(model.terminalIdentifier, "com.apple.Terminal")
    }

    func testStoreWindowRendersEmptyInUseAndFull() throws {
        let snapshot = ProcessInfo.processInfo.environment["RIGHTHERE_STORE_SNAPSHOT"]
        var heights: [String: CGFloat] = [:]
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
            for (name, folders, types) in [("empty", 0, 2), ("some", 2, 3), ("full", 9, 8)] {
                let model = StoreSettingsModel()
                model.extensionEnabled = folders > 0
                model.folders = (0..<folders).map { index in
                    let path = index == 0 ? "/Users/ann/A Folder With A Name Far Too Long To Fit On One Row Of The Window/And A Folder Inside It"
                                          : "/Volumes/Work/Folder \(index)"
                    return StoreSettingsModel.Folder(path: path, label: FolderPath.display(path, home: "/Users/ann"), isActive: index % 3 != 1)
                }
                model.settings.newFileExtensions = Array(["txt", "md", "py", "json", "csv", "html", "sh", "abcdefghij"].prefix(types))
                model.terminals = [Terminal(bundleIdentifier: "com.apple.Terminal", name: "Terminal"),
                                   Terminal(bundleIdentifier: "com.googlecode.iterm2", name: "iTerm")]
                model.message = name == "full" ? "New File can offer up to 8 types. Remove one first." : nil

                let hosting = NSHostingView(rootView: StoreSettingsView(model: model))
                hosting.appearance = NSAppearance(named: appearance)
                let size = hosting.fittingSize
                hosting.frame = NSRect(origin: .zero, size: size)
                let window = NSWindow(contentRect: hosting.frame, styleMask: [.titled], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = hosting.appearance
                window.contentView = hosting
                defer { window.contentView = nil }
                hosting.layoutSubtreeIfNeeded()
                XCTAssertEqual(size.width, StoreSettingsView.width, accuracy: 1, "\(name) \(mode)")
                XCTAssertGreaterThan(size.height, 300, "\(name) \(mode)")
                // A 13-inch MacBook Air shows about 890 points under the menu bar and a title bar.
                XCTAssertLessThanOrEqual(size.height, 840, "the fullest window must fit a 13-inch display (\(name) \(mode))")
                heights["\(name)-\(mode)"] = size.height
                guard let snapshot else { continue }
                let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
                hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
                let base = URL(fileURLWithPath: snapshot).deletingPathExtension().path
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "\(base)-\(mode)-\(name).png"))
            }
        }
        // Long lists scroll instead of growing: nine folders and eight types add rows only up to the caps.
        let empty = try XCTUnwrap(heights["empty-light"])
        let inUse = try XCTUnwrap(heights["some-light"])
        let full = try XCTUnwrap(heights["full-light"])
        XCTAssertGreaterThan(inUse, empty)
        XCTAssertLessThan(full - inUse, 28 * 6, "the lists must be capped")
    }
}
