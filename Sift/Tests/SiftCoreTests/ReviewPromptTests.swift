import Foundation
import Testing
@testable import SiftCore

// When Sift asks for an App Store rating. Once, in the store edition only, never on the first day,
// and at the moment the window empties rather than as a file opens (unless the person never
// empties it). Every number here is a decision, so every number is pinned from both sides.

/// A fixed calendar, so "a day" in these tests does not depend on where the suite runs.
private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

private let hour: TimeInterval = 3600
/// Midnight UTC on some day, `n` days after the reference date.
private func day(_ n: Int, plus seconds: TimeInterval = 0) -> Date {
    Date(timeIntervalSinceReferenceDate: TimeInterval(n) * 24 * hour + seconds)
}

/// `count` opens, the first on day 10 and the rest on `laterDay`.
private func record(opens count: Int, laterDay: Int = 10) -> ReviewPromptRecord {
    var record = ReviewPromptRecord()
    for i in 0..<count {
        record.countOpen(at: day(i == 0 ? 10 : laterDay, plus: hour), calendar: utc)
    }
    return record
}

@Test func theThresholdsAreThreeOpensWhenFinishedAndSixMidTask() {
    #expect(reviewPromptOpensWhenFinished == 3)
    #expect(reviewPromptOpensMidTask == 6)
}

@Test func theQuestionWaitsForThreeOpensAndASecondDay() {
    // Three opens in one day: enough files, but nobody has come back yet.
    #expect(!shouldAskForReview(record(opens: 3), at: .windowEmptied, distribution: .appStore))
    #expect(!shouldAskForReview(record(opens: 30), at: .windowEmptied, distribution: .appStore))
    // Two days, two opens: came back, but one short.
    #expect(!shouldAskForReview(record(opens: 2, laterDay: 11), at: .windowEmptied, distribution: .appStore))
    // Both.
    #expect(shouldAskForReview(record(opens: 3, laterDay: 11), at: .windowEmptied, distribution: .appStore))
}

/// As a file opens is the worse moment, so it needs twice the opens behind it. It exists for the
/// person who quits with a table still open and so never empties the window.
@Test func asAFileOpensItTakesSixOpens() {
    #expect(!shouldAskForReview(record(opens: 3, laterDay: 11), at: .opened, distribution: .appStore))
    #expect(!shouldAskForReview(record(opens: 5, laterDay: 11), at: .opened, distribution: .appStore))
    #expect(shouldAskForReview(record(opens: 6, laterDay: 11), at: .opened, distribution: .appStore))
    // …and still not on the first day, however many.
    #expect(!shouldAskForReview(record(opens: 60), at: .opened, distribution: .appStore))
}

/// 🔴 A copy built from source or installed by Homebrew has no App Store page to rate.
@Test func theDirectBuildIsNeverAsked() {
    let ready = record(opens: 12, laterDay: 11)
    #expect(shouldAskForReview(ready, at: .windowEmptied, distribution: .appStore))
    #expect(!shouldAskForReview(ready, at: .windowEmptied, distribution: .direct))
    #expect(!shouldAskForReview(ready, at: .opened, distribution: .direct))
}

@Test func itIsAskedOnceAndThenStopsCounting() {
    var asked = record(opens: 12, laterDay: 11)
    asked.asked = true
    #expect(!shouldAskForReview(asked, at: .windowEmptied, distribution: .appStore))
    #expect(!shouldAskForReview(asked, at: .opened, distribution: .appStore))

    let before = asked
    asked.countOpen(at: day(400), calendar: utc)
    #expect(asked == before, "a file was counted after the question had been put")
}

/// A day is the calendar's day: either side of midnight is two, and morning and night of one date
/// is one.
@Test func aLaterDayIsALaterCalendarDay() {
    var acrossMidnight = ReviewPromptRecord()
    acrossMidnight.countOpen(at: day(10, plus: 24 * hour - 60), calendar: utc)
    #expect(acrossMidnight.firstDay == day(10))
    #expect(!acrossMidnight.sawALaterDay)
    acrossMidnight.countOpen(at: day(11, plus: 60), calendar: utc)
    #expect(acrossMidnight.sawALaterDay)
    #expect(acrossMidnight.firstDay == day(10), "the first day moved")
    #expect(acrossMidnight.opens == 2)

    var oneLongDay = ReviewPromptRecord()
    oneLongDay.countOpen(at: day(10, plus: 60), calendar: utc)
    oneLongDay.countOpen(at: day(10, plus: 24 * hour - 60), calendar: utc)
    #expect(!oneLongDay.sawALaterDay)
}

/// A clock set backwards is not the person coming back on another day.
@Test func aClockThatWentBackwardsIsNotALaterDay() {
    var record = ReviewPromptRecord()
    record.countOpen(at: day(10, plus: hour), calendar: utc)
    record.countOpen(at: day(9, plus: hour), calendar: utc)
    record.countOpen(at: day(3, plus: hour), calendar: utc)
    #expect(!record.sawALaterDay)
    #expect(record.firstDay == day(10))
    #expect(record.opens == 3)
}
