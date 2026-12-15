import AppKit
import Foundation
import SiftCore
import SiftEngine
import SwiftUI

// Export. Ported from `showExport`.
//
// The engine's `export` is the only thing Sift ever writes, and Export.swift's header spells the
// three rules holding that trust boundary. NOTHING HERE MAY WEAKEN THEM: this sheet collects a
// destination string, a format KEY and a boolean, and hands all three to the engine. It builds no
// SQL, and it does not pre-check whether the destination exists — claiming the name IS the check
// (rule 3), and a check up here would only reintroduce the check-then-write race the engine went
// out of its way to close.
//
// 🔴 **`SiftEngine.exportFormats` is the authority on the keys, the order and the extensions.**
// It is a `public let [ExportFormat]` and it is ORDERED on purpose — both shipping menus list the
// six in exactly that order, and a `Dictionary` would shuffle them between launches. SiftUI adds
// the six display labels and NOTHING else; do not declare a second format table here.
//
// 🔴 `ExportFormat` is `Sendable, Equatable` but NOT `Hashable` or `Identifiable`, so the picker's
// selection binds to the `String` key and the `ForEach` is `id: \.key`. Tagging by the struct does
// not compile, and the error does not say why.

// MARK: - the six labels

/// The menu label for one export format key. The engine has no business owning these — see
/// CellGlyph.swift's header for which way each kind of string travels. Ported from the AppKit
/// sidebar's `exportFormats` (`shell/Sources/Sift/SidebarViewController.swift`).
///
/// The `default` is unreachable through the UI, which only ever iterates `exportFormats` — and
/// `everyFormatTheEngineOffersHasALabel` in SheetsTests is what keeps it that way when a seventh
/// format is added to the engine.
public func exportLabel(forKey key: String) -> String {
    switch key {
    case "parquet": return "Parquet (zstd)"
    case "csv": return "CSV"
    case "tsv": return "TSV"
    case "json": return "JSON (array)"
    case "ndjson": return "NDJSON (lines)"
    case "xlsx": return "Excel"
    default: return key
    }
}

// MARK: - the destination

/// `<source dir>/<table>_export.parquet` — the web's
/// `t.path.replace(/\/[^/]*$/, "") + "/" + t.table + "_export.parquet"`.
public func defaultExportDestination(sourcePath: String, table: String) -> String {
    let directory = (sourcePath as NSString).deletingLastPathComponent
    return (directory as NSString).appendingPathComponent("\(table)_export.parquet")
}

/// Swap the destination's trailing extension for the chosen format's. Ports the web's
/// `value.replace(/\.[a-z0-9]+$/i, "." + ext)`, including the part that looks like an oversight and
/// is not: a destination with no trailing extension is left ALONE rather than having one appended.
/// The user typed that, and silently renaming the file they named is not this sheet's call.
public func retargetExtension(_ dest: String, to ext: String) -> String {
    guard let dot = dest.lastIndex(of: ".") else { return dest }
    let suffix = dest[dest.index(after: dot)...]
    guard !suffix.isEmpty, suffix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
    else { return dest }
    return dest[..<dot] + "." + ext
}

/// `Wrote 1.5 MB to /data/orders_export.parquet in 12.3 ms`.
///
/// `String(format: "%.1f")`, matching every other timing this branch prints (Verification.swift's
/// line renderer) and never a `NumberFormatter`.
public func exportToast(_ result: ExportResult) -> String {
    exportToast(result, at: result.dest)
}

/// The same sentence, naming where the file ENDED UP rather than where the engine wrote it. The
/// Mac App Store edition writes to a staging file first (`ExportSheet.runThroughSavePanel`), and
/// a toast naming that would send the reader to a temporary folder that is already gone.
public func exportToast(_ result: ExportResult, at path: String) -> String {
    "Wrote \(humanBytes(result.bytes)) to \(path) in "
        + String(format: "%.1f", result.milliseconds) + " ms"
}

// MARK: - the Mac App Store edition's export
//
// 🔴 The sandbox lets an app write only where the person pointed in a save panel, and the grant is
// for THAT path and nothing beside it. The engine's export cannot be aimed straight at it: DuckDB's
// COPY is free to write a sibling temporary file and rename it into place, and a sibling is exactly
// what the grant does not cover. So the store edition exports in two steps: the engine writes into
// the app's own temporary folder, which is always writable, and `installExport` moves the finished
// file to the path the panel returned. Rule 3 of Export.swift (never silently replace a file) is
// kept by the panel itself, which asks before it returns a path that already exists.

/// The file name the save panel starts with: `<table>_export.<ext>`, the same stem
/// `defaultExportDestination` gives the direct build's path box.
public func exportFileName(table: String, ext: String) -> String {
    "\(table)_export.\(ext)"
}

/// A fresh staging path for one export: `<temporary>/sift-export-<uuid>/<fileName>`.
///
/// Its own directory per export, so two exports of the same name cannot meet, and so
/// `discardStagedExport` removes a folder this code created rather than a file it has to trust the
/// name of. The file keeps the destination's name because DuckDB reads nothing from it but the
/// engine's own messages do quote it.
public func stagedExportURL(fileName: String, in temporary: URL) -> URL {
    temporary
        .appendingPathComponent("sift-export-\(UUID().uuidString)", isDirectory: true)
        .appendingPathComponent(fileName, isDirectory: false)
}

