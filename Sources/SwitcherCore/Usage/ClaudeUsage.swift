import Foundation

/// Whether this Mac has managed Claude Code settings. Managed hooks can't be turned off by the values
/// a usage run passes, so their presence refuses the run. Existence only — contents are never read,
/// and an unreadable location counts as absent (Claude Code itself couldn't read it either).
public struct ClaudeManagedSettings: Sendable, Equatable {
    /// The folder holding `managed-settings.json` and `managed-settings.d/`.
    public let folder: URL
    /// The folder holding `com.anthropic.claudecode.plist`, possibly per-user in subfolders.
    public let preferences: URL

    public init(folder: URL, preferences: URL) {
        self.folder = folder
        self.preferences = preferences
    }

    public static let system = ClaudeManagedSettings(
        folder: URL(fileURLWithPath: "/Library/Application Support/ClaudeCode", isDirectory: true),
        preferences: URL(fileURLWithPath: "/Library/Managed Preferences", isDirectory: true))

    private static let preferenceFile = "com.anthropic.claudecode.plist"
    /// An org's server-managed settings land as a copy in the account's own folder.
    private static let serverCopy = "remote-settings.json"

    /// Whether managed settings would bind a usage run under `claudeFolder` (~/.claude).
    func shuts(claudeFolder: URL) -> Bool {
        isPresent || FileManager.default.fileExists(atPath: claudeFolder.appendingPathComponent(Self.serverCopy).path)
    }

    public var isPresent: Bool {
        let manager = FileManager.default
        if manager.fileExists(atPath: folder.appendingPathComponent("managed-settings.json").path) { return true }
        let dropIns = (try? manager.contentsOfDirectory(atPath: folder.appendingPathComponent("managed-settings.d").path)) ?? []
        if !dropIns.isEmpty { return true }
        if manager.fileExists(atPath: preferences.appendingPathComponent(Self.preferenceFile).path) { return true }
        let users = (try? manager.contentsOfDirectory(atPath: preferences.path)) ?? []
        return users.contains { user in
            manager.fileExists(atPath: preferences.appendingPathComponent(user).appendingPathComponent(Self.preferenceFile).path)
        }
    }
}

/// The stream-json output of `claude -p /usage` (`--output-format stream-json --verbose`). Only the
/// answer's text, its structured limits (`ClaudeUsageLimits`) and the stop markers are read; the init
/// line's account fields are never looked at.
public enum ClaudeUsageOutput {
    public enum Failure: Error, Equatable {
        /// A hook event, a model turn, turns or cost was seen; the output is discarded.
        case stopped
        /// No usable result line.
        case unreadable
    }

    /// `/usage` answers through this placeholder model name; a real model turn means the session did work.
    private static let localModel = "<synthetic>"
    private static let hookEvents: Set<String> = ["hook_started", "hook_response", "hook_progress"]

    /// Whether a stdout line ends the run's usefulness: a hook event or a non-synthetic assistant turn.
    public static func stops(_ line: String) -> Bool {
        object(line).flatMap(reason) != nil
    }

    /// Whether a stdout line is the final result.
    public static func answers(_ line: String) -> Bool {
        object(line)?["type"] as? String == "result"
    }

    /// The answer's text. Fails when a stop line was seen, when the run did turns or cost anything,
    /// or when no clean result line exists.
    public static func text(in lines: [String]) -> Result<String, Failure> {
        let objects = lines.compactMap(object)
        if objects.lazy.compactMap(reason).first != nil { return .failure(.stopped) }
        guard let result = objects.last(where: { $0["type"] as? String == "result" }) else {
            return .failure(.unreadable)
        }
        if (result["num_turns"] as? NSNumber)?.intValue ?? 0 != 0
            || (result["total_cost_usd"] as? NSNumber)?.doubleValue ?? 0 != 0 {
            return .failure(.stopped)
        }
        guard result["is_error"] as? Bool != true, let text = result["result"] as? String else {
            return .failure(.unreadable)
        }
        return .success(text)
    }

    private static func reason(_ object: [String: Any]) -> Failure? {
        switch object["type"] as? String {
        case "system":
            return (object["subtype"] as? String).flatMap { hookEvents.contains($0) ? .stopped : nil }
        case "assistant":
            return isLocalAnswer(object) ? nil : .stopped
        default:
            return nil
        }
    }

    /// Whether a line is `/usage` answering for itself — the assistant line no model wrote.
    static func isLocalAnswer(_ object: [String: Any]) -> Bool {
        object["type"] as? String == "assistant"
            && (object["message"] as? [String: Any])?["model"] as? String == localModel
    }

