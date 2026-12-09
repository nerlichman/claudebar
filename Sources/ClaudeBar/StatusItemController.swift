import AppKit
import SwiftUI

/// Owns the menu bar item and its dropdown. SwiftUI's `MenuBarExtra` draws its
/// own Liquid Glass behind the dropdown with no way to turn it off or match
/// native menus, so the item and the panel are AppKit, with the dropdown's
/// SwiftUI content hosted inside.
@MainActor
final class StatusItemController: NSObject, NSWindowDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let panel = DropdownPanel(rootView: DropdownView().environment(AppState.shared))
    private var outsideClickMonitor: Any?

    override init() {
        super.init()
        panel.delegate = self
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(buttonClicked)
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }
        trackLabel()
        NotificationCenter.default.addObserver(self, selector: #selector(renderLabel), name: UserDefaults.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(closePanel), name: NSApplication.didResignActiveNotification, object: nil)
    }

    // MARK: Label

    /// Re-renders whenever an `AppState` property the label reads changes.
    /// The style lives in UserDefaults, which `renderLabel` picks up separately.
    private func trackLabel() {
        withObservationTracking {
            renderLabel()
        } onChange: { [weak self] in
            Task { @MainActor in self?.trackLabel() }
        }
    }

    @objc private func renderLabel() {
        guard let button = statusItem.button else { return }
        let style = UserDefaults.standard.string(forKey: "menuBarLabelStyle")
            .flatMap(MenuBarLabelStyle.init(rawValue:)) ?? .full
        MenuBarLabel(appState: .shared, style: style).apply(to: button)
    }

    // MARK: Clicks

    @objc private func buttonClicked() {
        guard let event = NSApp.currentEvent else { return }
        let isContextClick = event.type == .rightMouseDown || event.modifierFlags.contains(.control)
        if isContextClick {
            closePanel()
            showContextMenu()
        } else if panel.isVisible {
            closePanel()
        } else {
            openPanel()
        }
    }

    private func openPanel() {
        guard let button = statusItem.button, let itemFrame = button.window?.frame else { return }
        panel.show(below: itemFrame)
        NSApp.activate()
        // Clicks in other apps and on other menu bar items don't always
        // deactivate this one, so watch for them too.
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.closePanel()
        }
        // The button un-highlights when its click tracking ends, which happens
        // after this action, so highlight once the run loop is back in default mode.
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.panel.isVisible else { return }
                self.statusItem.button?.highlight(true)
            }
        }
    }

    @objc private func closePanel() {
        guard panel.isVisible else { return }
        panel.close()
    }

    func windowWillClose(_ notification: Notification) {
        statusItem.button?.highlight(false)
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
    }

    // MARK: Context menu

    private func showContextMenu() {
        guard let button = statusItem.button else { return }
        let menu = NSMenu()
        for item in [
            NSMenuItem(title: "Open ClaudeBar", action: #selector(openClaudeBar), keyEquivalent: ""),
            NSMenuItem(title: "Refresh", action: #selector(refresh), keyEquivalent: ""),
        ] {
            item.target = self
            menu.addItem(item)
        }
        // Only on signed release builds, where Sparkle is live (see SparkleController).
        if SparkleController.shared.isAvailable {
            let updates = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
            updates.target = self
            menu.addItem(updates)
        }
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit ClaudeBar", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    @objc private func openClaudeBar() {
        openPanel()
    }

    @objc private func refresh() {
        AppState.shared.refreshAll()
        AppState.shared.requestImmediateUsageRefresh()
    }

    @objc private func checkForUpdates() {
        SparkleController.shared.checkForUpdates()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}

/// Set up like SwiftUI's own `MenuBarExtra` window (pop-up menu level,
/// borderless, non-activating), but with a single glass layer behind the
/// content. Its height follows the content, keeping the top edge in place.
final class DropdownPanel: NSPanel {
    private let hostingView: SizeReportingHostingView<AnyView>

    init(rootView: some View) {
        hostingView = SizeReportingHostingView(rootView: AnyView(rootView))
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: true)
        level = .popUpMenu
        collectionBehavior = .canJoinAllApplications
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false

        hostingView.sizingOptions = [.intrinsicContentSize]
        hostingView.onIntrinsicSizeChange = { [weak self] in
            // Deferred so the window isn't resized in the middle of a layout pass.
            DispatchQueue.main.async { self?.fitToContent() }
        }
        contentView = Self.background(around: hostingView)
    }

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        close()
    }

    /// Left-aligned with the menu bar item, 2pt below it, like `MenuBarExtra`.
    func show(below itemFrame: NSRect) {
        let size = hostingView.fittingSize
        var origin = NSPoint(x: itemFrame.minX, y: itemFrame.minY - 2 - size.height)
        if let visible = (NSScreen.screens.first { $0.frame.intersects(itemFrame) } ?? NSScreen.main)?.visibleFrame {
            origin.x = min(origin.x, visible.maxX - size.width)
        }
        setFrame(NSRect(origin: origin, size: size), display: true)
        makeKeyAndOrderFront(nil)
    }

    private func fitToContent() {
        let size = hostingView.fittingSize
        guard size != frame.size else { return }
        var newFrame = frame
        newFrame.origin.y = frame.maxY - size.height
        newFrame.size = size
        setFrame(newFrame, display: true)
        invalidateShadow()
    }

    /// Native menus on macOS 26 sit on regular Liquid Glass, which reads
    /// near-black in dark mode.
    private static func background(around content: NSView) -> NSView {
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = 16
            glass.contentView = content
            return glass
        }
        let effect = NSVisualEffectView()
        effect.material = .menu
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 10
        effect.layer?.masksToBounds = true
        content.frame = effect.bounds
        content.autoresizingMask = [.width, .height]
        effect.addSubview(content)
        return effect
    }
}

final class SizeReportingHostingView<Content: View>: NSHostingView<Content> {
    var onIntrinsicSizeChange: (() -> Void)?

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        onIntrinsicSizeChange?()
    }
}
