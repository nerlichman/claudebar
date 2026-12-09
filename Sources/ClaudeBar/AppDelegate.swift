import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItemController: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Start the Sparkle updater early so automatic checks can run. No-op on
        // unsigned dev builds (see SparkleController).
        _ = SparkleController.shared
        statusItemController = StatusItemController()
    }
}
