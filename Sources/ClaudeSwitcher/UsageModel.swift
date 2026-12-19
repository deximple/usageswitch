import Foundation
import SwiftUI
import SwitcherCore

/// Usage tab state. Reads run off the main thread, sequentially, and a slower read never overwrites
/// a newer one. Usage is display-only: nothing switches, launches or signs out on a limit.
@MainActor
final class UsageModel: ObservableObject {
    enum Segment: String { case guide, all }

    @Published private(set) var usages: [AccountUsage] = [] {
        didSet {
            barMarks = UsageBarMemory.update(barMarks, usages: usages,
                                             warnAt: Double(settings.usageWarnPercent), now: Date())
            lastMenuBarTitle = menuBarTitle
        }
    }
    /// Last menu bar usage title observed; compared on each tick so expired readings clear promptly.
    private var lastMenuBarTitle: String?
    /// What each bar showed at the last reading (`UsageBarMemory`); memory only.
    private var barMarks: [String: UsageBarMemory.Mark] = [:]
    /// Which providers are on this Mac; empty until the first refresh finishes.
    @Published private(set) var installations: [UsageInstallation] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var nextRefresh = Date().addingTimeInterval(300)
    private(set) var refreshedWithoutClaudeStatus = false
    /// Drain speed per window key; `unknown` until two readings line up.
    @Published private(set) var pace: [String: UsagePace.Reading] = [:]
    @Published private(set) var suggestionLogHints: [String: SuggestionLogSummary.Hint] = [:]
    @Published private(set) var apiUsageEstimates: [APIVendor: APIUsageEstimate] = [:]
    /// Actual spend from registered admin billing keys; a vendor absent here falls back
    /// to the local-log estimate. `.keyRejected`/`.notEligible` etc. are published too —
    /// the UI explains them rather than silently dropping back to the estimate.
    @Published private(set) var apiActualSpends: [APIVendor: APICostReadState] = [:]
    /// Guide / All Usage, not persisted.
    @Published var segment: Segment
    /// Whether the collapsed Guide auxiliary is open; memory only, starts closed.
    @Published var guideExpanded = false
    /// Whether the Guide's "why this suggestion" comparison is unfolded; memory only.
    @Published var guideBasisExpanded = false
    let isDemo: Bool

    private let settings: SwitcherModel
    private var generation = 0
    private var abandonedRefreshes = 0
    private var abandonedRefreshGenerations: Set<Int> = []
    private var pendingRefresh = false
    /// The in-flight refresh; invalidations cancel it so superseded work can't
    /// overwrite newer values.
    private var refreshTask: Task<Void, Never>?
    private var suggestionStore: SuggestionStateStore?
    private var suggestionStateTask: Task<Void, Never>?
    private var suggestionLogReader: SuggestionLogReader?
    private var suggestionLogTask: Task<Void, Never>?
    private var logReadGate = SuggestionLogReadGate()
    private var adminCostTask: Task<Void, Never>?
    /// Billing reads are throttled: daily buckets don't move within minutes, and the
    /// admin APIs are quota'd. 30 minutes per vendor.
    private var lastAdminCostRead: [APIVendor: Date] = [:]
    /// The admin-key vendors the API tab last reported, and a counter bumped when they change.
    private var knownAdminVendors: Set<APIVendor>?
    private var adminKeysRevision = 0
    private static let adminCostInterval: TimeInterval = 1800
    /// Original fixture rows for consent substitution — demo never destroys them.
    private var demoRows: [AccountUsage] = []
    private var demoLogHints: [String: SuggestionLogSummary.Hint] = [:]
    private(set) var claudeBindings: [ClaudeProfileBinding]
    private var timer: Timer?
    /// When the in-flight (or last) read began; the refresh policy compares resets against it.
    private var lastReadStartedAt: Date?
    private var refreshStartedAt: Date?
    /// Last ok sample per window key, for pace. Session-scoped: a restart starts over.
    private var previousSamples: [String: UsagePace.Sample] = [:]
    /// Window keys that already alerted, per `UsageAlerts` hysteresis rules.
    /// Limits already warned about. Loaded from the store on first use, saved when it changes.
    private var alertState: UsageAlertState?
    /// Set when the store write failed; cleared when a later save succeeds.
    private var alertStateNeedsSave = false
    private var alertStateLoaded = false
    private let antigravityTokenCache = AntigravityAccessTokenCache()
    private let geminiTokenCache = GeminiAccessTokenCache()
    private let geminiClientFinder = GeminiOAuthClientFinder()
    private let antigravityScreenCache = AntigravityUsageScreenCache()
    private let cursorRenewalAttempts = CursorRenewalAttemptCache()
    /// Short re-reads after the Mac wakes with the network still down; the rules are the core's.
    private var wakeRecovery = UsageWakeRecovery()

    static let interval: TimeInterval = 300
    static let tick: TimeInterval = 30
    private static let suggestionCatalog = try? SuggestionCatalog.bundled()

    /// The level this window's bar showed at the last reading, when it still applies.
    func heldBarRole(_ usage: AccountUsage, _ window: UsageWindow) -> UsageBarPalette.Role? {
        UsageBarMemory.previous(for: window, of: usage, warnAt: Double(settings.usageWarnPercent),
                                in: barMarks)
    }

