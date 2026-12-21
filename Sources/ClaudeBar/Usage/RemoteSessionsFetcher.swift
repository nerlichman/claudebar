import Foundation

/// Spend this Mac has no transcripts for, read from the private API the desktop
/// app uses: sessions run by `claude remote-control` servers on other machines,
/// and project threads, which run in Anthropic's cloud. Both report a running
/// `cost_usd`. Parsing tolerates missing fields: anything unexpected drops that
/// session or project, never the whole fetch.
actor RemoteSessionsFetcher {
    struct RemoteSession: Equatable {
        let id: String
        /// The machine or project it ran in, for the per-source breakdown.
        let source: String
        let costUSD: Double
        /// When it started, or the earliest it could have: project threads
        /// carry no date of their own, so they take their project's.
        let createdAt: Date?
    }

    enum FetchError: Error {
        /// The login predates the `user:sessions:claude_code` scope.
        case missingScope
        case unauthorized
        case http(Int)
        case network(String)
        case schemaDrift
    }

    private static let base = URL(string: "https://api.anthropic.com")!
    private static let maxPages = 5

    /// Machine names never change for an environment id.
    private var machines: [String: String] = [:]
    private let localHost = RemoteSessionsFetcher.normalizedHost(RemoteSessionsFetcher.kernelHostName())

    func fetch(token: String) async -> Result<[RemoteSession], FetchError> {
        var raw: [[String: Any]] = []
        var cursor: String?
        for _ in 0..<Self.maxPages {
            var components = URLComponents(url: Self.base.appendingPathComponent("v1/code/sessions"),
                                           resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "limit", value: "100")]
            if let cursor { components.queryItems?.append(URLQueryItem(name: "cursor", value: cursor)) }
            switch await get(components.url!, token: token, beta: "ccr-byoc-2025-07-29") {
            case .failure(let error): return .failure(error)
            case .success(let page):
                guard let data = page["data"] as? [[String: Any]] else { return .failure(.schemaDrift) }
                raw += data
                cursor = page["next_cursor"] as? String
            }
            if cursor?.isEmpty ?? true { break }
        }

        var sessions: [RemoteSession] = []
        for session in raw {
            guard let id = session["id"] as? String,
                  let environmentId = session["environment_id"] as? String, !environmentId.isEmpty,
                  let usage = (session["external_metadata"] as? [String: Any])?["usage"] as? [String: Any],
                  let cost = (usage["cost_usd"] as? NSNumber)?.doubleValue
            else { continue }
            guard let machine = await machineName(environmentId, token: token) else { continue }
            // A Remote Control server on this Mac writes local transcripts,
            // which the local totals already count.
            if Self.normalizedHost(machine) == localHost { continue }
            sessions.append(RemoteSession(
                id: id, source: machine, costUSD: cost,
                createdAt: (session["created_at"] as? String).flatMap(Self.parseISO8601)
            ))
        }
        let known = Set(sessions.map(\.id))
        return .success(sessions + (await projectThreads(token: token)).filter { !known.contains($0.id) })
    }

    /// Project threads aren't in the session list; each project's usage page
    /// lists them, coordinator included. A failure skips projects rather than
    /// failing the Remote Control half.
    private func projectThreads(token: String) async -> [RemoteSession] {
        var components = URLComponents(url: Self.base.appendingPathComponent("v1/code/channels"),
                                       resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "scope", value: "all"),
                                 URLQueryItem(name: "limit", value: "200"),
                                 URLQueryItem(name: "include_archived", value: "true")]
        guard case .success(let list) = await get(components.url!, token: token, beta: "ccr-byoc-2025-07-29"),
              let projects = list["data"] as? [[String: Any]]
        else { return [] }

        var threads: [RemoteSession] = []
        for project in projects {
            guard let id = project["id"] as? String else { continue }
            var usageURL = URLComponents(url: Self.base.appendingPathComponent("v1/code/channels/\(id)/usage"),
                                         resolvingAgainstBaseURL: false)!
            usageURL.queryItems = [URLQueryItem(name: "top_limit", value: "50")]
            guard case .success(let usage) = await get(usageURL.url!, token: token, beta: "ccr-byoc-2025-07-29")
            else { continue }
            let name = (project["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
            if usage["truncated"] as? Bool == true { Log.info("remote: project \(name) lists only its top threads") }
            let created = (project["created_at"] as? String).flatMap(Self.parseISO8601)
            let entries = [usage["channel_session"] as? [String: Any]].compactMap { $0 }
                + (usage["top_sessions"] as? [[String: Any]] ?? [])
            for entry in entries {
                guard let sessionId = entry["session_id"] as? String,
                      let cost = ((entry["usage"] as? [String: Any])?["cost_usd"] as? NSNumber)?.doubleValue
                else { continue }
                threads.append(RemoteSession(id: sessionId, source: name, costUSD: cost, createdAt: created))
            }
        }
        return threads
    }

    private func machineName(_ environmentId: String, token: String) async -> String? {
        if let known = machines[environmentId] { return known }
        var components = URLComponents(url: Self.base.appendingPathComponent("v1/environments/\(environmentId)"),
                                       resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "beta", value: "true")]
        guard case .success(let env) = await get(components.url!, token: token, beta: "environments-2025-11-01"),
              let config = env["config"] as? [String: Any]
        else { return nil }
        // Anthropic's cloud environments run on no machine of the user's.
        let name = config["type"] as? String == "anthropic_cloud"
            ? "Cloud"
            : (config["machine_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? environmentId
        machines[environmentId] = name
        return name
    }

    private func get(_ url: URL, token: String, beta: String) async -> Result<[String: Any], FetchError> {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue(beta, forHTTPHeaderField: "anthropic-beta")
        request.setValue(ClaudeCodeIdentity.userAgent, forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            return .failure(.network(error.localizedDescription))
        }
        guard let http = response as? HTTPURLResponse else { return .failure(.network("no HTTP response")) }
        if http.statusCode == 401 || http.statusCode == 403 {
            let body = String(data: data, encoding: .utf8) ?? ""
            return .failure(body.contains("scope") ? .missingScope : .unauthorized)
        }
        guard (200..<300).contains(http.statusCode) else { return .failure(.http(http.statusCode)) }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .failure(.schemaDrift)
        }
        return .success(json)
    }

    /// The same name Claude Code reports as `machine_name`. Not
    /// `ProcessInfo.hostName`, which may look the name up over Bonjour and
    /// makes macOS ask for local network access.
    private static func kernelHostName() -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        guard gethostname(&buffer, buffer.count) == 0 else { return "" }
        return String(cString: buffer)
    }

    /// The name may carry a `.local` suffix the machine name lacks.
    private static func normalizedHost(_ host: String) -> String {
        let lower = host.lowercased()
        return lower.hasSuffix(".local") ? String(lower.dropLast(6)) : lower
    }

    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static func parseISO8601(_ string: String) -> Date? {
        isoFractional.date(from: string) ?? ISO8601DateFormatter().date(from: string)
    }
}
