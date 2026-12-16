import Foundation

/// What Sift remembers in order to ask for an App Store rating once, at a moment that is not rude.
///
/// Four facts and nothing about the files themselves: how many opened, the day the first one did,
/// whether one has opened on a later day, and whether the question has been put. No path, no name,
/// no size. It never leaves the Mac (the store edition has no network entitlement to send it with).
public struct ReviewPromptRecord: Equatable, Sendable {
    /// Files that opened successfully. Not counted further once the question has been put.
    public var opens: Int
    /// The start of the day the first counted file opened on, in the calendar that counted it.
    public var firstDay: Date?
    /// Whether a counted file has opened on a day after `firstDay`.
    public var sawALaterDay: Bool
    /// Whether Sift has asked. It asks once, ever.
    public var asked: Bool

    public init(opens: Int = 0, firstDay: Date? = nil, sawALaterDay: Bool = false, asked: Bool = false) {
        self.opens = opens
        self.firstDay = firstDay
        self.sawALaterDay = sawALaterDay
        self.asked = asked
    }

    /// One more file opened, at `now`.
    ///
    /// A day is the calendar's own day, so two opens either side of midnight are two days and two
    /// opens twenty-three hours apart on one date are one. A clock that has gone BACKWARDS past
    /// `firstDay` is not a later day: the point of the second day is that the person came back.
    public mutating func countOpen(at now: Date, calendar: Calendar) {
        guard !asked else { return }
        opens += 1
        let day = calendar.startOfDay(for: now)
        guard let firstDay else {
            self.firstDay = day
            return
        }
        if day > firstDay { sawALaterDay = true }
    }
}

/// When the question could be put.
public enum ReviewPromptMoment: Sendable, Equatable {
    /// A file has just opened. The person is about to look at it, so this is the worse moment and
    /// it needs more opens behind it.
    case opened
    /// The last open table was closed and the window is empty: the person has finished something.
    case windowEmptied
}

/// Opens before Sift asks when the window has just emptied.
public let reviewPromptOpensWhenFinished = 3
/// Opens before Sift asks as a file opens. Twice the other, because it is for the person who never
/// closes a table (they quit instead) and would otherwise never be asked at all.
public let reviewPromptOpensMidTask = 6

/// Whether to ask for a rating now.
///
/// 🔴 **The store edition only.** A copy built from source or installed by Homebrew has no App
/// Store page to rate, and StoreKit's request is meaningless there. Once only, and never on the
/// first day: someone who has opened three files in their first ten minutes has not yet decided
/// what they think, and someone who came back on another day has.
public func shouldAskForReview(
    _ record: ReviewPromptRecord, at moment: ReviewPromptMoment, distribution: Distribution
) -> Bool {
    guard distribution == .appStore, !record.asked, record.sawALaterDay else { return false }
    switch moment {
    case .windowEmptied: return record.opens >= reviewPromptOpensWhenFinished
    case .opened: return record.opens >= reviewPromptOpensMidTask
    }
}
