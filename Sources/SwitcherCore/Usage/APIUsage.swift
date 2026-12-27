import Foundation

public enum APIVendor: String, CaseIterable, Codable, Identifiable, Sendable {
    case anthropic, openai, google, xai

    public var id: String { rawValue }

    public var usageProvider: UsageProvider {
        switch self {
        case .anthropic: .claude
        case .openai: .codex
        case .google: .gemini
        case .xai: .grok
        }
    }

    public static func matching(_ provider: UsageProvider) -> APIVendor? {
        allCases.first { $0.usageProvider == provider }
    }

    /// Only Codex rows can be marked as API-key accounts, so only OpenAI spend has local
    /// API-key logs to price (audit B-07, D-5).
    public var hasLogReader: Bool { self == .openai }

    /// The spend figure a budget is counted against.
    public enum BudgetBasis: Equatable, Sendable { case localLogs, actualSpend }

    /// OpenAI's budget counts the local-log estimate and Anthropic's the billing read. Google
    /// and xAI have neither, so a budget there could never show what is left: none is offered.
    public var budgetBasis: BudgetBasis? {
        switch self {
        case .openai: .localLogs
        case .anthropic: .actualSpend
        case .google, .xai: nil
        }
    }
}

/// What a billing read leaves of a budget.
public enum APIActualBudget: Equatable, Sendable {
    case remaining(Double)
    /// The billing read is summed by UTC calendar month; this budget runs on another cycle.
    case notCalendarMonth
}

public enum APIBudget: Codable, Equatable, Sendable {
    case balance(amountUSD: Double, asOf: Date, asOfDaySpentUSD: Double = 0)
    case quota(amountUSD: Double, resetDayOfMonth: Int)

    private enum CodingKeys: String, CodingKey {
        case kind, amountUSD, asOf, asOfDaySpentUSD, resetDayOfMonth
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let amount = try container.decode(Double.self, forKey: .amountUSD)
        switch try container.decode(String.self, forKey: .kind) {
        case "balance":
            self = .balance(amountUSD: amount, asOf: try container.decode(Date.self, forKey: .asOf),
                            asOfDaySpentUSD: try container.decodeIfPresent(
                                Double.self, forKey: .asOfDaySpentUSD) ?? 0)
        case "quota":
            self = .quota(amountUSD: amount,
                          resetDayOfMonth: try container.decode(Int.self, forKey: .resetDayOfMonth))
        default:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: container,
                                                    debugDescription: "Unknown API budget kind")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .balance(let amountUSD, let asOf, let asOfDaySpentUSD):
            try container.encode("balance", forKey: .kind)
            try container.encode(amountUSD, forKey: .amountUSD)
            try container.encode(asOf, forKey: .asOf)
            try container.encode(asOfDaySpentUSD, forKey: .asOfDaySpentUSD)
        case .quota(let amountUSD, let resetDayOfMonth):
            try container.encode("quota", forKey: .kind)
            try container.encode(amountUSD, forKey: .amountUSD)
            try container.encode(resetDayOfMonth, forKey: .resetDayOfMonth)
        }
    }

    public var amountUSD: Double {
        switch self {
        case .balance(let amount, _, _), .quota(let amount, _): amount
        }
    }
}

public enum APIKeyVaultAccessPolicy: String, Codable, CaseIterable, Sendable {
    case standard, strong
}

public struct APIKeyEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let vendor: APIVendor
    public let nickname: String
    public let last4: String
    public let createdAt: Date
    /// The stored label failed to decode; nickname carries the account ID tail and the entry
    /// stays deletable (audit B-06).
    public let isUnreadable: Bool
    /// Admin billing keys live in the same vault but answer only read-only cost reads —
    /// they are never bound to a request-running profile, and the refresh path reads them
    /// through `revealUnattended` instead of the interactive `reveal`.
    public let isAdmin: Bool

    public init(id: String, vendor: APIVendor, nickname: String, last4: String, createdAt: Date,
                isUnreadable: Bool = false, isAdmin: Bool = false) {
        self.id = id
        self.vendor = vendor
        self.nickname = nickname
        self.last4 = last4
        self.createdAt = createdAt
        self.isUnreadable = isUnreadable
        self.isAdmin = isAdmin
    }
}

