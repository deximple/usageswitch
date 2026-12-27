import Foundation

/// An organization-level actual spend read, produced only by an admin billing key —
/// never by a request-capable API key. Amounts are USD as reported by the vendor's
/// billing endpoint, summed over complete daily buckets.
public struct APIActualSpend: Equatable, Sendable {
    /// Sum of this calendar month's daily cost buckets (UTC), partial month included.
    public let monthToDateUSD: Double
    /// Sum of the last 7 daily buckets (UTC), today included when the vendor has reported it.
    public let last7DaysUSD: Double
    /// When this read was taken — displayed so a cached figure never looks live.
    public let asOf: Date

    public init(monthToDateUSD: Double, last7DaysUSD: Double, asOf: Date) {
        self.monthToDateUSD = monthToDateUSD
        self.last7DaysUSD = last7DaysUSD
        self.asOf = asOf
    }
}

/// Terminal states for a billing read: mapped, never fabricated.
public enum APICostReadState: Equatable, Sendable {
    case ok(APIActualSpend)
    /// 401 — the stored admin key was rejected; the user must rotate or remove it.
    case keyRejected
    /// 403 — the key works but isn't an org admin key, or the org disallows billing reads.
    case notEligible
    case rateLimited
    case network
    case schemaChanged

    /// A failure that may pass on its own: worth another try at the next refresh rather than
    /// after the full read interval.
    public var isTransient: Bool { self == .network || self == .rateLimited }

    /// The per-vendor states after one admin cost round. A fresh result replaces the old one, and a
    /// vendor whose admin key is gone loses its entry: a figure nothing can refresh is not current.
    public static func reconciled(previous: [APIVendor: APICostReadState],
                                  results: [APIVendor: APICostReadState],
                                  adminVendors: Set<APIVendor>) -> [APIVendor: APICostReadState] {
        previous.merging(results) { _, new in new }.filter { adminVendors.contains($0.key) }
    }
}

/// Read-only billing queries for Anthropic and OpenAI admin keys. Both calls are free
/// metadata reads — they never create paid requests. Google/xAI stay estimators only:
/// no simple balance endpoint exists for them.
public struct APICostReader: Sendable {
    private let http: any UsageHTTPTransport
    private let now: @Sendable () -> Date
    private let calendar: Calendar

    public init(http: any UsageHTTPTransport, now: @escaping @Sendable () -> Date = { Date() }) {
        self.http = http; self.now = now
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        self.calendar = calendar
    }

    public func read(vendor: APIVendor, key: String) -> APICostReadState {
        switch vendor {
        case .anthropic: return readAnthropic(key: key)
        case .openai: return readOpenAI(key: key)
        // No supported billing endpoint — never fabricate one.
        case .google, .xai: return .schemaChanged
        }
    }

