import DuckDBKit
import SiftCore
import SiftEngine
import SwiftUI

// The banner stack — `renderBanners`, plus the three things the web
// build had no way to say: a staging job that died, a sorted view that does not reach the end of
// the file, and a block the pump could not fetch.
//
// Every sentence in here is a *function*, and the views below only place them. That is not
// ceremony: a banner is the app's entire notification channel (there is no SSE and no toast on this
// branch), a `View`'s body cannot be tested, and every one of these strings has a number or a plural
// in it.

/// How long the copy will take, said as coarsely as the estimate deserves — or `nil` when there is
/// no estimate to say.
///
/// 🔴 **The estimate is a FLOOR, so this rounds UP and never down.** `SiftCore.shouldStage` computes
/// it as `sizeBytes / (250 MB/s)`, and that rate is its own comment's "measured CSV parse rate on an
/// M-series Mac" — i.e. an internal SSD, warm. A file on a spinning disk, an SMB share or any
/// network volume parses several times slower, so the number is the best case and nothing else.
/// Printing it to a tenth of a second ("about 12.4s") is a precision claim the estimator cannot
/// support, and whole seconds is the same claim one digit shorter. These steps are the honest resolution: a
/// 12.4-second guess and a 27-second guess are the same statement, and both of them are "half a
/// minute if the disk is slow".
///
/// Literal strings rather than a computed number of minutes, so no `NumberFormatter` is anywhere
/// near a sentence a user reads (see `groupDigits`).
func stagingDuration(estSeconds: Double) -> String? {
    guard estSeconds > 0 else { return nil }
    let steps: [(limit: Double, said: String)] = [
        (10, "10 seconds"), (30, "30 seconds"), (60, "a minute"), (120, "2 minutes"),
        (300, "5 minutes"), (600, "10 minutes"), (1800, "half an hour"),
    ]
    return steps.first { estSeconds <= $0.limit }?.said ?? "over half an hour"
}

/// The staging banner's sentence. A job that has not produced an estimate yet says so rather than
/// claiming a duration — the web's `est_seconds || "?"` said "about ?s", which reads as a broken
/// template rather than as "we do not know".
func stagingText(estSeconds: Double) -> String {
    let base = "Staging into native storage — the grid may be slower"
    guard let duration = stagingDuration(estSeconds: estSeconds) else { return base + " while it runs." }
    return base + " for about \(duration), longer on a slow or network disk."
}

/// Whether the free-text error is the same sentence the table's own block-failure row already
/// shows. A failed SQL run lands in both (the loader records it on the model and the console hands
/// it to the window), and drawing both put one red strip on screen twice.
func errorBannerRepeatsPageError(_ banner: String?, pageError: String?) -> Bool {
    guard let banner, let pageError else { return false }
    return banner == pageError
}

/// The §13a truncation sentence: what the sorted view reaches, out of what is there, and the way
/// out. `Table.sortTruncated` is when to show it.
///
/// Both numbers group through `SiftCore.groupDigits`, on the string, so a count never round-trips
/// through a `Double` on its way to a comma.
func sortTruncationText(rows: Int) -> String {
    "Sorted view reaches the first \(groupDigits(String(sortMaterializeMax))) rows of "
        + "\(groupDigits(String(rows))). Clear the sort to page the rest."
}

/// Missing optional file readers are normal until first use; that open offers consent.
/// Rejected names and remote-extension failures remain diagnostics.
func extensionsNeedingWarning(_ extensions: [String: ExtensionState]) -> [String: ExtensionState] {
    extensions.filter { name, state in
        if (name == "excel" || name == "delta"), case .unavailable = state { return false }
        return true
    }
}

