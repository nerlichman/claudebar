import SwiftUI

/// What Today and This week would bill at API prices — informational for
/// subscription plans. This Mac comes from local transcripts, with tokens;
/// Remote and cloud from the session API, which reports dollars only.
struct SpendTableView: View {
    let today: DayStats
    let week: DayStats
    let remoteToday: [String: Double]
    let remoteWeek: [String: Double]
    @State private var showTokens = false

    private var hasRemote: Bool { Self.sum(remoteWeek) > 0 }

    var body: some View {
        if week.messageCount > 0 || hasRemote {
            VStack(alignment: .leading, spacing: 8) {
                table
                if week.messageCount > 0 { tokenDetails }
            }
        }
    }

    private var table: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            GridRow {
                Text("API-equivalent")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("Today").gridColumnAlignment(.trailing)
                Text("This week").gridColumnAlignment(.trailing)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .textCase(.uppercase)

            GridRow {
                Text("This Mac")
                localCell(today)
                localCell(week)
            }

            if hasRemote {
                GridRow {
                    Text("Remote and cloud")
                        .lineLimit(1)
                        .help("Remote Control sessions on other machines and project threads in the cloud")
                    remoteCell(remoteToday)
                    remoteCell(remoteWeek)
                }

                Divider().gridCellUnsizedAxes(.horizontal)

                GridRow {
                    Text("Total")
                    dollars(today.costUSD + Self.sum(remoteToday), approximate: today.costIsApproximate)
                    dollars(week.costUSD + Self.sum(remoteWeek), approximate: week.costIsApproximate)
                }
                .fontWeight(.semibold)
            }
        }
        .font(.callout)
    }

    /// The per-class split the old Today and This week blocks always showed,
    /// folded away like the dormant sessions list.
    private var tokenDetails: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { showTokens.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .rotationEffect(showTokens ? .degrees(90) : .zero)
                    Text("Token details")
                        .font(.caption)
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showTokens {
                tokenLine("Today", today)
                tokenLine("This week", week)
            }
        }
    }

    private func tokenLine(_ title: String, _ stats: DayStats) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.caption)
            Text("in \(Formatters.tokenCount(stats.inputTokens))"
                + " · out \(Formatters.tokenCount(stats.outputTokens))"
                + " · cache read \(Formatters.tokenCount(stats.cacheReadTokens))"
                + " · cache write \(Formatters.tokenCount(stats.cacheWriteTokens))")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func localCell(_ stats: DayStats) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            dollars(stats.costUSD, approximate: stats.costIsApproximate)
            Text("\(Formatters.tokenCount(stats.inputOutputTokens)) tokens")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .help(breakdown(stats))
    }

    private func remoteCell(_ costs: [String: Double]) -> some View {
        dollars(Self.sum(costs), approximate: false)
            .help(costs.sorted { $0.value > $1.value }
                .map { "\($0.key): $\(String(format: "%.2f", $0.value))" }
                .joined(separator: "\n"))
    }

    private func dollars(_ usd: Double, approximate: Bool) -> some View {
        Text("\(approximate ? "~" : "")$\(usd, specifier: "%.2f")")
            .monospacedDigit()
    }

    private func breakdown(_ stats: DayStats) -> String {
        """
        Input: \(Formatters.tokenCount(stats.inputTokens))
        Output: \(Formatters.tokenCount(stats.outputTokens))
        Cache read: \(Formatters.tokenCount(stats.cacheReadTokens))
        Cache write: \(Formatters.tokenCount(stats.cacheWriteTokens))
        Messages: \(stats.messageCount)
        Cost is what this usage would bill at API prices — informational for subscription plans.
        """
    }

    private static func sum(_ costs: [String: Double]) -> Double { costs.values.reduce(0, +) }
}
