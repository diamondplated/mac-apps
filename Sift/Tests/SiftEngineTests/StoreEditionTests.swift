import Foundation
import Testing
import TestSupport
import DuckDBKit
@testable import SiftCore
@testable import SiftEngine

// The Mac App Store edition of the engine: local files only, and no code downloaded after install.
//
// The App Store's review rules forbid an app fetching executable code, and DuckDB's `INSTALL` is
// exactly that. So the property every test here is really about is `networkInstalls` staying
// EMPTY: not "the download failed politely" but "the download was never asked for". The refusal
// sentences matter second, because they are what the person reads instead.
//
// A test process is never sandboxed (`theTestProcessIsNotSandboxed`), so the edition is passed in
// through `Session.init`'s seam. Nothing else is faked: the default hardening runs, the files are
// real, and no test here touches the network or needs an extension to be present or absent.

private func storeSession(home: String = TestTemp.path("store-home")) throws -> Session {
    try Session(home: home, keychainService: "unused-store-edition-tests", distribution: .appStore)
}

private func source(needing name: String) throws -> String {
    if name == "excel" { return siftCoreTestsFixture("book.xlsx") }
    let dir = TestTemp.dir("store-delta")
    try FileManager.default.createDirectory(
        atPath: (dir as NSString).appendingPathComponent("_delta_log"),
        withIntermediateDirectories: true)
    return dir
}

/// The message a throwing engine call refused with, or "" when it did not refuse at all.
private func refusal(_ body: () async throws -> Void) async -> SessionError? {
    do {
        try await body()
        return nil
    } catch let error as SessionError {
        return error
    } catch {
        Issue.record("Expected a SessionError, got \(error)")
        return nil
    }
}

// MARK: - nothing is downloaded

/// 🔴 A fresh store-edition engine has not asked DuckDB for a single extension: not an `INSTALL`,
/// and not even the `LOAD` the direct build tries at launch. The `LOAD` matters because it could
/// only succeed on a Mac that already had the file, which would make the edition's behaviour
/// depend on the machine.
@Test(.engineLifetime) func aStoreEditionEngineStartsWithoutAskingForAnyExtension() throws {
    let session = try storeSession()
    #expect(session.distribution == .appStore)
    #expect(session.database.networkInstalls.isEmpty)
    #expect(session.database.loadedExtensions.isEmpty)
    #expect(!session.allowRemoteAtLaunch)
}

/// A workbook and a Delta table are refused with a plain sentence and NO download request. The
/// request is what raises the app's "Download the extension?" prompt, and in this edition that
/// prompt could only ever fail.
@Test(.engineLifetime, arguments: ["excel", "delta"])
func theStoreEditionRefusesAFileThatNeedsAnExtensionAndOffersNoDownload(_ name: String) async throws {
    let session = try storeSession()
    let path = try source(needing: name)

    let error = try #require(
        await refusal { _ = try await session.openPath(path) },
        "the store edition opened a file that reads through a downloaded extension")
    #expect(error.extensionDownload == nil, "a download was offered that this edition may not perform")
    #expect(error.message == storeEditionExtensionRefusal(name))

    #expect(session.database.networkInstalls.isEmpty)
    #expect(session.database.loadedExtensions[name] == nil)
    #expect(await session.state().tables.isEmpty)
}

/// The public method the approval prompt calls is refused too. Nothing in the app can reach it in
/// this edition, which is the reason to test it: the guard must not depend on the caller.
@Test(.engineLifetime, arguments: ["excel", "delta"])
func theStoreEditionRefusesAnApprovedDownloadAsWell(_ name: String) async throws {
    let session = try storeSession()
    let request = ExtensionDownloadRequest(extensionName: name, sourcePath: try source(needing: name))

    let error = try #require(await refusal { try await session.downloadExtension(request) })
    #expect(error.message == storeEditionExtensionRefusal(name))
    #expect(session.database.networkInstalls.isEmpty)
}

@Test(.engineLifetime) func theStoreEditionInstallsNoExtensionOnRequest() async throws {
    let session = try storeSession()
    #expect(await session.installExtension("httpfs") == .unavailable(storeEditionNoRemoteSentence))
    #expect(await session.installExtension("azure") == .unavailable(storeEditionNoRemoteSentence))
    #expect(session.database.networkInstalls.isEmpty)
}

// MARK: - nothing remote