/// The extension warnings: one row per *kind* of failure, empty when everything loaded.
///
/// 🔴 **Two rows, because `ExtensionState` is two different sentences.** `.unavailable` is the
/// user's problem and has a step they can take; `.rejectedName` means Sift asked DuckDB to load a
/// name its own injection guard threw out, which no download can help with. Rendering both as
/// "unavailable: <name>, run INSTALL <name>" — which is what the single boolean row did — sends a
/// user to install something that was never the problem.
///
/// 🔴 **Sorted.** The web iterated `Object.entries`, which is insertion-ordered; this reads a Swift
/// `Dictionary`, whose order is not stable *between runs of the same process*. Unsorted, the same
/// two missing extensions would name themselves in a different order each launch, and the sentence
/// would look like it was describing a changing situation.
///
/// 🔴 **No row tells anyone to run `INSTALL`.** The unavailable row used to end "Fix with one online
/// run of" and draw `INSTALL httpfs` in a keycap beside it, as a thing to paste. There was nowhere
/// to paste it: `INSTALL` is on the SQL box's refused list (`SiftCore/Guard.swift`), and the
/// DuckDB command line is a program most people reading this banner do not have, whose extensions
/// live in a folder keyed to its own version. The row now names the step Sift itself offers
/// (`missingExtensionAdvice`), and the tuple's `fix` is gone with the keycap.
func missingExtensionsBanner(_ extensions: [String: ExtensionState]) -> [String] {
    var rows: [String] = []

    // 🔴 DuckDB's own first line travels with the name. Without it the banner can only say
    // "unavailable", and "run INSTALL delta" is the wrong advice for a machine that is simply
    // offline — which is the single most likely reason to be reading this banner at all.
    let unavailable = extensions
        .compactMap { name, state -> (name: String, why: String)? in
            guard case .unavailable(let why) = state else { return nil }
            return (name, why)
        }
        .sorted { $0.name < $1.name }
    if !unavailable.isEmpty {
        let several = unavailable.count > 1
        rows.append(
            "DuckDB extension\(several ? "s" : "") unavailable: "
                + unavailable.map { "\($0.name) (\($0.why))" }.joined(separator: ", ")
                + ". Sources that need \(several ? "them" : "it") will be refused rather than read "
                + "incorrectly. " + missingExtensionAdvice(unavailable.map { $0.name }))
    }

    let rejected = extensions.filter { $0.value == .rejectedName }.keys.sorted()
    if !rejected.isEmpty {
        rows.append(
            "Sift bug — report it: Sift asked DuckDB for "
                + "\(rejected.count > 1 ? "extension names it cannot use" : "an extension name it cannot use") "
                + "(\(rejected.joined(separator: ", "))). Nothing you install will fix this.")
    }
    return rows
}

/// What to do about extensions DuckDB could not load, in sentences the reader can act on from
/// inside Sift.
///
/// Two kinds of extension, because Sift fetches them at two different moments:
///
/// - `excel` and `delta` read FILES, and Sift asks before downloading either, at the moment a file
///   that needs one is opened (`Session.requireFileExtension`). The step is to open the file again.
///   `extensionsNeedingWarning` keeps these two out of the app's banner for exactly that reason, so
///   this sentence is here for a caller that did not filter, and so the function is total.
/// - Everything else is a remote reader (`httpfs`, `azure`). Sift asks for it at launch when
///   remote sources are on, and again every time a remote source is opened
///   (`Session.checkRemoteExtension`), so the step is to get back online and open the source
///   again. "Turn remote sources on" would be the wrong sentence: this row only exists because
///   they already are. The sentence does not count: "it" is the source, not the extension.
///
/// Both sentences when both kinds are missing, remote first: it is the kind the app's own banner
/// can actually be showing.
func missingExtensionAdvice(_ names: [String]) -> String {
    let asked = names.filter { $0 == "excel" || $0 == "delta" }
    let remote = names.filter { $0 != "excel" && $0 != "delta" }
    var advice: [String] = []
    if !remote.isEmpty {
        advice.append(
            "Sift retries the download whenever you open a remote source, so check your connection "
                + "and open it again.")
    }
    if !asked.isEmpty {
        advice.append(
            "Open the file again and Sift will offer to download "
                + "\(asked.count > 1 ? "them" : "it").")
    }
    return advice.joined(separator: " ")
}

