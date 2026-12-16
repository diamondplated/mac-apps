/// Decides whether to show the setup alert at launch. The offer is made once ever:
/// after the first launch the caller records that it happened, whatever the answer.
enum SetupOffer {
    static func shouldOffer(alreadyOffered: Bool, launchedAsLoginItem: Bool, isWorking: Bool, receivedLink: Bool) -> Bool {
        !alreadyOffered && !launchedAsLoginItem && !isWorking && !receivedLink
    }

    /// The App Store edition has no manager to open it from, and a menu bar app shows
    /// nothing when it opens. On its first launch by hand it shows its settings once,
    /// unless a link started it: that link is routed instead of interrupted.
    static func shouldShowSettings(alreadyShown: Bool, launchedAsLoginItem: Bool, receivedLink: Bool) -> Bool {
        !alreadyShown && !launchedAsLoginItem && !receivedLink
    }
}
