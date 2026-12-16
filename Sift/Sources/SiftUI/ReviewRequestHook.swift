import StoreKit
import SwiftUI

// The one file that imports StoreKit, and it holds no decision: when to ask is `shouldAskForReview`
// in `SiftCore`, and remembering is `ReviewPrompter`. This hands the prompter the system's own
// request, which exists only as a SwiftUI environment value.
//
// `RequestReviewAction` (macOS 13+) rather than `SKStoreReviewController.requestReview()`: Apple's
// documentation marks the class method deprecated from macOS 15, and warning-free is this
// package's bar. StoreKit decides whether anything is actually shown (at most three times in 365
// days, never in a TestFlight build, always in a development-signed one), so a call here is a
// request and not a promise.

private struct ReviewRequestHook: ViewModifier {
    let prompter: ReviewPrompter?
    @Environment(\.requestReview) private var requestReview

    func body(content: Content) -> some View {
        content.onAppear {
            let request = requestReview
            prompter?.ask = { request() }
        }
    }
}

extension View {
    /// Lets `prompter` put the App Store rating question through this view's window.
    func asksForReviews(through prompter: ReviewPrompter?) -> some View {
        modifier(ReviewRequestHook(prompter: prompter))
    }
}