    static func object(_ line: String) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
    }
}

/// Reads windows out of the `/usage` panel text. Lines starting with `Current ` are the windows; the
/// percentages in the "What's contributing" block are not. A `Current ` line whose limit or percentage
/// doesn't parse means the panel changed shape — it reports unreadable rather than risk missing a capped
/// window. A reset that doesn't parse leaves out the reset alone: the limit is still there to show.
public enum ClaudeUsageText {
    public enum Failure: Error, Equatable {
        /// No `Current ` line at all: not signed in with a subscription.
        case notReporting
        /// A `Current ` line this build doesn't understand.
        case unreadable
    }

    /// The CLI leaves the reset off a limit that has none running: "Current session: 0% used".
    private static let line = try! NSRegularExpression(
        pattern: #"^Current (week|session)(?: \(([^)]+)\))?: (\d{1,3})% used(?: · resets (.+?)(?: \(([^)]+)\))?)?$"#)
    /// "Nov 6 at 12:59pm" or "7:40pm"; "Jan 1, 2027 at 3pm" when the reset falls in another year than
    /// the read. A CLI run by Node writes a comma where the others write "at".
    private static let reset = try! NSRegularExpression(
        pattern: #"^(?:([A-Z][a-z]{2}) (\d{1,2})(?:, (\d{4}))?(?: at|,) )?(\d{1,2})(?::(\d{2}))?(am|pm)$"#)
    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    private static let allModels = "all models"

    public static func windows(_ text: String, readAt: Date) -> Result<[UsageWindow], Failure> {
        let current = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("Current ") }
        guard !current.isEmpty else { return .failure(.notReporting) }
        let windows = current.compactMap { window($0, readAt: readAt) }
        return windows.count == current.count ? .success(windows) : .failure(.unreadable)
    }

    private static func window(_ text: String, readAt: Date) -> UsageWindow? {
        guard let parts = groups(line, text), let label = parts[0], let used = parts[2].flatMap(Double.init)
        else { return nil }
        let scope = parts[1].flatMap { $0 == allModels ? nil : $0 }
        var resets: Date?
        if let resetText = parts[3], let zone = parts[4].flatMap({ TimeZone(identifier: $0) }) {
            resets = resetDate(resetText, zone: zone, readAt: readAt)
        }
        // A limit that was overrun is used up: there is no less than 0% left.
        return UsageWindow(scope: scope, durationMinutes: label == "week" ? 10080 : 300,
                           usedPercent: min(used, 100), resetsAt: resets)
    }

    /// The moment a reset text names, in the named zone; nil for another shape or a date that doesn't
    /// exist. A bare time means the next time it occurs (tonight, or tomorrow once it has passed). A
    /// date without a year is the nearest such date: no limit here runs longer than a week, so "Jan 2"
    /// read in late December is next year's, and "Dec 31" read just after midnight is the one just past.
    private static func resetDate(_ text: String, zone: TimeZone, readAt: Date) -> Date? {
        guard let parts = groups(reset, text), let hourText = parts[3], let twelve = Int(hourText),
              (1...12).contains(twelve), let meridiem = parts[5]
        else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var when = calendar.dateComponents([.year, .month, .day], from: readAt)
        when.hour = twelve % 12 + (meridiem == "pm" ? 12 : 0)
        when.minute = parts[4].flatMap(Int.init) ?? 0
        guard let month = parts[0] else {
            guard let today = calendar.date(from: when) else { return nil }
            return today > readAt ? today : calendar.date(byAdding: .day, value: 1, to: today)
        }
        guard let index = months.firstIndex(of: month), let day = parts[1].flatMap(Int.init),
              let thisYear = when.year else { return nil }
        let years = parts[2].flatMap(Int.init).map { [$0] } ?? [thisYear - 1, thisYear, thisYear + 1]
        let dates = years.compactMap { year -> Date? in
            // The day alone: a clock that skips this hour for daylight saving time still has the day.
            guard DateComponents(year: year, month: index + 1, day: day).isValidDate(in: calendar) else { return nil }
            var date = when
            (date.year, date.month, date.day) = (year, index + 1, day)
            return calendar.date(from: date)
        }
        return dates.min { abs($0.timeIntervalSince(readAt)) < abs($1.timeIntervalSince(readAt)) }
    }

    private static func groups(_ expression: NSRegularExpression, _ text: String) -> [String?]? {
        let range = NSRange(text.startIndex..., in: text)
        guard let match = expression.firstMatch(in: text, range: range) else { return nil }
        return (1..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) }
        }
    }
}
