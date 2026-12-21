import Foundation

/// Turns the lifetime `cost_usd` of remote sessions and project threads into
/// spend per day, by remembering each one's last reported total and booking the
/// increase to the day it was seen. Spend from before one was first seen can't
/// be placed in time, so it's only counted when it was created this week.
struct RemoteCostLedger: Codable {
    private struct Tracked: Codable {
        var costUSD: Double
        var lastSeen: Date
    }

    /// Day ("yyyy-MM-dd", local) → machine or project → USD.
    private var daily: [String: [String: Double]] = [:]
    private var sessions: [String: Tracked] = [:]

    private static let retention: TimeInterval = 35 * 86400
    private static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/ClaudeBar/remote-costs.json")

    static func load() -> RemoteCostLedger {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
            ?? RemoteCostLedger()
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: Self.file, options: .atomic)
    }

    mutating func record(_ snapshot: [RemoteSessionsFetcher.RemoteSession], now: Date, weekStart: Date) {
        for session in snapshot {
            if let known = sessions[session.id] {
                // A drop means the server restarted its count: a new baseline.
                let delta = session.costUSD - known.costUSD
                if delta > 0 { book(delta, on: now, source: session.source) }
            } else if let created = session.createdAt, created >= weekStart {
                book(session.costUSD, on: created, source: session.source)
            }
            sessions[session.id] = Tracked(costUSD: session.costUSD, lastSeen: now)
        }

        let cutoff = now.addingTimeInterval(-Self.retention)
        sessions = sessions.filter { $0.value.lastSeen >= cutoff }
        let oldestDay = Self.dayKey(cutoff)
        daily = daily.filter { $0.key >= oldestDay }
    }

    /// Machine or project → USD booked on or after `start`, and before `end`.
    func totals(since start: Date, before end: Date = .distantFuture) -> [String: Double] {
        let first = Self.dayKey(start)
        let last = Self.dayKey(end)
        var result: [String: Double] = [:]
        for (day, sources) in daily where day >= first && day < last {
            result.merge(sources, uniquingKeysWith: +)
        }
        return result
    }

    private mutating func book(_ usd: Double, on date: Date, source: String) {
        daily[Self.dayKey(date), default: [:]][source, default: 0] += usd
    }

    private static func dayKey(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
