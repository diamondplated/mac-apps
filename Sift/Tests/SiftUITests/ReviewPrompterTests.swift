import Foundation
import SiftCore
import Testing
import TestSupport
@testable import SiftEngine
@testable import SiftUI

// The App Store rating question, as the app puts it: counted from real opens, asked when the last
// table is closed, remembered across launches, and never asked or even counted in a copy that did
// not come from the store. The decision itself is `SiftCoreTests/ReviewPromptTests`.

/// The prompter's storage, as a dictionary. Never `UserDefaults` here: a suite made for a test
/// leaves a preferences file on the Mac that runs CI.
private final class MemoryStorage: ReviewPromptStorage {
    var values: [String: Any] = [:]
    func object(forKey defaultName: String) -> Any? { values[defaultName] }
    func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }
    func removeObject(forKey defaultName: String) { values[defaultName] = nil }
}

/// A clock a test moves by hand, and a count of how often the question was put.
@MainActor
private final class Harness {
    let storage = MemoryStorage()
    var now = Date(timeIntervalSinceReferenceDate: 10 * 86_400 + 3_600)
    var asks = 0

    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// A prompter over this harness's storage: a second call is the next launch of the app.
    func prompter(_ distribution: Distribution = .appStore, wired: Bool = true) -> ReviewPrompter {
        let prompter = ReviewPrompter(
            defaults: storage, distribution: distribution, calendar: Self.utc, now: { [unowned self] in now })
        if wired { prompter.ask = { [unowned self] in asks += 1 } }
        return prompter
    }

    func nextDay() { now = now.addingTimeInterval(86_400) }
}

// MARK: - the prompter on its own

@MainActor
@Test(.engineLifetime) func theStoreEditionAsksOnceWhenTheWindowEmpties() {
    let harness = Harness()
    let prompter = harness.prompter()

    prompter.fileOpened()
    prompter.fileOpened()
    prompter.windowEmptied()
    #expect(harness.asks == 0, "asked on the first day")

    harness.nextDay()
    prompter.fileOpened()
    #expect(harness.asks == 0, "asked as a file opened, three opens in")
    prompter.windowEmptied()
    #expect(harness.asks == 1)

    // Once. Not on the next empty window, not after more files, not after more days.
    prompter.windowEmptied()
    for _ in 0..<10 { prompter.fileOpened() }
    harness.nextDay()
    prompter.fileOpened()
    prompter.windowEmptied()
    #expect(harness.asks == 1)
}

/// The count and the answer both outlive the process: a second prompter over the same storage is
/// the next launch.
@MainActor
@Test(.engineLifetime) func theCountAndTheAnswerSurviveARelaunch() {
    let harness = Harness()
    let firstLaunch = harness.prompter()
    firstLaunch.fileOpened()
    firstLaunch.fileOpened()

    harness.nextDay()
    let secondLaunch = harness.prompter()
    secondLaunch.fileOpened()
    secondLaunch.windowEmptied()
    #expect(harness.asks == 1, "two opens yesterday and one today did not add up across a launch")

    let thirdLaunch = harness.prompter()
    for _ in 0..<10 { thirdLaunch.fileOpened() }
    thirdLaunch.windowEmptied()
    #expect(harness.asks == 1, "asked again after a relaunch")
}

/// Someone who quits with a table still open never empties the window, so they are asked as the
/// sixth file opens.
@MainActor
@Test(.engineLifetime) func thePersonWhoNeverClosesATableIsAskedOnTheSixthOpen() {
    let harness = Harness()
    let prompter = harness.prompter()
    prompter.fileOpened()
    harness.nextDay()
    for _ in 0..<4 { prompter.fileOpened() }
    #expect(harness.asks == 0)
    prompter.fileOpened()
    #expect(harness.asks == 1)
    prompter.fileOpened()
    #expect(harness.asks == 1)
}

/// 🔴 Not asked, and not COUNTED either: the direct build keeps no record it could never use.
@MainActor
@Test(.engineLifetime) func theDirectBuildNeitherAsksNorWritesAnything() {
    let harness = Harness()
    let prompter = harness.prompter(.direct)
    prompter.fileOpened()
    harness.nextDay()
    for _ in 0..<10 { prompter.fileOpened() }
    prompter.windowEmptied()
    #expect(harness.asks == 0)
    #expect(harness.storage.values.isEmpty, "the direct build wrote \(harness.storage.values.keys.sorted())")
}

/// A moment that arrives before the window can ask is kept, not spent.
@MainActor
@Test(.engineLifetime) func aMomentBeforeTheWindowCanAskIsNotSpent() {
    let harness = Harness()
    let prompter = harness.prompter(wired: false)
    prompter.fileOpened()
    harness.nextDay()
    prompter.fileOpened()
    prompter.fileOpened()
    prompter.windowEmptied()
    #expect(!prompter.record.asked, "marked as asked with nothing to ask through")

    prompter.ask = { harness.asks += 1 }
    prompter.windowEmptied()
    #expect(harness.asks == 1)
    #expect(prompter.record.asked)
}

