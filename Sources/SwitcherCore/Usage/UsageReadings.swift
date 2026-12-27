import Foundation

/// The rows from reading usage, what is installed, and how fast each limit drains. One tool's answer goes
/// in once, and the rows and speeds that follow from it are decided here; clocks, files and delivery stay
/// with the caller. A value: the app's model owns the one copy on the main actor.
public struct UsageReadings: Sendable {
    public private(set) var usages: [AccountUsage] = []
    public private(set) var installations: [UsageInstallation] = []
    private var tracker = UsagePaceTracker()

    /// Drain speed per window key; `unknown` until two readings line up.
    public var pace: [String: UsagePace.Reading] { tracker.readings }

    public init() {}

    /// A demo's screen: these rows, as they are.
    public init(showing rows: [AccountUsage], installations: [UsageInstallation]) {
        usages = rows
        self.installations = installations
    }

    /// What is on this Mac: a tool that is gone leaves at once, with everything worked out from it.
    public mutating func inventory(_ found: [UsageInstallation]) {
        installations = found
        usages = UsageInstallations.visible(usages, installations: found)
        Set(UsageProvider.allCases).subtracting(found.map(\.provider)).forEach { tracker.forget($0) }
    }

    /// One tool's rows, as soon as it answered; once per read. `asked`: the user asked for the read.
    public mutating func publish(_ provider: UsageProvider, _ rows: [AccountUsage], asked: Bool = false, now: Date) {
        usages = UsageCollection.replacing(provider: provider, readings: rows, in: usages, asked: asked, now: now)
        tracker.update(usages, provider: provider)
    }

    /// Connections were turned on or off: what was read of withdrawn tools leaves at once. An installed one
    /// keeps its Connect usage row unless it is in `hidden`. Returns the tools without a grant.
    @discardableResult
    public mutating func connectionsChanged(enabled: Set<UsageProvider>, hidden: Set<UsageProvider>,
                                            now: Date) -> [UsageProvider] {
        let withdrawn = UsageCollection.revokedProviders(enabledProviders: enabled)
        usages = UsageCollection.applyingConsent(to: usages, enabledProviders: enabled, hiddenProviders: hidden,
                                                 installedProviders: Set(installations.map(\.provider)), now: now)
        withdrawn.forEach { tracker.forget($0) }
        return withdrawn
    }

    /// Another set of Claude profiles: the rows of changed ones leave.
    public mutating func claudeProfilesChanged(gone rowIDs: [String]) {
        usages.removeAll { rowIDs.contains($0.id) }
        rowIDs.forEach { tracker.forget(rowID: $0) }
    }

    /// The user deleted what the app had learned; the rows stay.
    public mutating func forgetPace() { tracker = UsagePaceTracker() }
}
