import Foundation
import SiftCore

/// Where the prompter keeps its four facts between launches: the three calls it makes on
/// `UserDefaults`, as a protocol, so a test can hand it a dictionary.
///
/// A seam and not a convenience. A test that built its own `UserDefaults` suite would leave a
/// preferences file behind on the Mac that runs CI for every run, and this package has paid for
/// that kind of leak before (see `Tests/TestSupport/TestTemp`).
public protocol ReviewPromptStorage: AnyObject {
    func object(forKey defaultName: String) -> Any?
    func set(_ value: Any?, forKey defaultName: String)
    func removeObject(forKey defaultName: String)
}

extension UserDefaults: ReviewPromptStorage {}

/// Counts opened files and puts the App Store rating question once. The decision is
/// `shouldAskForReview` in `SiftCore`; this is the part that remembers between launches and holds
/// the closure that reaches StoreKit.
///
/// 🔴 **The direct build writes nothing.** It can never ask (`shouldAskForReview` refuses it), so
/// counting there would be a preference file kept for no reason on every Mac that built Sift from
/// source. Every method returns before touching `defaults` unless this is the store edition.
@MainActor
public final class ReviewPrompter {
    /// The keys in the app's own defaults. Spelled out and pinned by a test: renaming one forgets
    /// that the question was already put, and Sift would ask a second time.
    enum Key {
        static let opens = "reviewPrompt.opens"
        static let firstDay = "reviewPrompt.firstDay"
        static let sawALaterDay = "reviewPrompt.sawALaterDay"
        static let asked = "reviewPrompt.asked"
    }

    private let defaults: any ReviewPromptStorage
    private let distribution: Distribution
    private let calendar: Calendar
    private let now: () -> Date

    /// What asks. Set by the window once it is on screen (`asksForReviews(through:)`), because
    /// StoreKit's request comes from the SwiftUI environment. While it is nil nothing is asked AND
    /// nothing is marked as asked, so a moment that arrives before the window does is not spent.
    public var ask: (@MainActor () -> Void)?

    public init(
        defaults: any ReviewPromptStorage, distribution: Distribution, calendar: Calendar = .current,
        now: @escaping () -> Date = { Date() }
    ) {
        self.defaults = defaults
        self.distribution = distribution
        self.calendar = calendar
        self.now = now
    }

    /// A file opened successfully.
    public func fileOpened() {
        guard distribution == .appStore else { return }
        var record = load()
        record.countOpen(at: now(), calendar: calendar)
        save(record)
        askIfDue(record, at: .opened)
    }

    /// The last open table was closed by the person, so the window is empty.
    public func windowEmptied() {
        guard distribution == .appStore else { return }
        askIfDue(load(), at: .windowEmptied)
    }

    private func askIfDue(_ record: ReviewPromptRecord, at moment: ReviewPromptMoment) {
        guard shouldAskForReview(record, at: moment, distribution: distribution), let ask else { return }
        // Marked BEFORE asking: if the request itself ever traps or re-enters, the worst outcome
        // is a question that was never seen, not one that is put on every launch.
        var asked = record
        asked.asked = true
        save(asked)
        ask()
    }

    var record: ReviewPromptRecord { load() }

    private func load() -> ReviewPromptRecord {
        // The day is nil when it was never written, and never 0: 0 is a real moment (1 January
        // 2001) that every later day would count as "a later day" than.
        let day = (defaults.object(forKey: Key.firstDay) as? Double)
            .map { Date(timeIntervalSinceReferenceDate: $0) }
        return ReviewPromptRecord(
            opens: defaults.object(forKey: Key.opens) as? Int ?? 0,
            firstDay: day,
            sawALaterDay: defaults.object(forKey: Key.sawALaterDay) as? Bool ?? false,
            asked: defaults.object(forKey: Key.asked) as? Bool ?? false)
    }

    private func save(_ record: ReviewPromptRecord) {
        defaults.set(record.opens, forKey: Key.opens)
        if let day = record.firstDay {
            defaults.set(day.timeIntervalSinceReferenceDate, forKey: Key.firstDay)
        } else {
            defaults.removeObject(forKey: Key.firstDay)
        }
        defaults.set(record.sawALaterDay, forKey: Key.sawALaterDay)
        defaults.set(record.asked, forKey: Key.asked)
    }
}