// MARK: - the two escape hatches

/// The way out of a mis-sniffed file, for the note that names it.
///
/// `Session.openPath(nullPadding:skipPreamble:)` has had both since it was written and they are
/// ALTERNATIVES rather than options that combine (pinning `skip` is what defeats `null_padding` —
/// measured, and `openPath` throws on the pair), which is exactly the shape of an enum with two
/// cases rather than two booleans on a button.
public enum ReopenFix: Equatable, Sendable {
    /// `SiftCore.raggedCollapseNote` — the rows carry inconsistent field counts, so the sniffer
    /// settled on a delimiter the file does not contain and the whole file read as one column.
    case nullPadding
    /// `SiftCore.preambleNote` — the sniffer threw the file's own data away as a preamble and
    /// landed on a header matching no rows at all.
    case keepAllLines

    /// What the button says. The verb is the note's own: it ends "— re-open with null padding to
    /// see all 5" / "— re-open without skipping to see them", and a button that said something else
    /// would read as a second, different offer.
    public var title: String {
        switch self {
        case .nullPadding: return "Re-open with Null Padding"
        case .keepAllLines: return "Re-open Keeping All Lines"
        }
    }
}

/// Which fix this note is the note for, or `nil` for every other note.
///
/// 🔴 **Matched by REPRODUCING the note, not by reading words out of it.** `Table.notes` is a flat
/// `[String]`: the sheet note, the folder note, the Delta note and these two all arrive in the same
/// array with nothing on them to say which is which. So the only honest question is "is this string
/// the one `raggedCollapseNote` would produce for THIS table's spec", and the answer comes from
/// calling it. A `note.contains("null padding")` would fire on any future note that mentions the
/// phrase, would offer a null-padded re-open on a table whose spec never collapsed, and would stop
/// firing silently the day the sentence is reworded — which is precisely the failure that leaves an
/// instruction on screen with nothing behind it.
public func reopenFix(for note: String, spec: SourceSpec) -> ReopenFix? {
    if note == raggedCollapseNote(spec) { return .nullPadding }
    if note == preambleNote(spec) { return .keepAllLines }
    return nil
}

// MARK: - the stack

/// Everything the app has to say about the active table, stacked above the grid.
///
/// Order is the web's, and it is a priority order rather than a chronological one: the job that is
/// running now, then the job that failed, then what the file itself needs said about it, then what
/// this *view* of the file cannot reach, then what the engine cannot do at all, and last the one
/// free-text slots: a notice about something that worked, then the error.
public struct BannerStack: View {
    private let state: AppState