    init(settings: SwitcherModel) {
        self.settings = settings
        segment = .guide
        isDemo = false
        claudeBindings = settings.claudeUsageProfiles
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: Self.tick, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickNow() }
        }
        // The model lives as long as the app, so the observer is never removed.
        _ = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemDidWake() }
        }
    }

    init(demo: [AccountUsage], segment: Segment = .guide, isRefreshing: Bool = false,
         settings: SwitcherModel) {
        self.settings = settings
        self.segment = segment
        claudeBindings = settings.claudeUsageProfiles
        usages = demo
        // Inventory comes from the fixture rows only — a demo never runs live discovery.
        let fixtureRoot = URL(fileURLWithPath: "/usage-switch-fixture")
        installations = UsageProvider.allCases.filter { provider in demo.contains { $0.provider == provider } }
            .map {
                UsageInstallation(provider: $0, cli: fixtureRoot.appendingPathComponent("bin/\($0.rawValue)"),
                                  app: [.claude, .codex, .cursor].contains($0)
                                    ? fixtureRoot.appendingPathComponent("\($0.rawValue).app") : nil)
            }
        demoRows = demo
        self.isRefreshing = isRefreshing
        isDemo = true
    }

    /// Opens or closes the Guide. It is the user's own, occasional action: what the Guide shows
    /// arrives and the list makes room, instead of the screen being replaced.
    func toggleGuide(reduceMotion: Bool) {
        withAnimation(Motion.animation(guideExpanded ? .dismiss : .reveal, reduceMotion: reduceMotion)) {
            guideExpanded.toggle()
        }
    }

    /// Demo only (`--ui-fixture usage-motion`): replays what moves — a read in flight, a new
    /// reading, the Guide opening and closing — one step every `step` seconds, to look at with
    /// `--motion-scale`. `readings` are the same accounts at different times.
    func playMotionDemo(readings: [[AccountUsage]], step: TimeInterval) {
        guard isDemo, !readings.isEmpty else { return }
        timer = Timer.scheduledTimer(withTimeInterval: step, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.advanceMotionDemo(readings) }
        }
    }

    private var motionDemoStep = 0

    private func advanceMotionDemo(_ readings: [[AccountUsage]]) {
        switch motionDemoStep % 4 {
        case 0:
            isRefreshing = true
        case 1:
            isRefreshing = false
            usages = readings[(motionDemoStep / 4 + 1) % readings.count]
        default:
            toggleGuide(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
        motionDemoStep += 1
    }

    var pins: Set<String> { Set(settings.usagePins) }

    /// Usage rows the user could still act on. Expired Claude Desktop snapshots and
    /// signed-out Codex accounts stay visible in the list but never feed a suggestion —
    /// a suggestion the user can't act on is noise. Applied at every entry point so the
    /// line, the badge and the recorded candidate can't disagree.
    func suggestionUsages(now: Date = Date()) -> [AccountUsage] {
        let signedOut = Set((AppModel.codex.status?.accounts ?? [])
            .filter { $0.state == .signedOut }.map(\.id))
        let saved = settings.status?.accounts ?? []
        let eligible = usages.filter {
            SuggestionEligibility.usable($0, claudeAccounts: saved,
                                         codexSignedOutIDs: signedOut, now: now)
        }
        return ClaudeDefaultCLI.shown(eligible, savedAccountIDs: Set(saved.map(\.id)))
    }

    func suggestionResult(now: Date = Date()) -> SuggestionResult {
        suggestionReport(now: now).result
    }

    /// The pick together with every account it was weighed against or left out.
    func suggestionReport(eligible: [AccountUsage]? = nil, now: Date = Date()) -> SuggestionReport {
        guard let catalog = Self.suggestionCatalog else {
            return SuggestionReport(result: .none(.noCatalogMatch))
        }
        return SuggestionEngine.report(
            mode: settings.effectiveSuggestionMode(now: now),
            task: settings.suggestionTask,
            catalog: catalog,
            harnessMap: .standard,
            usages: eligible ?? suggestionUsages(now: now),
            pace: pace,
            now: now,
            warnThreshold: Double(settings.usageWarnPercent))
    }

    /// The Guide's wording for the current report; `label` is the name each row shows.
    func suggestionExplanation(report: SuggestionReport? = nil, now: Date = Date(),
                               label: (AccountUsage) -> String) -> SuggestionText.Explanation? {
        guard let catalog = Self.suggestionCatalog else { return nil }
        return SuggestionText.explanation(
            for: report ?? suggestionReport(now: now), usages: usages, catalog: catalog, now: now,
            label: label, recentEffort: { self.suggestionLogEffort(for: $0, now: now) })
    }

    /// Limits on course to empty before their reset, across the shown readings.
    func suggestionRunOuts(now: Date = Date()) -> [SuggestionOutlook.RunOut] {
        SuggestionOutlook.runOuts(usages: shownUsages, pace: pace, now: now,
                                  warnThreshold: Double(settings.usageWarnPercent))
    }

    /// Limits on course to empty before their reset, worded for the Guide. Readings of every
    /// listed account count here — a forecast is about a limit, not about switching to it.
    func suggestionOutlookLines(runOuts: [SuggestionOutlook.RunOut]? = nil, now: Date = Date(),
                                label: (AccountUsage) -> String) -> [SuggestionText.OutlookLine] {
        SuggestionText.outlookLines(
            runOuts ?? suggestionRunOuts(now: now),
            usages: shownUsages, now: now, label: label)
    }

    /// For accounts on course to run out: the combination their logs say they mostly ran in
    /// the last day, with a lighter one beside it.
    func suggestionLighterLines(runOuts: [SuggestionOutlook.RunOut]? = nil, now: Date = Date(),
                                label: (AccountUsage) -> String) -> [String] {
        guard let catalog = Self.suggestionCatalog else { return [] }
        let listed = shownUsages
        let resolvedRunOuts = runOuts ?? suggestionRunOuts(now: now)
        let hints = Dictionary(listed.compactMap { usage in
            suggestionLogHint(for: usage, now: now).map { (usage.id, $0) }
        }, uniquingKeysWith: { first, _ in first })
        return SuggestionText.lighterLines(
            SuggestionOutlook.lighterOptions(runOuts: resolvedRunOuts, hints: hints, catalog: catalog,
                                             task: settings.suggestionTask),
            usages: listed, catalog: catalog, label: label)
    }

    /// With no pick: actionable accounts the catalog can't rank that still have room.
    func suggestionOtherToolLines(report: SuggestionReport? = nil, eligible: [AccountUsage]? = nil,
                                  now: Date = Date(), label: (AccountUsage) -> String) -> [String] {
        guard let catalog = Self.suggestionCatalog else { return [] }
        let resolvedEligible = eligible ?? suggestionUsages(now: now)
        let resolvedReport = report ?? suggestionReport(eligible: resolvedEligible, now: now)
        return SuggestionText.otherToolLines(
            SuggestionOutlook.otherTools(report: resolvedReport, usages: resolvedEligible,
                                         catalog: catalog, pace: pace, now: now,
                                         warnThreshold: Double(settings.usageWarnPercent)),
            usages: resolvedEligible, now: now, label: label)
    }

    /// Actionable accounts holding a limit reset worth pointing out: left out with a limit
    /// fully used, or with a reset about to expire. Text only — the app never uses a reset.
    func suggestionResetTicketLines(report: SuggestionReport? = nil, eligible: [AccountUsage]? = nil,
                                    now: Date = Date(), label: (AccountUsage) -> String) -> [String] {
        let resolvedEligible = eligible ?? suggestionUsages(now: now)
        let resolvedReport = report ?? suggestionReport(eligible: resolvedEligible, now: now)
        return SuggestionText.resetTicketLines(
            SuggestionOutlook.resetTickets(report: resolvedReport, usages: resolvedEligible,
                                           now: now),
            usages: resolvedEligible, now: now, label: label)
    }

    /// The pick's weekly or monthly limit as a daily allowance, when it has one.
    func suggestionBudgetLine(report: SuggestionReport? = nil, now: Date = Date()) -> String? {
        SuggestionText.budgetLine(SuggestionOutlook.budget(
            for: (report ?? suggestionReport(now: now)).options.first, usages: usages, now: now))
    }

    func hasSuggestion(now: Date = Date()) -> Bool {
        let result = suggestionResult(now: now)
        switch result {
        case .suggest, .neutral:
            return true
        case .none where SuggestionGuideFallback.shouldShowLegacyProposal(
            for: result):
            return !UsageGuidance.proposals(suggestionUsages(now: now), now: now,
                                            warnAt: Double(settings.usageWarnPercent)).isEmpty
        case .none:
            return false
        }
    }

    func suggestionCandidateIdentity(now: Date = Date()) -> String? {
        guard let candidate = suggestionCandidate(now: now) else { return nil }
        return Self.suggestionIdentity(provider: candidate.provider, accountKey: candidate.accountKey,
                                       model: candidate.model, effort: candidate.effort)
    }

    /// Claude's and the running Codex account's combinations: either one in use mutes the dot (audit G-05).
    func activeSuggestionCandidateIdentities() -> Set<String> {
        guard !isDemo else { return [] }
        let running = AppModel.codex.status?.accounts.first(where: { $0.state == .running })?.id
        let active = SuggestionQuietSignal.activeUsages(usages, claudeSignedIn: settings.status?.activeAccount != nil,
                                                        runningCodexAccountID: running)
        return Set(active.compactMap { usage -> String? in
            guard let accountKey = stateStore().accountKey(for: usage.accountRef) else { return nil }
            let hint = suggestionLogReader?.accountRefKey(for: usage.accountRef)
                .flatMap { suggestionLogHints[$0] }
            return Self.suggestionIdentity(provider: usage.provider, accountKey: accountKey,
                                           model: hint?.model, effort: hint?.effort)
        })
    }

    private static func suggestionIdentity(provider: UsageProvider, accountKey: String,
                                            model: String?, effort: String?) -> String {
        [provider.rawValue, accountKey, model ?? "", effort ?? ""]
            .map { "\($0.utf8.count):\($0)" }
            .joined(separator: "|")
    }

    func suggestionCandidate(now: Date = Date()) -> SuggestionCandidate? {
        guard !isDemo else { return nil }
        let accountID: String
        let modelKey: String
        let effort: String?
        switch suggestionResult(now: now) {
        case .suggest(let id, _, let key, let value, _, _),
             .neutral(let id, _, let key, let value, _, _):
            accountID = id
            modelKey = key
            effort = value
        case .none:
            return nil
        }
        guard let usage = usages.first(where: { $0.id == accountID }),
              let accountKey = stateStore().accountKey(for: usage.accountRef) else { return nil }
        return SuggestionCandidate(provider: usage.provider, accountKey: accountKey,
                                   model: modelKey, effort: effort)
    }

    /// The Claude Desktop account a suggestion resolves to, when the user could switch to
    /// it. Only Claude app accounts have a switch engine — other providers and the CLI row
    /// can't be actioned, and the active account is never offered. Eligibility is already
    /// enforced upstream (the engine only sees usable accounts), so a returned target is
    /// guaranteed switchable.
    func suggestionSwitchTarget(result: SuggestionResult? = nil, now: Date = Date()) -> AccountStatus? {
        let accountID: String
        switch result ?? suggestionResult(now: now) {
        case .suggest(let id, _, _, _, _, _), .neutral(let id, _, _, _, _, _):
            accountID = id
        case .none:
            return nil
        }
        guard let usage = usages.first(where: { $0.id == accountID }),
              usage.provider == .claude, usage.accountRef.hasPrefix("app:") else { return nil }
        let id = String(usage.accountRef.dropFirst("app:".count))
        guard let account = settings.status?.accounts.first(where: { $0.id == id }),
              !account.isActive else { return nil }
        return account
    }

    func recordSuggestionShownIfNeeded(now: Date = Date()) {
        guard !isDemo, guideExpanded, let candidate = suggestionCandidate(now: now) else { return }
        _ = stateStore().recordSuggestionShown(candidate, now: now)
    }

    func suggestionUsageSnapshot() -> [SuggestionUsageSnapshot] {
        guard !isDemo else { return [] }
        let store = stateStore()
        let snapshots: [SuggestionUsageSnapshot] = usages.filter { $0.state == .ok }
            .flatMap { usage -> [SuggestionUsageSnapshot] in
                guard let accountKey = store.accountKey(for: usage.accountRef) else { return [] }
                return usage.windows.filter {
                    $0.usedPercent.isFinite && (0...100).contains($0.usedPercent)
                }.map { window in
                    SuggestionUsageSnapshot(provider: usage.provider, accountKey: accountKey,
                        windowKey: SuggestionObservation.windowKey(for: window),
                        usedPercent: window.usedPercent, resetsAt: window.resetsAt)
                }
            }
        return Array(snapshots.prefix(512))
    }

    func flushSuggestionLearningData() async throws {
        guard !isDemo else { return }
        // Before the first wait: a refresh that ends while this waits must not start a log read
        // that writes cursors back after the delete (audit D-06). Resumed however this ends.
        logReadGate.suspend()
        defer { logReadGate.resume() }
        let wasRefreshing = isRefreshing
        abandonCurrentRefresh(clearRefreshing: false)
        if wasRefreshing { refreshStartedAt = nil }
        defer {
            if wasRefreshing {
                isRefreshing = false
                refreshStartedAt = nil
                refresh()
            }
        }
        generation += 1
        suggestionStore?.invalidateBefore(generation)
        suggestionStateTask?.cancel()
        await suggestionStateTask?.value
        suggestionLogTask?.cancel()
        await suggestionLogTask?.value
        try stateStore().flush()
        suggestionLogReader?.reset()
        suggestionStateTask = nil
        suggestionLogTask = nil
        suggestionLogReader = nil
        suggestionLogHints = [:]
        apiUsageEstimates = [:]
        pace = [:]
        previousSamples = [:]
    }

    /// `.live()` resolves installed apps via file lookups — build it once, not per call.
    private func stateStore() -> SuggestionStateStore {
        if let suggestionStore { return suggestionStore }
        let env = SwitcherEnvironment.live()
        let store = SuggestionStateStore(env: env, fs: SafeFS(env: env))
        suggestionStore = store
        return store
    }

    func suggestionLogEffort(for usage: AccountUsage, now: Date = Date()) -> String? {
        suggestionLogHint(for: usage, now: now)?.effort
    }

    /// What this account's logs say it mostly ran in the last day. When a saved Claude account's
    /// row folded the currently confirmed default CLI sign-in, recent work in the default CLI
    /// still counts if the profile itself has no recent log summary. A demo has no logs, only
    /// what its fixture seeded.
    private func suggestionLogHint(for usage: AccountUsage, now: Date = Date()) -> SuggestionLogSummary.Hint? {
        if let own = directSuggestionLogHint(for: usage) { return own }
        let saved = Set((settings.status?.accounts ?? []).map(\.id))
        if let foldedCLI = ClaudeDefaultCLI.foldedDefaultCLI(for: usage, in: usages,
                                                             savedAccountIDs: saved, now: now) {
            return directSuggestionLogHint(for: foldedCLI)
        }
        return nil
    }

    private func directSuggestionLogHint(for usage: AccountUsage) -> SuggestionLogSummary.Hint? {
        if isDemo { return demoLogHints[usage.id] }
        guard let accountRef = suggestionLogReader?.accountRefKey(for: usage.accountRef) else { return nil }
        return SuggestionLogSummary.matchingHint(for: accountRef, in: suggestionLogHints)
    }

    /// Fixture-only: recent model and effort per `AccountUsage.id`, memory only.
    func seedDemoLogHints(_ hints: [String: SuggestionLogSummary.Hint]) {
        guard isDemo else { return }
        demoLogHints = hints
    }

    /// Fixture-only: billing reads per vendor, memory only. A demo has no admin key to read with.
    func seedDemoActualSpends(_ spends: [APIVendor: APICostReadState]) {
        guard isDemo else { return }
        apiActualSpends = spends
    }

    func apiBudgetRemaining(for vendor: APIVendor, now: Date = Date()) -> Double? {
        guard let budget = settings.apiBudget(for: vendor),
              let estimate = apiUsageEstimates[vendor],
              estimate.hasAPIKeyAccounts, estimate.spendIsComplete else { return nil }
        return APIBudgetMath.remaining(budget, spending: estimate.dailySpend, now: now,
                                       coverageStartDay: estimate.coverageStartDay)
    }

    /// The API money left beside a subscription account that has (nearly) run out, counted the way
    /// the API tab counts that vendor's budget — for Anthropic, against the billing read.
    func apiUsageBalanceHint(for usage: AccountUsage, shownWindows: [UsageWindow],
                             now: Date = Date()) -> Double? {
        guard usage.state == .ok, usage.authentication == .subscription,
              let vendor = APIVendor.matching(usage.provider),
              let budget = settings.apiBudget(for: vendor),
              let remaining = APIBudgetMath.budgetRemaining(
                  budget, vendor: vendor, estimate: apiUsageEstimates[vendor],
                  actual: apiActualSpends[vendor], now: now),
              shownWindows.contains(where: {
                  APIBudgetMath.showUsageListBalance(usedPercent: $0.usedPercent, remainingUSD: remaining)
              }) else { return nil }
        return remaining
    }

    func subscriptionWindows(for vendor: APIVendor) -> [UsageWindow] {
        let accounts = usages.filter {
            $0.provider == vendor.usageProvider && $0.authentication == .subscription
        }
        guard !accounts.isEmpty,
              accounts.allSatisfy({ $0.state == .ok && !$0.windows.isEmpty }) else { return [] }
        return accounts.flatMap(\.windows)
    }

    func hasSubscriptionRoom(for vendor: APIVendor) -> Bool {
        guard let estimate = apiUsageEstimates[vendor] else { return false }
        return APIBudgetMath.showSubscriptionRoom(
            dailyRateUSD: estimate.dailyRateUSD,
            medianDailyRateUSD: estimate.medianDailyRate14DaysUSD,
            subscriptionWindows: subscriptionWindows(for: vendor))
    }

    func togglePin(_ key: String) {
        var next = Set(settings.usagePins)
        if next.contains(key) { next.remove(key) } else { next.insert(key) }
        settings.setUsagePins(next.sorted())
    }

    func label(of usage: AccountUsage) -> String {
        UsageText.accountLabel(usage, showEmails: settings.showEmails)
    }

    /// The name the list shows for each row id — a saved account's own name, not the collector's
    /// generic label, so two connected Claude accounts never both read "Claude profile".
    private func displayNames() -> [String: String] {
        let rows = presentations(claude: settings.status, codex: AppModel.codex.status)
        return Dictionary(rows.map { ($0.id, settings.showEmails ? $0.name : Privacy.maskEmails(in: $0.name)) },
                          uniquingKeysWith: { first, _ in first })
    }

    /// The window the menu bar shows when usage is on: the one chosen in ⚙︎ › Menu Bar Usage — nothing
    /// while that one can't be read — or, with no choice, a pinned one, else the least left that
    /// isn't used up. Which readings are current enough to show is `MenuBarTitle.candidates`' call.
    var menuBarTitle: String? {
        MenuBarTitle.usageTitle(usages: usages, pins: pins, chosen: settings.menuBarUsageKey, now: Date())
    }

    /// The windows ⚙︎ › Menu Bar Usage offers, in list order: "Codex · Work · Weekly".
    var menuBarChoices: [(key: String, title: String)] {
        let names = displayNames()
        // A reading the list has no row for is not offered a second time. The one already chosen
        // stays, so the choice can still be seen and changed.
        let unshown = unshownReadingIDs
        let chosen = settings.menuBarUsageKey
        return MenuBarTitle.candidates(usages, now: Date()).enumerated().flatMap { index, windows in
            windows.compactMap { item -> (key: String, title: String)? in
                let usage = usages[index]
                guard !unshown.contains(usage.id) || item.key == chosen else { return nil }
                let title = [UsageText.providerName(usage.provider), names[usage.id] ?? label(of: usage),
                             UsageText.name(of: item.window)].joined(separator: " · ")
                return (key: item.key, title: title)
            }
        }
    }

    /// The default CLI's reading while the list shows that account's own (`ClaudeDefaultCLI.unshown`).
    private var unshownReadingIDs: Set<String> {
        ClaudeDefaultCLI.unshown(usages, savedAccountIDs: Set((settings.status?.accounts ?? []).map(\.id)))
    }

    /// Readings that have a row in the list (`ClaudeDefaultCLI.shown`), so one sign-in read twice
    /// never speaks twice in the Guide.
    var shownUsages: [AccountUsage] {
        ClaudeDefaultCLI.shown(usages, savedAccountIDs: Set((settings.status?.accounts ?? []).map(\.id)))
    }

    // MARK: - Refreshing

    private func restartStalledRefreshIfAllowed() -> Bool {
        guard UsageRefreshPolicy.shouldRestartStalledRefresh(
            startedAt: refreshStartedAt, now: Date(), abandoned: abandonedRefreshes) else { return false }
        abandonCurrentRefresh()
        refresh()
        return true
    }

    /// App quit: the in-flight refresh is cancelled. Vendor commands it already spawned
    /// share the process registry and are ended by `CodexModel.stopForQuit`.
    func stopForQuit() {
        refreshTask?.cancel()
    }

    private func abandonCurrentRefresh(clearRefreshing: Bool = true) {
        guard isRefreshing else { return }
        abandonedRefreshes += 1
        abandonedRefreshGenerations.insert(generation)
        refreshTask?.cancel()
        if clearRefreshing {
            isRefreshing = false
            refreshStartedAt = nil
        }
    }

    /// A tick is not a manual refresh: it waits out a busy Codex tab and fires on the interval or
    /// when a window reset, or a collector's cached reading ran out, since the last read began.
    private func tickNow() {
        guard !isDemo else { return }
        if settings.menuBarShowsUsage {
            let currentTitle = menuBarTitle
            if currentTitle != lastMenuBarTitle {
                lastMenuBarTitle = currentTitle
                objectWillChange.send()
            }
        }
        if isRefreshing {
            _ = restartStalledRefreshIfAllowed()
            return
        }
        guard !AppModel.codex.isBusy else { return }
        if UsageRefreshPolicy.isDue(now: Date(), nextRefresh: nextRefresh,
                                    lastReadStartedAt: lastReadStartedAt, usages: usages) {
            refresh()
        }
    }

    /// The Mac woke. A read still running plans the next one when it ends; with none running, the
    /// rows on screen may already be the failed read of a moment ago.
    private func systemDidWake() {
        let now = Date()
        wakeRecovery = wakeRecovery.waking(at: now, usages: usages)
        if !isRefreshing { planNextRefresh(scheduled: nextRefresh, now: now) }
    }

    /// `scheduled`, or sooner when the Mac just woke and the last read looks like the network
    /// wasn't back yet — `UsageWakeRecovery` decides; the tick starts the read.
    private func planNextRefresh(scheduled: Date, now: Date) {
        let next = wakeRecovery.nextRead(scheduled: scheduled, usages: usages, now: now)
        if next.at != nextRefresh { nextRefresh = next.at }
        wakeRecovery = next.recovery
    }

    func refresh() {
        guard !isDemo else { return }
        pendingRefresh = false
        refreshedWithoutClaudeStatus = AppModel.shared.status == nil
        generation += 1
        let generation = generation
        isRefreshing = true
        let startedAt = Date()
        refreshStartedAt = startedAt
        lastReadStartedAt = startedAt
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ProductInfo.fallbackVersion
        let enabled = settings.enabledUsageProviders
        let hidden = settings.hiddenUsageProviders
        let bindings = settings.claudeUsageProfiles
        let geminiRefreshAllowed = settings.geminiTokenRefreshAllowed
        let antigravityTokenCache = self.antigravityTokenCache
        let geminiTokenCache = self.geminiTokenCache
        let geminiClientFinder = self.geminiClientFinder
        let antigravityScreenCache = self.antigravityScreenCache
        let cursorRenewalAttempts = self.cursorRenewalAttempts
        let registeredClaudeIds = Set(AppModel.shared.status?.accounts.map(\.id) ?? [])
        let activeBindings = bindings.filter { registeredClaudeIds.contains($0.accountId) }
        refreshTask?.cancel()
        refreshTask = Task.detached(priority: .userInitiated) {
            let env = SwitcherEnvironment.live()
            let runner = SystemUsageProcessRunner()
            let installed = UsageInstallations.discover(
                home: env.home, path: ProcessInfo.processInfo.environment["PATH"] ?? "",
                bundledCodexCLI: env.codexCLI)
            // Inventory first: uninstalled providers vanish before any subprocess starts.
            await MainActor.run { self.publishInventory(installed, generation: generation) }
            // Fixed, empty folders the vendor CLIs start in. If they cannot be made, the Claude and
            // Codex rows report a failed read instead of running from somewhere else.
            let claudeWorkDir = env.cliWorkDir.appendingPathComponent("claude", isDirectory: true)
            let codexWorkDir = env.cliWorkDir.appendingPathComponent("codex", isDirectory: true)
            let fs = SafeFS(env: env)
            for directory in [claudeWorkDir, codexWorkDir] { try? fs.createDirectory(directory) }
            let transport = SystemUsageHTTPTransport()
            let http = SystemUsageHTTP(transport: transport)
            let credentials = UsageFileCredentialReader()
            let environment = ProcessInfo.processInfo.environment

            let fresh = await UsageCollection.collect(
                installations: installed,
                enabledProviders: enabled,
                hiddenProviders: hidden,
                collector: { installation in
                    if Task.isCancelled { return [] }
                    switch installation.provider {
                    case .claude:
                        // App-only Claude gets an empty path list: honest cliMissing, never a guessed binary.
                        let binaryPaths = installation.cli.map { [$0] } ?? []
                        // The default CLI's reading says which saved account the CLI is signed in
                        // as, when it is one of them. Nothing else about the readings changes.
                        let saved = (await AppModel.shared.status?.accounts ?? []).map {
                            ClaudeDefaultCLI.Account(id: $0.id, orgUuid: $0.orgUuid, email: $0.email)
                        }
                        var rows = [ClaudeUsageCollector(runner: runner,
                            binaryPaths: binaryPaths, workingDirectory: claudeWorkDir).collect(among: saved)]
                        let excludedRoots = [env.claudeUserData, env.storeDir]
                        for binding in activeBindings {
                            if Task.isCancelled { break }
                            let expectedEmail = await AppModel.shared.status?.accounts
                                .first { $0.id == binding.accountId }?.email
                            if let row = ClaudeProfileUsageCollector(binding: binding, runner: runner,
                                expectedEmail: expectedEmail,
                                home: env.home, managed: .system, binaryPaths: binaryPaths,
                                excludedRoots: excludedRoots, workingDirectory: claudeWorkDir).collect() {
                                rows.append(row)
                            }
                        }
                        return rows
                    case .codex:
                        // App-only Codex falls back to the bundled path -> existing missing state.
                        return CodexUsageCollector(status: { CodexManager().status() },
                            runner: runner, codexCLI: installation.cli ?? env.codexCLI,
                            clientVersion: version, workingDirectory: codexWorkDir,
                            bundledCLI: env.codexCLI).collect()
                    case .cursor:
                        return CursorUsageCollector(enabled: true, runner: runner,
                            http: http, home: env.home,
                            cursorAgent: installation.cli,
                            renewalAttempts: cursorRenewalAttempts).collect()
                    case .grok:
                        return GrokUsageCollector(enabled: true, http: transport,
                            credentials: credentials, home: env.home,
                            environment: environment).collect()
                    case .gemini:
                        return GeminiUsageCollector(enabled: true, http: transport,
                            credentials: credentials, runner: runner, home: env.home,
                            environment: environment,
                            refreshAllowed: geminiRefreshAllowed,
                            cli: installation.cli,
                            clientFinder: geminiClientFinder,
                            tokenCache: geminiTokenCache).collect()
                    case .antigravity:
                        return AntigravityUsageCollector(enabled: true, http: transport,
                            credentials: credentials, runner: runner, tokenCache: antigravityTokenCache,
                            screenCache: antigravityScreenCache, home: env.home,
                            agy: installation.cli, environment: environment).collect()
                    case .devin:
                        return DevinUsageCollector(enabled: true, http: transport,
                            credentials: credentials, runner: runner,
                            cli: installation.cli, clientVersion: version,
                            home: env.home, environment: environment).collect()
                    case .opencode:
                        return OpenCodeUsageCollector(enabled: true, http: transport,
                            credentials: credentials, home: env.home,
                            environment: environment).collect()
                    case .copilot:
                        return CopilotUsageCollector(enabled: true, http: transport,
                            runner: runner, cli: installation.cli,
                            home: env.home, environment: environment).collect()
                    }
                },
                didCollect: { provider, rows in
                    // Each provider's result lands promptly — a slow peer can't hold the UI hostage.
                    await MainActor.run { self.publishPartial(provider, rows, generation: generation) }
                })
            await MainActor.run {
                self.finish(fresh, installed: installed, generation: generation, env: env)
            }
        }
    }

    /// The `--cli usage` file: display-safe identity, authentication and window data only —
    /// labels always email-masked, never credentials or raw emails.
    private func writeUsageSnapshotFile(now: Date) {
        if AppModel.shared.status != nil {
            try? UsageSnapshot(presentations: presentations(claude: settings.status,
                                                            codex: AppModel.codex.status,
                                                            now: now),
                               generatedAt: now)
                .write(env: SwitcherEnvironment.live(), fs: SafeFS(env: SwitcherEnvironment.live()))
        }
    }

    func requestRefresh() {
        guard !isDemo else { return }
        if isRefreshing {
            if !restartStalledRefreshIfAllowed() {
                pendingRefresh = true
            }
        } else {
            refresh()
        }
    }

    /// A consent grant/revocation: invalidate in-flight work immediately, swap the
    /// affected providers' visible rows (fresh grant -> real read next refresh;
    /// revoked installed tool -> neutral placeholder; revoked absent tool -> gone),
    /// then refresh with the new enabled set. Demo keeps fixture rows in memory.
    /// `hidden`: connections the user turned off — their rows leave the list instead of
    /// turning into a Connect usage placeholder.
    func applyConsent(_ enabled: Set<UsageProvider>, hidden: Set<UsageProvider> = []) {
        if isDemo {
            // memory-only substitution from the original fixture rows, never a real read
            usages = UsageCollection.substitutingConsent(in: demoRows, enabledProviders: enabled,
                                                         hiddenProviders: hidden)
            return
        }
        abandonCurrentRefresh()
        generation += 1
        suggestionLogTask?.cancel()
        logReadGate.invalidate()
        suggestionStore?.invalidateBefore(generation)
        // Which providers are revoked, what their rows become and what they leave in memory are
        // `UsageCollection`'s rules: installed ones leave a neutral placeholder, absent or
        // turned-off ones disappear entirely.
        let revoked = UsageCollection.revokedProviders(enabledProviders: enabled)
        UsageCollection.forgetSignIns(of: revoked, antigravity: antigravityTokenCache,
                                      gemini: geminiTokenCache, cursor: cursorRenewalAttempts)
        usages = UsageCollection.applyingConsent(
            to: usages, enabledProviders: enabled, hiddenProviders: hidden,
            installedProviders: Set(installations.map(\.provider)), now: Date())
        revoked.forEach { clearPace($0) }
        // Persist the swapped rows at once — a crash between the swap and the next refresh
        // must not resurrect a revoked provider's data (audit B-11). Before the first status
        // arrives the full snapshot can't be rebuilt, so the revoked rows are cut from the file.
        if AppModel.shared.status != nil {
            writeUsageSnapshotFile(now: Date())
        } else {
            let env = SwitcherEnvironment.live()
            if let previous = UsageSnapshot.load(env: env) {
                try? previous.removing(providers: Set(revoked)).write(env: env, fs: SafeFS(env: env))
            }
        }
        refresh()
    }

    func applyClaudeProfiles(_ bindings: [ClaudeProfileBinding]) {
        guard !isDemo else { return }
        abandonCurrentRefresh()
        generation += 1
        suggestionLogTask?.cancel()
        logReadGate.invalidate()
        suggestionStore?.invalidateBefore(generation)
        let next = Dictionary(uniqueKeysWithValues: bindings.map { ($0.accountId, $0) })
        for old in claudeBindings where next[old.accountId] != old {
            let rowID = "claude:app:\(old.accountId)"
            usages.removeAll { $0.id == rowID }
            clearPace(rowID: rowID)
        }
        claudeBindings = bindings
        refresh()
    }

    /// Identity presentations for the current readings. Demo passes registry
    /// metadata ONLY for providers present in its fixture inventory — canned
    /// accounts can never leak into a fixture that doesn't show that provider.
    func presentations(claude: SwitcherStatus?, codex: CodexStatus?, now: Date = Date())
        -> [UsageAccountPresentation] {
        var claude = claude, codex = codex
        if isDemo {
            let present = Set(installations.map { $0.provider })
            if !present.contains(.claude) { claude = nil }
            if !present.contains(.codex) { codex = nil }
        }
        return UsagePresentations.accounts(readings: usages, installations: installations,
                                           claude: claude, codex: codex, now: now)
    }

    /// The usage list as Core decides it (`UsageBoard`): the tools in order, their accounts, and
    /// what each account's row says. The main window draws this.
    func board(claude: SwitcherStatus?, codex: CodexStatus?, now: Date) -> UsageBoard {
        UsageBoard(accounts: presentations(claude: claude, codex: codex, now: now), readings: usages,
                   refreshing: isRefreshing,
                   boundClaudeAccountIDs: Set(claudeBindings.map(\.accountId)),
                   codexInstalled: installations.contains { $0.provider == .codex },
                   enabledProviders: settings.enabledUsageProviders, showEmails: settings.showEmails,
                   now: now)
    }

    /// The menu's shorter list (`UsageGlance`), made from the same board.
    func glance(claude: SwitcherStatus?, codex: CodexStatus?, now: Date) -> UsageGlance {
        UsageGlance(board(claude: claude, codex: codex, now: now), pace: pace, pins: Set(settings.usagePins),
                    held: { heldBarRole($0, $1) }, warnAt: Double(settings.usageWarnPercent), now: now)
    }

    /// A single provider's fresh rows replace its previous rows in place; the
    /// remaining providers' values are untouched. Called on MainActor.
    private func publishPartial(_ provider: UsageProvider, _ rows: [AccountUsage], generation: Int) {
        guard generation == self.generation else { return }
        // retained-window policy + stable provider order live in the core seam
        usages = UsageCollection.replacing(provider: provider, readings: rows, in: usages, now: Date())
        // Recompute this provider's pace immediately against the prior round's samples so verdicts
        // don't vanish while slower peers finish; changed logins and failures still drop cleanly.
        pace = UsagePace.updating(pace, provider: provider, usages: usages, previous: previousSamples)
    }

    /// Pace keys are "<provider>:<accountRef>:<window>" — clearing by prefix is
    /// the safe narrow drop until the single final updatePace rebuilds them.
    private func clearPace(_ provider: UsageProvider) {
        let prefix = provider.rawValue + ":"
        pace = pace.filter { !$0.key.hasPrefix(prefix) }
    }

    private func clearPace(rowID: String) {
        let prefix = rowID + "/"
        pace = pace.filter { !$0.key.hasPrefix(prefix) }
        previousSamples = previousSamples.filter { !$0.key.hasPrefix(prefix) }
        if let state = loadedAlertState() {
            let next = UsageAlertState(threshold: state.threshold,
                                       marks: state.marks.filter { !$0.key.hasPrefix(prefix) })
            if next != state { saveAlertState(next) }
        }
    }

    private func publishInventory(_ installed: [UsageInstallation], generation: Int) {
        guard generation == self.generation else { return }
        let removed = Set(installations.map { $0.provider }).subtracting(installed.map { $0.provider })
        installations = installed
        usages = UsageInstallations.visible(usages, installations: installed)
        removed.forEach { clearPace($0) }
    }

    private func finish(_ fresh: [AccountUsage], installed: [UsageInstallation],
                        generation: Int, env: SwitcherEnvironment) {
        // Every read ends here, abandoned ones too: a token one got after a consent was
        // withdrawn is dropped now that nothing of that read is still running (audit D-04).
        UsageCollection.readEnded(enabledProviders: settings.enabledUsageProviders,
                                  antigravity: antigravityTokenCache, gemini: geminiTokenCache,
                                  cursor: cursorRenewalAttempts)
        guard generation == self.generation else {
            if abandonedRefreshGenerations.remove(generation) != nil {
                abandonedRefreshes = max(0, abandonedRefreshes - 1)
            }
            return
        }
        let now = Date()
        installations = installed
        // Same-login subscription readings keep their previous windows on failure; every other
        // case stands on its own — AccountUsage.retainingWindows decides, fail-closed.
        usages = UsageInstallations.visible(fresh, installations: installed).map { reading in
            reading.retainingWindows(from: usages.first(where: { $0.id == reading.id }), now: now)
        }
        updatePace()
        let store = suggestionStore ?? SuggestionStateStore(env: env, fs: SafeFS(env: env))
        suggestionStore = store
        suggestionStateTask = Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return }
            store.record(fresh, now: now, generation: generation)
        }
        scheduleSuggestionLogRead(now: now, env: env)
        scheduleAdminCostRead(now: now)
        writeUsageSnapshotFile(now: now)
        deliverAlerts(now: now)
        isRefreshing = false
        refreshStartedAt = nil
        let regular = now.addingTimeInterval(Self.interval)
        if pendingRefresh {
            // The read asked for meanwhile starts now; the one after it is planned when it ends.
            nextRefresh = regular
            pendingRefresh = false
            refresh()
        } else {
            planNextRefresh(scheduled: regular, now: now)
        }
    }

    /// Reads actual spend for vendors with a registered admin billing key, at most once
    /// per `adminCostInterval` per vendor. `revealUnattended` is admin-only by design —
    /// no biometric prompt fires inside a background refresh. A vendor whose admin key
    /// is gone loses its figure; one that still has a key keeps its last result (including
    /// a failure) until the next read, never a fabricated figure.
    private func scheduleAdminCostRead(now: Date) {
        adminCostTask?.cancel()
        let stale = [APIVendor.anthropic, .openai].filter {
            (lastAdminCostRead[$0] ?? .distantPast)
                .addingTimeInterval(Self.adminCostInterval) <= now
        }
        let revision = adminKeysRevision
        adminCostTask = Task.detached(priority: .utility) {
            let vault = KeychainAPIKeyVault()
            // Listing reads attributes only: no key material, no prompt.
            guard let entries = try? await vault.list() else { return }
            let admins = entries.filter {
                $0.isAdmin && ($0.vendor == .anthropic || $0.vendor == .openai)
            }
            let reader = APICostReader(http: SystemUsageHTTPTransport())
            var results: [APIVendor: APICostReadState] = [:]
            for vendor in stale {
                guard !Task.isCancelled else { return }
                guard let entry = admins.first(where: { $0.vendor == vendor }),
                      let key = try? await vault.revealUnattended(id: entry.id) else { continue }
                results[vendor] = reader.read(vendor: vendor, key: key)
            }
            guard !Task.isCancelled else { return }
            let adminVendors = Set(admins.map(\.vendor))
            await MainActor.run {
                // Keys changed while this round was reading: its list is out of date, and applying
                // it could bring back the figure of a key deleted meanwhile.
                guard revision == self.adminKeysRevision else { return }
                for (vendor, state) in results where !state.isTransient {
                    self.lastAdminCostRead[vendor] = now
                }
                self.applyAdminCostRound(results: results, adminVendors: adminVendors)
            }
        }
    }

    /// The API tab calls this after a key is added or deleted, so a deleted admin key's
    /// figure goes away at once instead of at the next refresh.
    func adminKeysDidChange(adminVendors: Set<APIVendor>) {
        if adminVendors != knownAdminVendors {
            knownAdminVendors = adminVendors
            adminKeysRevision += 1
        }
        applyAdminCostRound(results: [:], adminVendors: adminVendors)
    }

    private func applyAdminCostRound(results: [APIVendor: APICostReadState], adminVendors: Set<APIVendor>) {
        let next = APICostReadState.reconciled(
            previous: apiActualSpends, results: results, adminVendors: adminVendors)
        if next != apiActualSpends { apiActualSpends = next }
        // A key registered again later is read on the next refresh, not after the old interval.
        lastAdminCostRead = lastAdminCostRead.filter { adminVendors.contains($0.key) }
    }

    private func scheduleSuggestionLogRead(now: Date, env: SwitcherEnvironment) {
        guard logReadGate.shouldStart(now: now) else { return }
        let token = logReadGate.begin()
        let reader = suggestionLogReader ?? SuggestionLogReader(
            env: env, fs: SafeFS(env: env), catalog: Self.suggestionCatalog)
        suggestionLogReader = reader
        let roots = suggestionLogRoots(env: env)
        let apiKeyAccounts = Set(usages.compactMap { usage -> APIKeyAccountKey? in
            guard usage.authentication == .apiKey,
                  let key = reader.accountRefKey(for: usage.accountRef) else { return nil }
            return APIKeyAccountKey(provider: usage.provider, accountKey: key)
        })
        // Logs behind a spend estimate are read first.
        let priorityAccountRefs = Set(usages.filter { $0.authentication == .apiKey }.map(\.accountRef))
        let catalog = Self.suggestionCatalog
        let stateStore = suggestionStore ?? SuggestionStateStore(env: env, fs: SafeFS(env: env))
        suggestionStore = stateStore
        let backgroundTask = Task.detached(priority: .utility) {
            let pass = reader.read(roots: roots, now: now, priorityAccountRefs: priorityAccountRefs)
            for record in reader.recentRecords(now: now) {
                guard !Task.isCancelled else { break }
                guard let observedAt = record.lastUsedAt else { continue }
                let candidate = SuggestionCandidate(provider: record.provider,
                    accountKey: record.accountRef, model: record.model, effort: record.effort)
                _ = stateStore.recordObservedAcceptance(candidate: candidate, observedAt: observedAt)
            }
            let estimates = catalog.map {
                APIUsageEstimator.estimate(records: reader.recentRecords(now: now, days: 35),
                                           apiKeyAccounts: apiKeyAccounts, catalog: $0, now: now,
                                           incompleteAccounts: pass.failed ? apiKeyAccounts : pass.pendingAccounts,
                                           coverageStartDay: SuggestionLogPass.coverageStartDay(
                                               firstPassDay: pass.firstPassDay))
            } ?? [:]
            return (reader.recentSummary(now: now), estimates, pass.failed || pass.pendingBytes > 0)
        }
        suggestionLogTask = Task { @MainActor [weak self] in
            let result = await withTaskCancellationHandler(operation: {
                await backgroundTask.value
            }, onCancel: {
                backgroundTask.cancel()
            })
            // A usage refresh that started meanwhile does not make this result stale.
            guard let self, self.logReadGate.finish(token: token, now: Date(), backlog: result.2)
            else { return }
            self.suggestionLogHints = result.0
            self.apiUsageEstimates = result.1
        }
    }

    private func suggestionLogRoots(env: SwitcherEnvironment) -> [SuggestionLogRoot] {
        let registeredClaudeIds = Set(AppModel.shared.status?.accounts.map(\.id) ?? [])
        return SuggestionLogRoots.make(home: env.home, claudeBindings: claudeBindings,
                                       registeredClaudeIDs: registeredClaudeIds,
                                       codexAccounts: AppModel.codex.status?.accounts ?? [],
                                       usages: usages)
    }

    /// Pace compares each fresh ok window with the previous sample of the same window. Samples are
    /// rebuilt from scratch each refresh and only admitted windows (known identity, future reset)
    /// leave one — a failure, a missing identity or a login change breaks the chain on its own.
    private func updatePace() {
        var readings: [String: UsagePace.Reading] = [:]
        var nextSamples: [String: UsagePace.Sample] = [:]
        for usage in usages where usage.state == .ok {
            for window in usage.windows {
                let key = UsagePriority.key(usage, window)
                readings[key] = UsagePace.reading(window, previous: previousSamples[key],
                                                  now: usage.readAt, identityKey: usage.identityKey)
                guard usage.identityKey != nil,
                      let resetsAt = window.resetsAt, resetsAt > usage.readAt,
                      let anchor = UsagePace.anchor(for: window, previous: previousSamples[key],
                                                    now: usage.readAt,
                                                    identityKey: usage.identityKey) else { continue }
                nextSamples[key] = UsagePace.Sample(at: usage.readAt, usedPercent: window.usedPercent,
                                                    identityKey: usage.identityKey,
                                                    resetsAt: resetsAt,
                                                    durationMinutes: window.durationMinutes,
                                                    anchorAt: anchor.at,
                                                    anchorPercent: anchor.percent)
            }
        }
        previousSamples = nextSamples
        pace = readings
    }

    /// The remembered warnings, read from the store the first time they are needed.
    private func loadedAlertState() -> UsageAlertState? {
        guard !isDemo else { return nil }
        if !alertStateLoaded {
            alertStateLoaded = true
            let env = SwitcherEnvironment.live()
            alertState = UsageAlertStore(env: env, fs: SafeFS(env: env)).load()
        }
        return alertState
    }

    /// Memory and store change together, so a restart never brings back a key that was cleared.
    /// When a write fails the memory copy still advances, so the retry flag keeps asking for a save.
    private func saveAlertState(_ state: UsageAlertState) {
        alertState = state
        let env = SwitcherEnvironment.live()
        alertStateNeedsSave = (try? UsageAlertStore(env: env, fs: SafeFS(env: env)).save(state)) == nil
    }

    private func deliverAlerts(now: Date) {
        guard settings.usageAlertsEnabled, !isDemo else { return }
        let saved = loadedAlertState()
        let threshold = Double(settings.usageWarnPercent)
        // The first refresh after launch runs before Claude's status is known and so reads no
        // connected Claude account; without the prefix their marks would be dropped and every
        // launch would alert again.
        let (alerts, alerted) = UsageAlerts.update(
            usages: usages, threshold: threshold, alerted: saved?.marks(for: threshold) ?? [:], now: now,
            unreadPrefix: refreshedWithoutClaudeStatus ? "claude:app:" : nil)
        let next = UsageAlertState(threshold: threshold, marks: alerted)
        if next != saved || alertStateNeedsSave { saveAlertState(next) }
        // One sign-in read twice warns once: the reading the list has no row for keeps its mark
        // above and stays silent here.
        let unshown = unshownReadingIDs
        let spoken = alerts.filter { !unshown.contains($0.usage.id) }
        guard !spoken.isEmpty else { return }
        let names = displayNames()
        UsageNotifier.deliver(spoken) { alert in
            UsageText.providerName(alert.usage.provider) + " · "
                + (names[alert.usage.id] ?? label(of: alert.usage))
        }
    }
}
