import AppKit
import SwiftUI

/// Threshold tint shared by every usage bar/figure: accent (blue) when healthy,
/// orange nearing the cap, red at the cap.
func usageColor(_ utilization: Double) -> Color {
    utilization >= 90 ? .red : utilization >= 75 ? .orange : .accentColor
}

/// Thick, fully-rounded progress bar. Replaces the stock hairline
/// `ProgressView(.small)` so the fill is actually legible at a glance.
struct CapsuleBar: View {
    let value: Double        // 0…100
    let tint: Color
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule()
                    .fill(tint)
                    .frame(width: max(0, min(value, 100) / 100 * geo.size.width))
            }
        }
        .frame(height: height)
    }
}

/// Big bold section title with an optional gray inline subtitle and an optional
/// trailing accessory. The dropdown's headers all route through this so Usage,
/// Sessions and Today share one rhythm.
struct SectionHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: String, subtitle: String? = nil,
         @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).font(.system(size: 13, weight: .bold))
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            trailing()
        }
    }
}

/// The blurred material native menus use. `MenuBarExtra(.window)` otherwise
/// paints its own lighter, popover-style gray.
struct MenuMaterialBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .menu
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// `MenuBarExtra(.window)` grows its window with the content but doesn't
/// always shrink it again, so the content ends up centered with empty bands
/// above and below. This shrinks the window back to the content's height,
/// keeping its top edge under the menu bar. Growing is left to SwiftUI.
struct ShrinkWindowToContent: NSViewRepresentable {
    func makeNSView(context: Context) -> FitterView { FitterView() }
    func updateNSView(_ nsView: FitterView, context: Context) {}

    final class FitterView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            for name in [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(scheduleFit), name: name, object: window)
            }
            scheduleFit()
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            scheduleFit()
        }

        // Deferred so the window isn't resized in the middle of a layout pass.
        @objc private func scheduleFit() {
            DispatchQueue.main.async { [weak self] in self?.fit() }
        }

        private func fit() {
            guard let window, let contentView = window.contentView else { return }
            // Never below the content itself, in case fittingSize can't measure it.
            let fitting = max(contentView.fittingSize.height, bounds.height)
            let extra = contentView.bounds.height - fitting
            guard extra > 0.5 else { return }
            var frame = window.frame
            frame.origin.y += extra
            frame.size.height -= extra
            window.setFrame(frame, display: true)
        }
    }
}