    public init(state: AppState) {
        self.state = state
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let table = state.active {
                tableBanners(table)
            }
            // Indexed for the same reason the notes loop below is: these are plain strings with
            // nothing on them to be identified by.
            ForEach(
                Array(missingExtensionsBanner(extensionsNeedingWarning(state.currentExtensions)).enumerated()), id: \.offset
            ) { _, row in
                BannerRow(.warning) {
                    Text(row).textSelection(.enabled)
                }
            }
            // What the last action has to say when it WORKED. Azure, the same tint the file's own
            // notes use, and never the red below — see `AppState.notice`.
            if let notice = state.notice {
                BannerRow(.info) {
                    Text(notice).textSelection(.enabled)
                    Spacer(minLength: 12)
                    Button("Dismiss") { state.notice = nil }
                }
            }
            // The one free-text slot: whatever the last user action threw. Dismissible because
            // nothing else clears it — it is not derived from any state that changes on its own.
            if let banner = state.banner, !errorBannerRepeatsPageError(banner, pageError: activePageError) {
                BannerRow(.error) {
                    Text(banner).textSelection(.enabled)
                    Spacer(minLength: 12)
                    Button("Dismiss") { state.banner = nil }
                }
            }
        }
        .siftAnimation(value: visibleCount)
    }

    /// The active table's block failure, the sentence its own banner row shows.
    private var activePageError: String? {
        guard let table = state.active else { return nil }
        return state.model(for: table.name)?.pageError
    }

    /// How many rows are showing, so the stack eases as one appears or goes.
    private var visibleCount: Int {
        var count = missingExtensionsBanner(extensionsNeedingWarning(state.currentExtensions)).count
        if let banner = state.banner, !errorBannerRepeatsPageError(banner, pageError: activePageError) {
            count += 1
        }
        if state.notice != nil { count += 1 }
        if let table = state.active {
            count += table.notes.count
            if table.staging != nil { count += 1 }
            if table.stagingError != nil { count += 1 }
            if table.sortTruncated { count += 1 }
            if state.model(for: table.name)?.pageError != nil { count += 1 }
        }
        return count
    }

    @ViewBuilder
    private func tableBanners(_ table: SiftEngine.Table) -> some View {
        if let staging = table.staging {
            BannerRow(.warning) {
                Text(stagingText(estSeconds: staging.estSeconds))
                // 🔴 Indeterminate, like the busy overlay's — and for the same reason, which this
                // banner spent its whole life claiming was not true of it. A determinate
                // `ProgressView(value: staging.pct)` stood here; `pct` was written once, as `0`,
                // and never again, so the bar rendered empty for the entire life of every job.
                // There is no number to put here (see `StagingProgress`), so there is no bar.
                ProgressView()
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .scaleEffect(0.7)
                    .frame(width: 16)
                Spacer(minLength: 12)
                Button("Cancel") {
                    // Through AppState, not straight at the session: the engine answers `false`
                    // for a cancel that cannot land, and that answer must reach the user.
                    Task { await state.cancelStaging(staging.jobID) }
                }
                .controlSize(.small)
            }
        }
        // A background copy that died has nowhere else to go: Python emitted an SSE error and there
        // is no SSE, so without this the table silently stays unstaged forever. A *cancelled* job
        // leaves this nil — the user asked for that one (see `Table.stagingError`).
        if let failure = table.stagingError {
            BannerRow(.warning) { Text(failure).textSelection(.enabled) }
        }
        // Indexed rather than `id: \.self`: two notes are just strings and a file that produced the
        // same note twice would collide into one row.
        ForEach(Array(table.notes.enumerated()), id: \.offset) { _, note in
            BannerRow(.info) {
                Text(note)
                // 🔴 The note ends by telling the user to re-open the file a particular way. This
                // is the first thing in the window that can actually do it — and it appears ONLY on
                // the note that names it, which is what `reopenFix` decides. A file with a sheet
                // note and a ragged note shows one button, beside the sentence it answers.
                if let fix = reopenFix(for: note, spec: table.spec) {
                    Spacer(minLength: 12)
                    Button(fix.title) { Task { await state.reopen(table, with: fix) } }
                        .controlSize(.small)
                }
            }
        }
        if table.sortTruncated, let rows = table.displayRows {
            BannerRow(.warning) { Text(sortTruncationText(rows: rows)) }
        }
        if let model = state.model(for: table.name), let failure = model.pageError {
            BannerRow(.error) {
                Text(failure).textSelection(.enabled)
                Spacer(minLength: 12)
                Button("Dismiss") {
                    // A failed query reaches the window twice, as this row and as the free-text
                    // error, and only this row is drawn while they match: dismissing it takes both.
                    if errorBannerRepeatsPageError(state.banner, pageError: failure) { state.banner = nil }
                    model.pageError = nil
                }
            }
        }
    }
}

// MARK: - one banner

/// `.banner`: a rounded tinted strip, inset from the pane's edges.
///
/// The three tints are the same three the inspector's missing bars use — amber, azure, red — so a
/// colour means the same thing in both places.
enum BannerKind {
    case warning
    case info
    case error