    /// The month start, the start of the 7-day window, and where the query begins: the earlier of
    /// the two, so the window still reaches into last month during a month's first days.
    private func bounds() -> (monthStart: Date, sevenDaysAgo: Date, queryStart: Date) {
        let current = now()
        let startOfMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: current))!
        let startOfToday = calendar.startOfDay(for: current)
        let sevenDaysAgo = calendar.date(byAdding: .day, value: -6, to: startOfToday)!
        return (startOfMonth, sevenDaysAgo, min(startOfMonth, sevenDaysAgo))
    }

    private func send(_ request: UsageHTTPRequest) -> UsageHTTPResponse? { http.send(request) }

    private static func statusMap(_ status: Int) -> APICostReadState? {
        switch UsageHTTPStatus(status) {
        case .ok: return nil
        case .signInRefused: return .keyRejected
        case .forbidden: return .notEligible
        case .rateLimited: return .rateLimited
        case .timedOut, .serverError: return .network
        case .changed: return .schemaChanged
        }
    }

    // MARK: - Anthropic

    /// GET /v1/organizations/cost_report — daily buckets, `amount` in cents as a decimal string.
    /// Anthropic's docs label this endpoint legacy but "remains supported", with no end date (checked
    /// 2026-11-25). Its successor, GET /v1/organizations/analytics/cost, is in beta behind the
    /// `anthropic-beta: analytics-usage-cost-2026-08-24` header and answers flat rows (`cost.amount`,
    /// `limit` counts rows, no empty days), so moving waits for it to leave beta and for a real
    /// admin-key read to check the new shape.
    private func readAnthropic(key: String) -> APICostReadState {
        let (monthStart, sevenDaysAgo, queryStart) = bounds()
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        var components = URLComponents(url: URL(string: "https://api.anthropic.com/v1/organizations/cost_report")!,
                                       resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "starting_at", value: iso.string(from: queryStart)),
            URLQueryItem(name: "bucket_width", value: "1d"),
            URLQueryItem(name: "limit", value: "31"),
        ]
        let request = UsageHTTPRequest(url: components.url!, method: .get,
            // An admin key goes in x-api-key; Anthropic keeps Authorization: Bearer for OAuth tokens.
            headers: ["x-api-key": key,
                      "anthropic-version": "2023-06-01",
                      "Content-Type": "application/json"],
            timeout: 10)
        guard let r = send(request) else { return .network }
        if let failure = Self.statusMap(r.status) { return failure }
        guard let root = UsageJSON.object(r.body),
              let buckets = root["data"] as? [[String: Any]] else { return .schemaChanged }

        var monthTotal = 0.0
        var weekTotal = 0.0
        for bucket in buckets {
            guard let rawResults = bucket["results"] as? [[String: Any]] else { return .schemaChanged }
            var dayTotal = 0.0
            for item in rawResults {
                // `amount` is a decimal string in cents (lowest units of `currency` USD).
                guard let amountString = UsageJSON.string(item["amount"]),
                      let cents = Double(amountString),
                      cents.isFinite, cents >= 0 else { return .schemaChanged }
                dayTotal += cents / 100
            }
            // Buckets are RFC 3339 day starts. A bucket that can't be placed can't be summed.
            guard let rawStart = bucket["starting_at"],
                  let start = UsageJSON.resetDateISO(rawStart) else { return .schemaChanged }
            if start >= monthStart { monthTotal += dayTotal }
            if start >= sevenDaysAgo { weekTotal += dayTotal }
        }
        return .ok(APIActualSpend(monthToDateUSD: monthTotal, last7DaysUSD: weekTotal, asOf: now()))
    }

    // MARK: - OpenAI

    /// GET /v1/organization/costs — daily buckets, `amount.value` already in USD.
    private func readOpenAI(key: String) -> APICostReadState {
        let (monthStart, sevenDaysAgo, queryStart) = bounds()
        var components = URLComponents(url: URL(string: "https://api.openai.com/v1/organization/costs")!,
                                       resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "start_time", value: String(Int(queryStart.timeIntervalSince1970))),
            URLQueryItem(name: "bucket_width", value: "1d"),
            URLQueryItem(name: "limit", value: "31"),
        ]
        let request = UsageHTTPRequest(url: components.url!, method: .get,
            headers: ["Authorization": "Bearer \(key)"],
            timeout: 10)
        guard let r = send(request) else { return .network }
        if let failure = Self.statusMap(r.status) { return failure }
        guard let root = UsageJSON.object(r.body),
              let buckets = root["data"] as? [[String: Any]] else { return .schemaChanged }

        var monthTotal = 0.0
        var weekTotal = 0.0
        for bucket in buckets {
            guard let rawResults = bucket["results"] as? [[String: Any]] else { return .schemaChanged }
            var dayTotal = 0.0
            for item in rawResults {
                guard let amount = item["amount"] as? [String: Any],
                      let value = (amount["value"] as? Double)
                        ?? (amount["value"] as? Int).map(Double.init)
                        ?? UsageJSON.string(amount["value"]).flatMap(Double.init),
                      value.isFinite, value >= 0 else { return .schemaChanged }
                dayTotal += value
            }
            guard let startTime = bucket["start_time"] as? Double, startTime.isFinite else { return .schemaChanged }
            let start = Date(timeIntervalSince1970: startTime)
            if start >= monthStart { monthTotal += dayTotal }
            if start >= sevenDaysAgo { weekTotal += dayTotal }
        }
        return .ok(APIActualSpend(monthToDateUSD: monthTotal, last7DaysUSD: weekTotal, asOf: now()))
    }
}