/// A URL is refused before anything else looks at it, with a sentence that does not send the
/// reader to a Connections screen this edition does not have.
@Test(.engineLifetime, arguments: [
    "https://example.invalid/a.csv", "s3://bucket/a.parquet", "https://example.invalid/book.xlsx",
])
func theStoreEditionRefusesAURLWithoutPointingAtConnections(_ url: String) async throws {
    let session = try storeSession()
    let error = try #require(await refusal { _ = try await session.openPath(url) })
    #expect(
        error.message.hasPrefix("This copy of Sift opens files on this Mac only, so it cannot open "),
        "\(error.message)")
    #expect(!error.message.contains("Connections"), "\(error.message)")
    #expect(!error.message.contains("relaunch"), "\(error.message)")
    #expect(error.extensionDownload == nil)
    #expect(session.database.networkInstalls.isEmpty)
}

@Test(.engineLifetime) func theStoreEditionCannotBeSwitchedToRemoteOrGivenAConnection() async throws {
    let session = try storeSession()

    let on = try #require(await refusal { _ = try await session.setAllowRemote(true) })
    #expect(on.message == storeEditionNoRemoteSentence)

    let spec = ConnectionSpec(kind: .azure, name: "acct", accountName: "acct", azureAuth: .credentialChain)
    let add = try #require(await refusal { _ = try await session.addConnection(spec, secret: nil) })
    #expect(add.message == storeEditionNoRemoteSentence)

    #expect(await session.connections().connections.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: session.connectionsPath),
            "a refused change still wrote the connections file")
    #expect(session.database.networkInstalls.isEmpty)
}

/// 🔴 A saved "remote on" does not carry into the store edition, and the file that says so is left
/// exactly as it was found. Without the first half the engine would ask for `httpfs` at launch,
/// and a `LOAD` that misses falls through to `INSTALL`. Without the second, one launch of this
/// edition would erase connections another copy saved.
@Test(.engineLifetime) func aSavedRemoteSwitchIsIgnoredByTheStoreEditionAndLeftOnDisk() async throws {
    let home = TestTemp.path("store-home-with-config")
    try FileManager.default.createDirectory(
        atPath: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let config = Session.connectionsPath(in: home)
    try Session.writeRemoteConfig(RemoteConfig(allowRemote: true), to: config)
    let saved = try Data(contentsOf: URL(fileURLWithPath: config))
    #expect(try Session.loadRemoteConfig(config).allowRemote, "the fixture did not save remote on")

    let session = try storeSession(home: home)
    #expect(!session.allowRemoteAtLaunch)
    #expect(session.database.networkInstalls.isEmpty)
    #expect(session.database.loadedExtensions.isEmpty)
    #expect(try Data(contentsOf: URL(fileURLWithPath: config)) == saved)
}

// MARK: - what still works

/// The edition is a narrowing, not a different product: an ordinary local file opens, pages and
/// exports exactly as before.
@Test(.engineLifetime) func theStoreEditionStillOpensAndExportsALocalFile() async throws {
    let session = try storeSession()
    let dir = TestTemp.dir("store-local")
    let table = try await session.openPath(try makeCSV(dir: dir, name: "orders.csv", rows: 30))
    #expect(await session.state().tables.map(\.name) == [table.name])

    let out = (dir as NSString).appendingPathComponent("orders_export.parquet")
    let result = try await session.export(table.name, dest: out, format: "parquet")
    #expect(result.bytes > 0)
    #expect(FileManager.default.fileExists(atPath: out))
}

// MARK: - export formats

/// Excel is the one format an extension writes, so it is the one the store edition does not offer.
/// The order of the rest is the engine's order, untouched.
@Test(.engineLifetime) func theStoreEditionOffersEveryExportFormatExceptExcel() {
    #expect(availableExportFormats(for: .direct) == exportFormats)
    #expect(
        availableExportFormats(for: .appStore).map(\.key) == ["parquet", "csv", "tsv", "json", "ndjson"])
}

/// …and the engine refuses the key for a caller that never read the menu, before it creates so
/// much as the destination's folder.
@Test(.engineLifetime) func theStoreEditionRefusesAnExcelExportBeforeTouchingTheDisk() async throws {
    let session = try storeSession()
    let dir = TestTemp.dir("store-export")
    let table = try await session.openPath(try makeCSV(dir: dir, name: "orders.csv", rows: 30))

    let nested = (dir as NSString).appendingPathComponent("not/made/yet")
    let out = (nested as NSString).appendingPathComponent("orders.xlsx")
    let error = try #require(
        await refusal { _ = try await session.export(table.name, dest: out, format: "xlsx") })
    #expect(error.message == "This copy of Sift cannot write Excel workbooks. Export as CSV instead.")
    #expect(!FileManager.default.fileExists(atPath: nested))
    #expect(session.database.networkInstalls.isEmpty)
}