public protocol APIKeyVault: Sendable {
    func register(vendor: APIVendor, nickname: String, key: String, admin: Bool) async throws -> APIKeyEntry
    func list() async throws -> [APIKeyEntry]
    func reveal(id: String) async throws -> String
    /// Unattended read for the periodic cost query — admin entries only. Regular keys must
    /// keep their interactive `reveal` path so a background refresh can never silently
    /// surface a request-capable secret.
    func revealUnattended(id: String) async throws -> String
    func delete(id: String) async throws
}

public extension APIKeyVault {
    func register(vendor: APIVendor, nickname: String, key: String) async throws -> APIKeyEntry {
        try await register(vendor: vendor, nickname: nickname, key: key, admin: false)
    }
}

public struct APIKeyAccountKey: Hashable, Sendable {
    public let provider: UsageProvider
    public let accountKey: String

    public init(provider: UsageProvider, accountKey: String) {
        self.provider = provider
        self.accountKey = accountKey
    }
}

public struct APIDailySpend: Codable, Equatable, Sendable {
    public let day: String
    public let amountUSD: Double

    public init(day: String, amountUSD: Double) {
        self.day = day
        self.amountUSD = amountUSD
    }
}

public struct APIUsageEstimate: Equatable, Sendable {
    public let hasAPIKeyAccounts: Bool
    public let spendIsComplete: Bool
    public let spendLast7DaysUSD: Double?
    public let dailyRateUSD: Double?
    public let medianDailyRate14DaysUSD: Double?
    public let dailySpend: [APIDailySpend]
    /// No estimate yet because this vendor's logs are still being read (not because a price is unknown).
    public let isReadingLogs: Bool
    /// Only vendors with a log reader can estimate spend from local logs (audit B-07, D-5).
    public let isEstimable: Bool
    /// The first UTC day the stored usage is complete from, when known.
    public let coverageStartDay: String?
    /// When the learning data was last deleted; nothing older is in the figures.
    public let countedFrom: Date?

    public init(hasAPIKeyAccounts: Bool, spendIsComplete: Bool, spendLast7DaysUSD: Double?,
                dailyRateUSD: Double?, medianDailyRate14DaysUSD: Double?,
                dailySpend: [APIDailySpend], isReadingLogs: Bool = false,
                isEstimable: Bool = true, coverageStartDay: String? = nil, countedFrom: Date? = nil) {
        self.countedFrom = countedFrom
        self.isReadingLogs = isReadingLogs
        self.isEstimable = isEstimable
        self.coverageStartDay = coverageStartDay
        self.hasAPIKeyAccounts = hasAPIKeyAccounts
        self.spendIsComplete = spendIsComplete
        self.spendLast7DaysUSD = spendLast7DaysUSD
        self.dailyRateUSD = dailyRateUSD
        self.medianDailyRate14DaysUSD = medianDailyRate14DaysUSD
        self.dailySpend = dailySpend
    }
}

