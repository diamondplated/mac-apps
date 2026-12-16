import XCTest
@testable import PhotoViewerCore

/// The Mac App Store edition is the direct build's binary in the App Sandbox.
/// These pin the one switch between the two and prove the direct build's
/// bookmark behaviour is the unsandboxed branch, unchanged.
@MainActor
final class AppSandboxTests: XCTestCase {
    func testDetectionNeedsANonEmptyContainerIdentifier() {
        XCTAssertFalse(AppSandbox.detect(in: [:]))
        XCTAssertFalse(AppSandbox.detect(in: ["PATH": "/usr/bin"]))
        XCTAssertFalse(AppSandbox.detect(in: [AppSandbox.containerEnvironmentKey: ""]))
        XCTAssertTrue(AppSandbox.detect(in: [AppSandbox.containerEnvironmentKey: "dev.example.app"]))
    }

    func testTheTestRunnerIsNotSandboxed() {
        // Every other test in this target exercises the direct build's paths.
        // If the runner ever became sandboxed they would silently test the
        // store edition instead.
        XCTAssertFalse(AppSandbox.isActive)
    }

    func testDirectBuildKeepsPlainBookmarks() {
        let none: URL.BookmarkCreationOptions = []
        let plain: URL.BookmarkResolutionOptions = [.withoutUI, .withoutMounting]
        XCTAssertEqual(AppSandbox.bookmarkCreationOptions(sandboxed: false), none)
        XCTAssertEqual(AppSandbox.bookmarkResolutionAttempts(sandboxed: false), [plain])
    }

    func testSandboxAsksForSecurityScopeFirstAndKeepsThePlainFallback() {
        let scopedCreation: URL.BookmarkCreationOptions = [.withSecurityScope]
        let scoped: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI, .withoutMounting]
        let plain: URL.BookmarkResolutionOptions = [.withoutUI, .withoutMounting]
        XCTAssertEqual(AppSandbox.bookmarkCreationOptions(sandboxed: true), scopedCreation)
        XCTAssertEqual(AppSandbox.bookmarkResolutionAttempts(sandboxed: true), [scoped, plain])
    }

    func testResolutionNeverShowsUIOrMountsAVolume() {
        for sandboxed in [false, true] {
            for options in AppSandbox.bookmarkResolutionAttempts(sandboxed: sandboxed) {
                XCTAssertTrue(options.contains(.withoutUI))
                XCTAssertTrue(options.contains(.withoutMounting))
            }
        }
    }

    func testFolderBookmarkStillRoundTripsOutsideTheSandbox() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("latent-sandbox-bookmark-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let reference = VimKeymap.FolderReference(
            id: UUID().uuidString.lowercased(),
            bookmarkData: try VimKeymap.makeBookmark(for: folder),
            lastKnownPath: VimKeymap.canonicalFolderURL(folder).path,
            resourceIdentity: nil,
            creationDate: nil,
            updatedAt: Date()
        )
        let resolved = try XCTUnwrap(VimKeymap.resolveFolderReference(reference))
        XCTAssertTrue(
            VimKeymap.pathsReferToSameFolder(resolved.url.path, VimKeymap.canonicalFolderURL(folder).path)
        )
    }
}