    // 🔴 **EXPLICIT sRGB, not system colours, and not a wash over `windowBackgroundColor`.**
    //
    // The banner is the only surface in this app that carries a CONTRAST GUARANTEE — it is the
    // whole notification channel (no SSE, no toast), and `AppearanceTests` asserts a floor on it.
    // A guarantee computed from colours the OS supplies is a guarantee about the OS you measured on.
    //
    // MEASURED, and this is the second time these numbers moved. The first version drew
    // `systemOrange` text on a 14 % `systemOrange` wash and read **2.09 : 1** in light appearance.
    // The fix derived the ink from the system hue and measured 4.70 / 6.24 / 6.37 light and
    // 5.68 / 4.24 / 3.95 dark — on THIS Mac. CI, on macOS 15, measured the same code at
    // **3.84 / 3.03 / 3.28** and went red against those very floors. macOS 26 changed the system
    // palette (`systemOrange` light is `(255,141,40)` here, `windowBackgroundColor` light is pure
    // white; neither is true on 15), so a fix calibrated here is calibrated on the outlier — and the
    // runner is the floor we actually ship to.
    //
    // BOTH halves have to be pinned, not just the ink. The strip was `hue.opacity(0.14)` over
    // `windowBackgroundColor`, so 86 % of it was an OS colour: pinning the text alone leaves the
    // ratio drifting with the ground underneath it. So the strip is an opaque explicit fill and the
    // text is an explicit ink, per appearance, and the contrast between them is arithmetic over two
    // constants — the same number on every macOS, by construction.
    //
    // The values are exactly what this Mac resolved before the change, so the rendered result here
    // is unchanged and every other Mac now matches it rather than drifting from it.
    //
    // The cost, stated rather than hidden: these no longer follow the system's Increase Contrast
    // variants. That is a real trade, and it is the right way round — following the OS is what
    // produced 2.09 : 1 and then 3.03 : 1, while these clear WCAG AA in both appearances on every
    // version.
    //
    // ponytail: three hand-checked pairs, because there are exactly three kinds. If a fourth is ever
    // added, `theBannerInkIsReadableOnItsOwnStripInBothAppearances` is what sizes its ink.

    /// The strip's fill and the text on it, for light and for dark.
    private var palette: (lightFill: NSColor, lightInk: NSColor, darkFill: NSColor, darkInk: NSColor) {
        switch self {
        case .warning:
            return (Self.srgb(255, 239, 225), Self.srgb(165, 89, 22),
                    Self.srgb(62, 46, 33), Self.srgb(255, 146, 48))
        case .info:
            return (Self.srgb(219, 238, 255), Self.srgb(0, 86, 165),
                    Self.srgb(26, 46, 62), Self.srgb(0, 145, 255))
        case .error:
            return (Self.srgb(255, 227, 228), Self.srgb(165, 33, 35),
                    Self.srgb(62, 35, 35), Self.srgb(255, 66, 69))
        }
    }

    /// The rounded strip behind the row. Opaque: a 14 % wash is 86 % of whatever is underneath.
    var fill: Color { Color(nsColor: Self.dynamic(palette.lightFill, palette.darkFill)) }

    /// The text on that strip.
    var ink: Color { Color(nsColor: Self.dynamic(palette.lightInk, palette.darkInk)) }

    private static func srgb(_ r: Int, _ g: Int, _ b: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
    }

    /// Still dynamic, so a light↔dark switch is followed live — it is only the OS's *palette* that
    /// is no longer in the loop.
    private static func dynamic(_ light: NSColor, _ dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }
}

struct BannerRow<Content: View>: View {
    private let kind: BannerKind
    private let content: Content

    init(_ kind: BannerKind, @ViewBuilder content: () -> Content) {
        self.kind = kind
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 9) { content }
            .font(.siftCaption)
            .foregroundStyle(kind.ink)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Opaque `fill`, not a translucent wash: 86 % of a 14 % wash is `windowBackgroundColor`,
            // which is a different colour on every macOS — and the ratio between this strip and the
            // text on it is something `AppearanceTests` guarantees. See `BannerKind`.
            .background(kind.fill, in: RoundedRectangle.sift())
            .padding(EdgeInsets(top: 6, leading: 10, bottom: 0, trailing: 10))
            .transition(.opacity.combined(with: .move(edge: .top)))
    }
}