public enum APIUsageEstimator {
    /// - Parameters:
    ///   - incompleteAccounts: accounts whose logs still have unread bytes. A vendor with one of
    ///     them gets no spend figures: a partial sum would look like a complete one.
    ///   - coverageStartDay: the first day the stored usage is complete from, passed through for
    ///     `APIBudgetMath.remaining`.
    ///   - countedFrom: when the learning data was deleted, passed through too. While that lies inside the
    ///     last 7 or 14 days, the total or the median of those days is nil (a partial one would look
    ///     complete), and the daily rate is over the time since, nil until that is a day.
    public static func estimate(records: [SuggestionLogUsage], apiKeyAccounts: Set<APIKeyAccountKey>,
                                catalog: SuggestionCatalog, now: Date,
                                incompleteAccounts: Set<APIKeyAccountKey> = [],
                                coverageStartDay: String? = nil,
                                countedFrom: Date? = nil) -> [APIVendor: APIUsageEstimate] {
        let today = SuggestionRetention.utcDay(now)
        let calendar = utcCalendar
        let startOfToday = calendar.startOfDay(for: now)
        let firstRecent = calendar.date(byAdding: .day, value: -13, to: startOfToday) ?? now
        let firstBudget = calendar.date(byAdding: .day, value: -34, to: startOfToday) ?? now
        let firstRecentDay = SuggestionRetention.utcDay(firstRecent)
        let firstBudgetDay = SuggestionRetention.utcDay(firstBudget)
        let deletedOn = countedFrom.map(SuggestionRetention.utcDay) ?? ""
        var result: [APIVendor: APIUsageEstimate] = [:]

        for vendor in APIVendor.allCases {
            let accounts = Set(apiKeyAccounts.filter { APIVendor.matching($0.provider) == vendor })
            let hasUnloggedAccounts = accounts.contains {
                $0.provider != .claude && $0.provider != .codex
            }
            let isReadingLogs = !accounts.isDisjoint(with: incompleteAccounts)
            var daily: [String: Double] = [:]
            var unknownBudgetPrice = hasUnloggedAccounts || isReadingLogs
            var unknownRecentPrice = hasUnloggedAccounts || isReadingLogs
            var unknownSevenDayPrice = hasUnloggedAccounts || isReadingLogs
            var usedBeforeWindow = false
            let firstSeven = SuggestionRetention.utcDay(
                calendar.date(byAdding: .day, value: -6, to: startOfToday) ?? now)
            for record in records where record.day >= firstBudgetDay && record.day <= today
                && (record.provider == .claude || record.provider == .codex)
                && record.subscription != true
                && accounts.contains(APIKeyAccountKey(provider: record.provider, accountKey: record.accountRef)) {
                if record.day < firstSeven { usedBeforeWindow = true }
                guard let cost = cost(of: record, catalog: catalog) else {
                    unknownBudgetPrice = true
                    if record.day >= firstRecentDay { unknownRecentPrice = true }
                    if record.day >= firstSeven { unknownSevenDayPrice = true }
                    continue
                }
                daily[record.day, default: 0] += cost
            }

            let days = (0..<14).compactMap { calendar.date(byAdding: .day, value: -$0, to: startOfToday) }
                .map(SuggestionRetention.utcDay)
            let values = days.map { daily[$0, default: 0] }
            let sevenDaySpend = days.prefix(7).reduce(0) { $0 + daily[$1, default: 0] }
            let sorted = values.sorted()
            let median = (sorted[6] + sorted[7]) / 2
            let sevenDayValue = unknownSevenDayPrice ? nil : sevenDaySpend
            // The rate divides by the days this vendor has been in use inside the 7-day window, quiet
            // days included, not a flat 7 (audit B-07): a first day at $14 is $14 a day, not $2. Use
            // recorded anywhere in the retained history before the window, priced or not, means all
            // seven days count: an account that rested for weeks is not a new one. The log coverage
            // can't stand in for the first day — it starts 13 days behind the first pass, always
            // before the window.
            var coveredDays = Double(usedBeforeWindow
                ? 7 : days.prefix(7).lastIndex { daily[$0] != nil }.map { $0 + 1 } ?? 7)
            // A deletion inside those seven days hides whether it was in use before; it is taken to have
            // been, and the time since is all there is to go by.
            if let countedFrom, deletedOn >= firstSeven {
                coveredDays = now.timeIntervalSince(countedFrom) / 86_400
            }
            result[vendor] = APIUsageEstimate(
                hasAPIKeyAccounts: !accounts.isEmpty,
                spendIsComplete: !unknownBudgetPrice,
                spendLast7DaysUSD: deletedOn >= firstSeven ? nil : sevenDayValue,
                dailyRateUSD: coveredDays < 1 ? nil : sevenDayValue.map { $0 / coveredDays },
                medianDailyRate14DaysUSD: unknownRecentPrice || deletedOn >= firstRecentDay ? nil : median,
                dailySpend: unknownBudgetPrice ? [] : daily.keys.sorted()
                    .map { APIDailySpend(day: $0, amountUSD: daily[$0] ?? 0) },
                isReadingLogs: isReadingLogs, isEstimable: vendor.hasLogReader,
                coverageStartDay: coverageStartDay, countedFrom: countedFrom)
        }
        return result
    }

