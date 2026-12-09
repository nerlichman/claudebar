import AppKit

enum MenuBarLabelStyle: String, CaseIterable, Identifiable {
    case full      // gauge icon + percentage
    case percent   // percentage only
    case icon      // gauge icon only

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .full: return "Icon + %"
        case .percent: return "% only"
        case .icon: return "Icon only"
        }
    }
}

/// The menu bar item itself. Menu bar items render as template images, so
/// state is encoded in symbol + text rather than color. Compact styles save
/// menu bar width but expand back to symbol + text whenever something needs
/// attention (a waiting session, or usage ≥ 90%).
@MainActor
struct MenuBarLabel {
    let appState: AppState
    let style: MenuBarLabelStyle

    func apply(to button: NSStatusBarButton) {
        switch appState.menuBarAttention ? .full : style {
        case .full:
            button.image = icon
            button.title = text
            button.imagePosition = .imageLeading
        case .percent:
            button.image = nil
            button.title = text
            button.imagePosition = .noImage
        case .icon:
            button.image = icon
            button.title = ""
            button.imagePosition = .imageOnly
        }
    }

    /// Attention states fall back to SF Symbols; the resting state shows the
    /// ClaudeBar brand mark (a template image so it tints with the menu bar).
    private var icon: NSImage? {
        if let attentionSymbol {
            return NSImage(systemSymbolName: attentionSymbol, accessibilityDescription: nil)
        }
        let mark = BrandMark.menuBarImage()
        mark.isTemplate = true
        return mark
    }

    private var attentionSymbol: String? {
        if appState.recentlyWaiting { return "exclamationmark.bubble.fill" }
        guard let fiveHour = appState.usage?.fiveHour else { return "questionmark.circle" }
        if fiveHour.utilization >= 90 { return "exclamationmark.triangle.fill" }
        return nil
    }

    private var text: String {
        guard let usage = appState.usage, let fiveHour = usage.fiveHour else { return "–" }
        let pct = "\(Int(fiveHour.utilization.rounded()))%"
        if case .estimated = usage.source { return "~\(pct)" }
        return pct
    }
}