/// The four keys and what is under them. Renaming one forgets that the question was put.
@MainActor
@Test(.engineLifetime) func whatIsRememberedIsFourPlainValuesUnderPinnedKeys() {
    let harness = Harness()
    let prompter = harness.prompter()
    prompter.fileOpened()

    let values = harness.storage.values
    #expect(values.keys.sorted() == [
        "reviewPrompt.asked", "reviewPrompt.firstDay", "reviewPrompt.opens", "reviewPrompt.sawALaterDay",
    ])
    #expect(values["reviewPrompt.opens"] as? Int == 1)
    // The start of the day, not the moment: 10 days after the reference date, midnight UTC. Both
    // sides are typed before `#expect` sees them: left as a bare literal, the right side is read
    // as an Int there and a correct Double never equals it.
    let midnight: Double = 10 * 86_400
    let firstDay = values["reviewPrompt.firstDay"] as? Double
    #expect(firstDay == midnight)
    #expect(values["reviewPrompt.sawALaterDay"] as? Bool == false)
    #expect(values["reviewPrompt.asked"] as? Bool == false)

    harness.nextDay()
    prompter.fileOpened()
    prompter.fileOpened()
    prompter.windowEmptied()
    #expect(harness.storage.values["reviewPrompt.opens"] as? Int == 3)
    let firstDayLater = harness.storage.values["reviewPrompt.firstDay"] as? Double
    #expect(firstDayLater == midnight, "the first day moved when a later day was seen")
    #expect(harness.storage.values["reviewPrompt.sawALaterDay"] as? Bool == true)
    #expect(harness.storage.values["reviewPrompt.asked"] as? Bool == true)
}

// MARK: - through the window's own open and close

@MainActor
private func storeState(_ harness: Harness) throws -> AppState {
    let state = AppState(
        session: try Session(
            home: tempHome(), keychainService: "unused-review-prompt-ui-tests", distribution: .appStore))
    state.reviewPrompter = harness.prompter()
    return state
}

/// Real files through `AppState.open` and `close`: three opens over two days, and the question
/// comes when the LAST table closes, not when one of several does.
@MainActor
@Test(.engineLifetime) func closingTheLastTableIsWhenTheWindowAsks() async throws {
    let harness = Harness()
    let state = try storeState(harness)
    let dir = tempDir()

    await state.open(path: try makeCSV(in: dir, name: "one.csv", rows: 3))
    let one = try #require(state.activeName)
    await state.open(path: try makeCSV(in: dir, name: "two.csv", rows: 3))
    let two = try #require(state.activeName)
    harness.nextDay()
    await state.open(path: try makeCSV(in: dir, name: "three.csv", rows: 3))
    let three = try #require(state.activeName)
    #expect(state.banner == nil)
    #expect(state.reviewPrompter?.record.opens == 3)
    #expect(harness.asks == 0)

    await state.close(one)
    await state.close(two)
    #expect(harness.asks == 0, "asked while a table was still open")

    await state.close(three)
    #expect(state.tables.isEmpty)
    #expect(harness.asks == 1)
}

/// An open that failed is not a file the person got to look at.
@MainActor
@Test(.engineLifetime) func anOpenThatFailsIsNotCounted() async throws {
    let harness = Harness()
    let state = try storeState(harness)

    await state.open(path: tempDir().appendingPathComponent("no-such-file.csv").path)
    #expect(state.banner != nil)
    #expect(state.tables.isEmpty)
    #expect(harness.storage.values.isEmpty, "a failed open was counted")
}

/// 🔴 `reopen` closes the table and opens the same file again. With one table open that empties
/// the window for a moment, which is the person fixing a file and not the person finishing one;
/// and the second open is the same file, not another.
@MainActor
@Test(.engineLifetime) func reReadingAFileNeitherAsksNorCountsAsAnotherFile() async throws {
    let harness = Harness()
    let state = try storeState(harness)
    let dir = tempDir()

    // Two opens yesterday that are already closed, so one more open today makes the window's next
    // emptying the moment.
    let earlier = harness.prompter()
    earlier.fileOpened()
    earlier.fileOpened()
    harness.nextDay()

    await state.open(path: try makeCSV(in: dir, name: "fixme.csv", rows: 3))
    let table = try #require(state.active)
    #expect(state.reviewPrompter?.record.opens == 3)

    await state.reopen(table, with: .nullPadding)
    #expect(state.banner == nil)
    #expect(state.tables.count == 1, "the re-read did not come back")
    #expect(harness.asks == 0, "asked in the middle of a re-read")
    #expect(state.reviewPrompter?.record.opens == 3, "the re-read was counted as another file")

    // The flag that held those back is down again: closing the table for real asks.
    await state.close(try #require(state.activeName))
    #expect(harness.asks == 1)
}

/// No prompter unless the app sets one, so nothing else in this suite can write a preference.
@MainActor
@Test(.engineLifetime) func anAppStateHasNoPrompterUntilTheAppGivesItOne() throws {
    let state = AppState(session: try Session(home: tempHome()))
    #expect(state.reviewPrompter == nil)
}