    /// The estimate after one pass over the logs, which knows what of it is unread and from when it counts.
    public static func estimate(records: [SuggestionLogUsage], apiKeyAccounts: Set<APIKeyAccountKey>,
                                catalog: SuggestionCatalog, now: Date,
                                pass: SuggestionLogPass) -> [APIVendor: APIUsageEstimate] {
        estimate(records: records, apiKeyAccounts: apiKeyAccounts, catalog: catalog, now: now,
                 incompleteAccounts: pass.failed ? apiKeyAccounts : pass.pendingAccounts,
                 coverageStartDay: SuggestionLogPass.coverageStartDay(firstPassDay: pass.firstPassDay),
                 countedFrom: pass.countedFrom)
    }

    private struct HistoricalModelPrice {
        let inputPerMTok: Double
        let cachedReadPerMTok: Double
        let outputPerMTok: Double
    }

    /// Retired model prices from prior bundled `model-tf` snapshots so retained 35-day local API
    /// usage logs stay priceable after a catalog refresh without re-entering recommendations.
    private static let historicalPrices: [String: HistoricalModelPrice] = {
        let fable51 = HistoricalModelPrice(inputPerMTok: 10, cachedReadPerMTok: 0.25, outputPerMTok: 50)
        let gpt6Astra = HistoricalModelPrice(inputPerMTok: 10, cachedReadPerMTok: 1, outputPerMTok: 50)
        let gpt61Sol = HistoricalModelPrice(inputPerMTok: 2, cachedReadPerMTok: 0.1, outputPerMTok: 10)
        return [
            "claude-fable-5-1": fable51, "claude/claude-fable-5-1": fable51,
            "gpt-6-astra": gpt6Astra, "openai/gpt-6-astra": gpt6Astra,
            "gpt-6.1-sol": gpt61Sol, "openai/gpt-6.1-sol": gpt61Sol,
        ]
    }()

    private static func cost(of record: SuggestionLogUsage, catalog: SuggestionCatalog) -> Double? {
        let model = catalog.models.first { $0.key == record.model || $0.model == record.model }
        let cachedCreation = record.cachedCreationTokens ?? 0
        let cached = record.cachedInputTokens
        let output = record.outputTokens
        guard record.inputTokens >= 0, cached >= 0, cachedCreation >= 0, output >= 0 else { return nil }
        let inputBase: Int64
        if record.provider == .codex {
            guard record.inputTokens >= cached else { return nil }
            inputBase = record.inputTokens - cached
        } else {
            inputBase = record.inputTokens
        }
        let hour = record.cachedCreation1hTokens ?? 0
        guard (0...cachedCreation).contains(hour) else { return nil }
        // Writing to the cache costs more than plain input: 1.25 times for five minutes, twice for an hour.
        let input = Double(inputBase) + Double(cachedCreation - hour) * 1.25 + Double(hour) * 2
        if input == 0 && cached == 0 && output == 0 { return 0 }
        let inputPrice: Double?
        let cachedReadPrice: Double?
        let outputPrice: Double?
        if let model {
            func price(_ code: String) -> Double? {
                model.values.first(where: { $0.code == code })?.number
            }
            inputPrice = price("inputPricePerMTok")
            cachedReadPrice = price("cachedReadPricePerMTok")
            outputPrice = price("outputPricePerMTok")
        } else if let historical = historicalPrices[record.model] {
            inputPrice = historical.inputPerMTok
            cachedReadPrice = historical.cachedReadPerMTok
            outputPrice = historical.outputPerMTok
        } else {
            return nil
        }
        guard (input == 0 || inputPrice != nil),
              (cached == 0 || cachedReadPrice != nil),
              (output == 0 || outputPrice != nil) else { return nil }
        let inputCost: Double = input * (inputPrice ?? 0) / 1_000_000
        let cachedCost: Double = Double(cached) * (cachedReadPrice ?? 0) / 1_000_000
        let outputCost: Double = Double(output) * (outputPrice ?? 0) / 1_000_000
        let amount: Double = inputCost + cachedCost + outputCost
        return amount.isFinite && amount >= 0 ? amount : nil
    }