/// Put a finished export where the person asked for it, replacing what is there.
///
/// Replacing is the caller's decision and by this point it has been made: the save panel asked
/// "Replace?" before it returned this destination. Remove-then-move rather than
/// `replaceItemAt`, which wants a scratch directory beside the destination and the sandbox grant
/// covers the one path only.
public func installExport(from staged: URL, to destination: URL) throws {
    let files = FileManager.default
    if files.fileExists(atPath: destination.path) {
        try files.removeItem(at: destination)
    }
    try files.moveItem(at: staged, to: destination)
}

/// Remove one export's staging directory, whether or not the export got as far as creating it.
///
/// Failure is ignored on purpose and that is not a swallowed error: the directory is under the
/// temporary folder, which the system empties without being asked, and there is nothing the
/// person could do about a sentence saying a scratch folder outlived its export.
public func discardStagedExport(_ staged: URL) {
    let directory = staged.deletingLastPathComponent()
    guard FileManager.default.fileExists(atPath: directory.path) else { return }
    do {
        try FileManager.default.removeItem(at: directory)
    } catch {
        return
    }
}

// MARK: - the sheet

/// Write the current result to disk.
public struct ExportSheet: View {
    private let session: Session
    private let table: SiftEngine.Table
    private let onExported: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var dest: String
    @State private var formatKey = "parquet"
    @State private var overwrite = false
    @State private var running = false
    @State private var error: String?

    /// True in the Mac App Store edition: the destination comes from a save panel, never from a
    /// typed path. See the "Mac App Store edition's export" section above.
    private var usesSavePanel: Bool { session.distribution.writesOnlyWherePanelSays }
    private var formats: [ExportFormat] { availableExportFormats(for: session.distribution) }

    /// `onExported` receives the toast sentence. The banner lives on `AppState`, which this sheet
    /// deliberately does not reach into — the presenting view owns that seam.
    public init(
        session: Session, table: SiftEngine.Table, onExported: @escaping (String) -> Void
    ) {
        self.session = session
        self.table = table
        self.onExported = onExported
        _dest = State(
            initialValue: defaultExportDestination(
                sourcePath: table.spec.key.path, table: table.name))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Export current result").font(.siftTitle)
            Text(
                """
                Writes what the grid is showing — filters, sort, or your SQL — using DuckDB's \
                COPY. The only thing Sift ever writes.
                """
            )
            .font(.siftLabel)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            if !usesSavePanel {
                TextField("destination", text: $dest)
                    .textFieldStyle(.roundedBorder)
                    .font(.siftLabelMono)
            }

            HStack {
                Picker("", selection: $formatKey) {
                    ForEach(formats, id: \.key) { format in
                        Text(exportLabel(forKey: format.key)).tag(format.key)
                    }
                }
                .labelsHidden()
                .frame(width: 170)
                .onChange(of: formatKey) { _, key in
                    guard let format = exportFormat(named: key) else { return }
                    dest = retargetExtension(dest, to: format.ext)
                }
                // The save panel asks about replacing a file itself, so the toggle would be a
                // second answer to a question that is about to be put properly.
                if !usesSavePanel {
                    Toggle("overwrite if it exists", isOn: $overwrite).font(.siftLabel)
                }
                Spacer()
            }

            if let error {
                // One clean sentence from the engine, shown as itself. The sheet STAYS OPEN on a
                // failure (the web build's behaviour too) so the destination can be fixed and
                // retried without retyping it.
                Text(error).foregroundStyle(.red).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                // The ellipsis is the platform's own signal that another question follows, which
                // in the store edition it does: where to put the file.
                Button(usesSavePanel ? "Export\u{2026}" : "Export") {
                    Task {
                        if usesSavePanel { await runThroughSavePanel() } else { await run() }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(running || (!usesSavePanel && dest.isEmpty))
            }
        }
        .padding(16)
        .frame(width: 520)
    }

    /// The Mac App Store edition's export: ask where, write to staging, move into place.
    ///
    /// Cancelling the panel leaves the sheet open and says nothing, like cancelling any panel.
    @MainActor
    private func runThroughSavePanel() async {
        guard let format = exportFormat(named: formatKey) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = exportFileName(table: table.name, ext: format.ext)
        // Start beside the source, where the direct build's path box starts. A merged table has
        // no file behind it, and then the panel opens wherever it last was.
        let source = table.spec.key.path
        if !source.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: source).deletingLastPathComponent()
        }
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }

        running = true
        defer { running = false }
        let staged = stagedExportURL(
            fileName: destination.lastPathComponent, in: FileManager.default.temporaryDirectory)
        defer { discardStagedExport(staged) }
        do {
            // `overwrite: true` is about the staging file, which is this call's own and brand new.
            let result = try await session.export(
                table.name, dest: staged.path, format: formatKey, overwrite: true)
            try installExport(from: staged, to: destination)
            onExported(exportToast(result, at: destination.path))
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func run() async {
        running = true
        defer { running = false }
        do {
            let result = try await session.export(
                table.name, dest: dest, format: formatKey, overwrite: overwrite)
            onExported(exportToast(result))
            dismiss()
        } catch {
            // 🔴 `localizedDescription`, and the same in the other four sheets — they all used to
            // interpolate the error instead, while the other eleven files in `SiftUI` did not. For
            // `DuckDBError` the two differ: `description` is the full multi-line parser dump,
            // `errorDescription` is its first line capped at 400 characters. Inert today only
            // because `Session` wraps every DuckDB failure into a `SessionError` at its public
            // boundary — one missed throw site and the sheets print the dump while the banner
            // prints the sentence. That exact bug class was already fixed once at that boundary.
            self.error = error.localizedDescription
        }
    }
}
