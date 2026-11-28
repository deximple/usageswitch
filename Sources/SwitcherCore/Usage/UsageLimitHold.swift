import Foundation

/// A limit the account cannot draw on because a longer limit over it is spent: the session of a
/// week that is used up. Its own number still reads as room, but nothing can be done with it until
/// the longer limit resets — so it is not stressed and is never forecast to run out.
public enum UsageLimitHold {
    /// Whether one of the account's `windows` holds `window`: a limit that is spent, that is
    /// longer, and that covers it — the whole plan's limit covers every model's; one model's
    /// covers only that model. A number whose reset has passed is no longer a spent limit; one
    /// that does not say when it resets still is. Which of two limits is longer is known only when
    /// both say how long they are.
    public static func isHeld(_ window: UsageWindow, among windows: [UsageWindow], now: Date) -> Bool {
        guard let length = window.durationMinutes else { return false }
        return windows.contains { other in
            guard let otherLength = other.durationMinutes, otherLength > length else { return false }
            return (other.scope == nil || other.scope == window.scope)
                && UsageBarPalette.isUsedUp(usedPercent: other.usedPercent)
                && !other.isStale(now: now)
        }
    }
}