    private static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }
}

public enum APIBudgetMath {
    public static func utcDay(_ date: Date) -> String {
        SuggestionRetention.utcDay(date)
    }

    /// - Parameters:
    ///   - coverageStartDay: the first day `spending` is complete from. A budget that started before it
    ///     cannot be worked out, so the answer is nil.
    ///   - countedFrom: when the learning data was deleted; the same goes for a budget from before that. One
    ///     entered later that day can be: its baseline is what was counted by then.
    public static func remaining(_ budget: APIBudget, spending: [APIDailySpend], now: Date,
                                 coverageStartDay: String? = nil, countedFrom: Date? = nil) -> Double? {
        let amount = budget.amountUSD
        guard amount.isFinite, amount >= 0,
              spending.allSatisfy({ $0.amountUSD.isFinite && $0.amountUSD >= 0 }) else { return nil }
        let start: Date
        let baselineDay: String?
        let baselineAmount: Double
        switch budget {
        case .balance(_, let asOf, let asOfDaySpentUSD):
            guard asOf <= now, asOfDaySpentUSD.isFinite, asOfDaySpentUSD >= 0 else { return nil }
            start = asOf
            let earliest = SuggestionRetention.utcDay(now.addingTimeInterval(-34 * 86_400))
            guard SuggestionRetention.utcDay(asOf) >= earliest else { return nil }
            baselineDay = SuggestionRetention.utcDay(asOf)
            baselineAmount = asOfDaySpentUSD
        case .quota(_, let resetDay):
            guard let cycle = monthlyCycleStart(resetDayOfMonth: resetDay, now: now) else { return nil }
            start = cycle
            baselineDay = nil
            baselineAmount = 0
        }
        let firstDay = SuggestionRetention.utcDay(start)
        if let coverageStartDay, coverageStartDay > firstDay { return nil }
        if let countedFrom, countedFrom > start { return nil }
        let today = SuggestionRetention.utcDay(now)
        let used = spending.filter { $0.day >= firstDay && $0.day <= today }
            .reduce(0.0) { total, daily in
                let amount = daily.day == baselineDay
                    ? max(0, daily.amountUSD - baselineAmount)
                    : daily.amountUSD
                return total + amount
            }
        guard used.isFinite else { return nil }
        return max(0, amount - used)
    }

    /// The same by an estimate from the local logs; nil while it is not complete.
    public static func remaining(_ budget: APIBudget, estimate: APIUsageEstimate?, now: Date) -> Double? {
        guard let estimate, estimate.hasAPIKeyAccounts, estimate.spendIsComplete else { return nil }
        return remaining(budget, spending: estimate.dailySpend, now: now,
                         coverageStartDay: estimate.coverageStartDay, countedFrom: estimate.countedFrom)
    }

    /// A budget against the month's actual spend from a billing read. Only a monthly quota that
    /// resets on day 1 covers the same days as that figure; nil for figures that can't be used.
    public static func actualRemaining(_ budget: APIBudget, monthToDateUSD: Double) -> APIActualBudget? {
        let amount = budget.amountUSD
        guard amount.isFinite, amount >= 0, monthToDateUSD.isFinite, monthToDateUSD >= 0 else { return nil }
        switch budget {
        case .balance:
            return .notCalendarMonth
        case .quota(_, let resetDay):
            guard (1...31).contains(resetDay) else { return nil }
            return resetDay == 1 ? .remaining(max(0, amount - monthToDateUSD)) : .notCalendarMonth
        }
    }

