import Foundation
import SiftCore
import Testing
import TestSupport
@testable import SiftEngine
@testable import SiftUI

// The Mac App Store edition of the window. The engine's half is `SiftEngineTests/StoreEditionTests`;
// this is the half a person sees: no way into a screen whose every control would be refused, a
// workbook refused at once instead of after a sheet picker, and an export that goes through a
// save panel because the sandbox lets the app write nowhere else.

@MainActor
private func storeState() throws -> AppState {
    AppState(
        session: try Session(
            home: tempHome(), keychainService: "unused-store-edition-ui-tests", distribution: .appStore))
}

/// Tests/SiftCoreTests/Fixtures/book.xlsx, found from this file's own compile-time path.
private func workbookFixture() -> String {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("SiftCoreTests/Fixtures/book.xlsx").path
}

// MARK: - no way into remote sources

@MainActor
@Test(.engineLifetime) func theStoreEditionOffersNoWayIntoConnectionsOrOpenLocation() throws {
    let state = try storeState()
    #expect(!state.offersRemoteSources)

    // The menu items and the sidebar button are not drawn, and the methods behind them hold the
    // same line for a caller that did not come through either.
    state.presentConnections()
    #expect(state.modalSheet == nil)
    state.presentOpenLocation()
    #expect(state.modalSheet == nil)
}

@MainActor
@Test(.engineLifetime) func theDirectBuildStillOffersBoth() throws {
    let state = AppState(session: try Session(home: tempHome()))
    #expect(state.offersRemoteSources)

    state.presentConnections()
    #expect(state.modalSheet == .connections)
    state.presentOpenLocation()
    #expect(state.modalSheet == .openLocation)
}

// MARK: - a workbook

/// 🔴 Refused at once, in the banner, with no sheet picker and no download prompt first. The picker
/// would list the sheets and take an answer before the engine said no, and the prompt would offer
/// a download this edition may not perform.
@MainActor
@Test(.engineLifetime) func theStoreEditionRefusesAWorkbookWithoutAskingWhichSheet() async throws {
    let state = try storeState()
    await state.open(paths: [workbookFixture()])

    #expect(state.modalSheet == nil, "the sheet picker came up for a workbook that cannot be opened")
    #expect(state.extensionDownloadPrompt == nil, "a download was offered that cannot be performed")
    #expect(state.banner == storeEditionExtensionRefusal("excel"))
    #expect(state.tables.isEmpty)
}

// MARK: - what the window says it opens

@Test(.engineLifetime) func theStoreEditionNamesOnlyTheFormatsItCanOpen() {
    #expect(openableFormatsLine(.direct) == "CSV, Parquet, JSON, Excel, Delta, or a folder")
    #expect(openableFormatsLine(.appStore) == "CSV, Parquet, JSON, or a folder")
    #expect(openPanelMessage(.direct) == "Pick files, a folder of parquet, or a Delta table")
    #expect(openPanelMessage(.appStore) == "Pick files, or a folder of parquet")
    #expect(exportToolbarHelp(.direct) == "Write the open table out as CSV, Parquet, JSON or XLSX")
    #expect(exportToolbarHelp(.appStore) == "Write the open table out as CSV, Parquet or JSON")
}

// MARK: - export through the save panel

@Test(.engineLifetime) func theSavePanelStartsWithTheTablesNameAndTheFormatsExtension() {
    #expect(exportFileName(table: "orders", ext: "parquet") == "orders_export.parquet")
    #expect(exportFileName(table: "orders", ext: "csv") == "orders_export.csv")
}

/// The toast names where the file ended up, never the staging path the engine wrote to.
@Test(.engineLifetime) func theStoreEditionsToastNamesTheDestinationNotTheStagingFile() {
    let result = ExportResult(
        dest: "/private/var/folders/xx/T/sift-export-1/orders_export.csv", format: "csv",
        bytes: 1_572_864, milliseconds: 12.34)
    #expect(
        exportToast(result, at: "/Users/a/Desktop/orders_export.csv")
            == "Wrote 1.5 MB to /Users/a/Desktop/orders_export.csv in 12.3 ms")
    // The direct build's sentence is the same function with the engine's own path.
    #expect(exportToast(result) == exportToast(result, at: result.dest))
}

/// Each export stages in a directory of its own, under the folder it was given, keeping the name
/// the person chose.
@Test(.engineLifetime) func everyExportStagesInItsOwnDirectory() {
    let temporary = tempDir("store-staging")
    let first = stagedExportURL(fileName: "orders_export.csv", in: temporary)
    let second = stagedExportURL(fileName: "orders_export.csv", in: temporary)

    #expect(first.lastPathComponent == "orders_export.csv")
    #expect(first.deletingLastPathComponent().lastPathComponent.hasPrefix("sift-export-"))
    #expect(first.deletingLastPathComponent().deletingLastPathComponent().path == temporary.path)
    #expect(first != second, "two exports of the same name would have met in staging")
}

/// The whole store-edition export, minus the panel: the engine writes to staging, the file is
/// moved to the destination, and staging is gone afterwards.
@MainActor
@Test(.engineLifetime) func aStagedExportLandsAtTheDestinationAndLeavesNoStagingBehind() async throws {
    let state = try storeState()
    let dir = tempDir("store-export")
    await state.open(path: try makeCSV(in: dir, name: "orders.csv", rows: 12))
    let table = try #require(state.activeName)

    let destination = dir.appendingPathComponent("picked.csv")
    let staged = stagedExportURL(fileName: destination.lastPathComponent, in: tempDir("store-tmp"))
    let result = try await state.session.export(
        table, dest: staged.path, format: "csv", overwrite: true)
    #expect(result.bytes > 0)

    try installExport(from: staged, to: destination)
    discardStagedExport(staged)

    let written = try String(contentsOf: destination, encoding: .utf8)
    #expect(written.hasPrefix("id,label,note\n"), "\(written.prefix(40))")
    #expect(written.split(separator: "\n").count == 13)
    #expect(!FileManager.default.fileExists(atPath: staged.deletingLastPathComponent().path))
}

/// The save panel has already asked "Replace?" by the time a destination comes back, so an
/// existing file there is replaced, whole, by the new export.
@Test(.engineLifetime) func installingAnExportReplacesTheFileThePanelAgreedToReplace() throws {
    let dir = tempDir("store-replace")
    let destination = dir.appendingPathComponent("orders.csv")
    try "old contents that are longer than the new ones\n".write(
        to: destination, atomically: true, encoding: .utf8)
    let staged = stagedExportURL(fileName: "orders.csv", in: dir)
    try FileManager.default.createDirectory(
        at: staged.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "new\n".write(to: staged, atomically: true, encoding: .utf8)

    try installExport(from: staged, to: destination)
    #expect(try String(contentsOf: destination, encoding: .utf8) == "new\n")
    #expect(!FileManager.default.fileExists(atPath: staged.path), "the staged file was copied, not moved")
}

/// A failed or cancelled export may never have created its staging directory. Discarding it is
/// still safe, and never removes anything but the directory this export was given.
@Test(.engineLifetime) func discardingStagingThatWasNeverCreatedDoesNothing() throws {
    let temporary = tempDir("store-discard")
    let keep = temporary.appendingPathComponent("keep.txt")
    try "keep".write(to: keep, atomically: true, encoding: .utf8)

    discardStagedExport(stagedExportURL(fileName: "orders.csv", in: temporary))
    #expect(FileManager.default.fileExists(atPath: keep.path))
    #expect(FileManager.default.fileExists(atPath: temporary.path))
}
