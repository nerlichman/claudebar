import AppKit

/// Plain AppKit entry point: the menu bar item and dropdown are AppKit (see
/// StatusItemController), and a SwiftUI `App` would need a scene, which it
/// then shows as an empty window.
@main
enum ClaudeBarApp {
    @MainActor
    static func main() {
        enforceSingleInstance()
        Log.info("ClaudeBar launched (version 0.1.9)")
        AppState.shared.start()

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    /// If another ClaudeBar is already running, hand off to it and exit before
    /// any status item is created — otherwise the menu bar shows two icons.
    /// Matching on bundle identifier also catches a launch from a different
    /// path (e.g. build/ vs /Applications), which LaunchServices' own
    /// single-instance guard does not coalesce.
    private static func enforceSingleInstance() {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        let mePID = NSRunningApplication.current.processIdentifier
        let existing = NSRunningApplication
            .runningApplications(withBundleIdentifier: bundleID)
            .first { $0.processIdentifier != mePID }
        guard let existing else { return }
        existing.activate()
        Log.info("ClaudeBar already running (pid \(existing.processIdentifier)); exiting duplicate")
        exit(0)
    }
}