    /// The same from a billing read. A read taken in an earlier UTC month is last month's total:
    /// against this month's quota it says nothing, so it yields nil until a new read replaces it.
    public static func actualRemaining(_ budget: APIBudget, spend: APIActualSpend, now: Date) -> APIActualBudget? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard calendar.isDate(spend.asOf, equalTo: now, toGranularity: .month) else { return nil }
        return actualRemaining(budget, monthToDateUSD: spend.monthToDateUSD)
    }

    public static func monthlyCycleStart(resetDayOfMonth: Int, now: Date) -> Date? {
        guard (1...31).contains(resetDayOfMonth) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = calendar.dateComponents([.year, .month], from: now)
        guard let monthStart = calendar.date(from: components),
              let currentStart = date(day: resetDayOfMonth, inMonthContaining: monthStart, calendar: calendar)
        else { return nil }
        if now >= currentStart { return currentStart }
        guard let previousMonth = calendar.date(byAdding: .month, value: -1, to: monthStart) else { return nil }
        return date(day: resetDayOfMonth, inMonthContaining: previousMonth, calendar: calendar)
    }

    public static func daysLeft(remainingUSD: Double, dailyRateUSD: Double?) -> Int? {
        guard remainingUSD.isFinite, remainingUSD >= 0,
              let dailyRateUSD, dailyRateUSD.isFinite, dailyRateUSD > 0 else { return nil }
        let days = ceil(remainingUSD / dailyRateUSD)
        // Converting an out-of-range Double traps; a count that large is no estimate anyway.
        guard days.isFinite, days < Double(Int32.max) else { return nil }
        return Int(days)
    }

    /// What a prepaid balance entered at `now` is measured from: today's spend so far, already paid
    /// out of that balance. nil while the estimate can't tell — none yet, logs still being read, or
    /// a price unknown — since a 0 saved then would take today's spend off the balance again (U-08).
    public static func balanceBaseline(_ estimate: APIUsageEstimate?, at now: Date) -> Double? {
        guard let estimate, estimate.spendIsComplete else { return nil }
        let today = utcDay(now)
        return estimate.dailySpend.filter { $0.day == today }.reduce(0.0) { $0 + $1.amountUSD }
    }

    /// What is left of `vendor`'s budget, counted against the figure the API tab counts it against
    /// (`APIVendor.budgetBasis`): the complete local-log estimate, or this month's billing read.
    /// nil when that figure isn't known or can't cover the budget's cycle.
    public static func budgetRemaining(_ budget: APIBudget, vendor: APIVendor, estimate: APIUsageEstimate?,
                                       actual: APICostReadState?, now: Date) -> Double? {
        switch vendor.budgetBasis {
        case .localLogs:
            return remaining(budget, estimate: estimate, now: now)
        case .actualSpend:
            guard case .ok(let spend) = actual,
                  case .remaining(let left) = actualRemaining(budget, spend: spend, now: now) else { return nil }
            return left
        case nil:
            return nil
        }
    }

    public static func showUsageListBalance(usedPercent: Double, remainingUSD: Double?) -> Bool {
        usedPercent.isFinite && usedPercent >= 95
            && remainingUSD.map { $0.isFinite && $0 > 0 } == true
    }

    public static func showSubscriptionRoom(dailyRateUSD: Double?, medianDailyRateUSD: Double?,
                                            subscriptionWindows: [UsageWindow]) -> Bool {
        guard let dailyRateUSD, let medianDailyRateUSD,
              dailyRateUSD.isFinite, medianDailyRateUSD.isFinite,
              dailyRateUSD > medianDailyRateUSD, !subscriptionWindows.isEmpty else { return false }
        return subscriptionWindows.allSatisfy { $0.usedPercent.isFinite && $0.usedPercent < 50 }
    }

    private static func date(day: Int, inMonthContaining month: Date, calendar: Calendar) -> Date? {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return nil }
        var components = calendar.dateComponents([.year, .month], from: month)
        components.day = min(day, range.count)
        return calendar.date(from: components)
    }
}
