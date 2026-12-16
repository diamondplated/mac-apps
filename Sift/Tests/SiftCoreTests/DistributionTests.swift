import Foundation
import Testing
@testable import SiftCore

// Which copy of Sift a process is. The store edition is decided by one fact, the sandbox, and
// everything it gives up hangs off the two answers pinned here.

/// macOS sets `APP_SANDBOX_CONTAINER_ID` in every sandboxed process and in no other. An empty
/// value names no container, so it does not count.
@Test func aProcessIsTheStoreEditionExactlyWhenItHasASandboxContainer() {
    #expect(Distribution(environment: [:]) == .direct)
    #expect(Distribution(environment: ["APP_SANDBOX_CONTAINER_ID": ""]) == .direct)
    #expect(Distribution(environment: ["APP_SANDBOX_CONTAINER_ID": "dev.blumhardt.sift"]) == .appStore)
    // Nothing else about the environment decides it: not the home folder a container gives a
    // process, and not a variable that merely looks related.
    #expect(Distribution(environment: ["HOME": "/Users/a/Library/Containers/b/Data"]) == .direct)
    #expect(Distribution(environment: ["APP_SANDBOX": "1"]) == .direct)
}

/// 🔴 Every engine and UI test in this package builds its `Session` with the default edition and
/// then asserts direct-build behaviour (downloads offered, Connections reachable). That is only
/// sound while the test process itself is not sandboxed, so the assumption is stated once, here,
/// where its failure reads as what it is instead of as four hundred unrelated ones.
@Test func theTestProcessIsNotSandboxed() {
    #expect(Distribution.current == .direct)
}

@Test func theStoreEditionDownloadsNoCodeAndReachesNoNetwork() {
    #expect(Distribution.direct.downloadsExtensions)
    #expect(Distribution.direct.reachesNetwork)
    #expect(!Distribution.direct.writesOnlyWherePanelSays)

    #expect(!Distribution.appStore.downloadsExtensions)
    #expect(!Distribution.appStore.reachesNetwork)
    #expect(Distribution.appStore.writesOnlyWherePanelSays)
}

/// The three sentences the store edition refuses with. None of them offers a download, names a
/// menu that the store edition does not have, or sends the reader anywhere outside the app.
@Test func theStoreEditionsRefusalsAreWholeSentencesThatPromiseNothing() {
    #expect(
        storeEditionRemoteRefusal("orders.parquet")
            == "This copy of Sift opens files on this Mac only, so it cannot open orders.parquet.")
    #expect(
        storeEditionExtensionRefusal("excel")
            == "This copy of Sift cannot open Excel workbooks. Save the sheet as CSV and open that instead.")
    #expect(
        storeEditionExtensionRefusal("delta")
            == "This copy of Sift cannot open Delta tables. Reading one needs an add-on that a Mac "
            + "App Store app is not allowed to download.")
    #expect(storeEditionNoRemoteSentence == "This copy of Sift opens files on this Mac only.")

    for sentence in [
        storeEditionRemoteRefusal("x"), storeEditionExtensionRefusal("excel"),
        storeEditionExtensionRefusal("delta"), storeEditionNoRemoteSentence,
    ] {
        #expect(!sentence.contains("Connections"), "\(sentence)")
        #expect(!sentence.lowercased().contains("approve"), "\(sentence)")
        #expect(!sentence.contains("http"), "\(sentence)")
    }
}
