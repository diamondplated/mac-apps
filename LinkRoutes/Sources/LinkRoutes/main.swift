import AppKit
import Foundation
if CommandLine.arguments.dropFirst().first == "--mac-tools-settings" {
    #if LINKROUTES_STORE
    // The App Store edition keeps its settings in its own window and container.
    FileHandle.standardError.write(Data("LinkRoutes settings: this copy manages its own settings.\n".utf8))
    exit(EXIT_FAILURE)
    #else
    exit(Preferences.runCommand(Array(CommandLine.arguments.dropFirst())))
    #endif
}
if CommandLine.arguments.contains("--self-check") {
    guard SelfCheck.run() else { exit(1) }
    // The edition is fixed at compile time, so this line also shows which way it was built.
    print(Edition.current == .store
          ? "LinkRoutes self-check passed (App Store edition: web links only, no browser profiles)"
          : "LinkRoutes self-check passed")
    exit(0)
}
MainActor.assumeIsolated {
let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
}
