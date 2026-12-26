import Foundation
import Testing
@testable import SwitcherCore

private let epoch = Date(timeIntervalSince1970: 1_800_000_000)
private let hour = 3600.0
private let day = 86_400.0

/// A reading `at` seconds after the epoch, of a limit that resets `reset` seconds after it.
private func p(_ at: Double, _ used: Double, _ reset: Double?, _ minutes: Int?) -> UsageCycle.Point {
    UsageCycle.Point(at: epoch.addingTimeInterval(at), usedPercent: used,
                     resetsAt: reset.map { epoch.addingTimeInterval($0) }, durationMinutes: minutes)
}

struct CyclePair: Sendable, CustomTestStringConvertible {
    let name: String
    let before: UsageCycle.Point
    let after: UsageCycle.Point
    let relation: UsageCycle.Relation
    var testDescription: String { name }

    init(_ name: String, _ before: UsageCycle.Point, _ after: UsageCycle.Point, _ relation: UsageCycle.Relation) {
        self.name = name; self.before = before; self.after = after; self.relation = relation
    }
}

@Suite("Usage cycle")
struct UsageCycleTests {
    static let session: [CyclePair] = [
        CyclePair("climb on one reset", p(0, 30, 2 * hour, 300), p(320, 34, 2 * hour, 300), .same),
        CyclePair("the reset moves 1 s", p(0, 30, 2 * hour, 300), p(320, 30, 2 * hour + 1, 300), .same),
        CyclePair("the reset moves 600 s", p(0, 80, 2 * hour, 300), p(320, 80, 2 * hour + 600, 300), .same),
        CyclePair("the reset moves 601 s, nothing fell", p(0, 80, 2 * hour, 300), p(320, 80, 2 * hour + 601, 300), .unknown),
        CyclePair("a fall of 1 is rounding", p(0, 31, 2 * hour, 300), p(320, 30, 2 * hour, 300), .same),
        CyclePair("a fall of 1.01 is not", p(0, 31.01, 2 * hour, 300), p(320, 30, 2 * hour, 300), .cleared),
        CyclePair("rolled over after its reset", p(0, 64, 100, 300), p(320, 2, 100 + 5 * hour, 300), .next),
        CyclePair("rolled over 119 s early", p(0, 64, 439, 300), p(320, 0, 320 + 5 * hour, 300), .next),
        CyclePair("rolled over 121 s early", p(0, 64, 441, 300), p(320, 0, 320 + 5 * hour, 300), .restarted),
        CyclePair("the next cycle already used more", p(0, 5, 100, 300), p(3 * hour, 60, 100 + 5 * hour, 300), .next),
        CyclePair("waiting twice", p(0, 0, 5 * hour, 300), p(320, 0, 320 + 5 * hour, 300), .same),
        CyclePair("waiting twice, nine hours apart", p(0, 0, 5 * hour, 300), p(9 * hour, 0, 14 * hour, 300), .same),
        CyclePair("first use after waiting", p(0, 0, 5 * hour, 300), p(320, 4, 200 + 5 * hour, 300), .same),
        CyclePair("first use after waiting, a long gap", p(0, 0, 5 * hour, 300), p(6 * hour, 40, 8 * hour, 300), .same),
        CyclePair("the vendor repeats a reset that passed", p(0, 90, 100, 300), p(320, 90, 100, 300), .same),
        CyclePair("waiting, then another length", p(0, 0, 5 * hour, 300), p(320, 0, 320 + 5 * hour, 240), .unknown),
        CyclePair("the vendor moved the reset, not the use", p(0, 100, 100, 300), p(320, 100, 100 + 5 * hour, 300), .next),
    ]
    static let longer: [CyclePair] = [
        CyclePair("a day: unused, on a fixed reset", p(0, 0, 9 * hour, 1440), p(320, 0, 9 * hour, 1440), .same),
        CyclePair("a day: the next one", p(0, 55, 100, 1440), p(320, 1, 100 + day, 1440), .next),
        CyclePair("a week: climb", p(0, 41, 3 * day, 10080), p(320, 42, 3 * day, 10080), .same),
        CyclePair("a week: waiting twice", p(0, 0, 7 * day, 10080), p(320, 0, 320 + 7 * day, 10080), .same),
        CyclePair("a week: a limit reset used at 100%", p(0, 100, 4 * day, 10080), p(320, 0, 320 + 7 * day, 10080), .restarted),
        CyclePair("a week: a limit reset used at 1%", p(0, 1, 6 * day, 10080), p(320, 0, 320 + 7 * day, 10080), .restarted),
        CyclePair("a week: started over 40 min after it began", p(0, 3, 7 * day - 2400, 10080), p(320, 0, 320 + 7 * day, 10080), .restarted),
        CyclePair("a week: started over 4 min after it began", p(0, 3, 7 * day - 240, 10080), p(320, 0, 320 + 7 * day, 10080), .cleared),
        CyclePair("a week: a later reset, use equal", p(0, 30, 3 * day, 10080), p(320, 30, 5 * day, 10080), .unknown),
        CyclePair("a week: a later reset, use higher", p(0, 30, 3 * day, 10080), p(320, 35, 5 * day, 10080), .unknown),
        CyclePair("a week: an earlier reset", p(0, 30, 3 * day, 10080), p(320, 30, 2 * day, 10080), .unknown),
        CyclePair("a week: an earlier reset, use fell", p(0, 30, 3 * day, 10080), p(320, 5, 2 * day, 10080), .unknown),
        CyclePair("a week: cleared, reset kept", p(0, 70, 3 * day, 10080), p(320, 0, 3 * day, 10080), .cleared),
        CyclePair("a month: unused, exactly its nominal length away", p(0, 0, 30 * day, 43200), p(320, 0, 30 * day, 43200), .same),
        CyclePair("a month of 30 days, then one of 31", p(0, 80, 100, 43200), p(320, 0, 100 + 31 * day, 44640), .next),
        CyclePair("a month started over early, the next one longer", p(0, 80, 10 * day, 43200), p(320, 0, 31 * day, 44640), .unknown),
        CyclePair("two lengths on one reset", p(0, 80, 9 * day, 43200), p(320, 80, 9 * day, 44640), .unknown),
    ]
    static let incomplete: [CyclePair] = [
        CyclePair("no reset on either, use fell", p(0, 80, nil, 10080), p(320, 3, nil, 10080), .unknown),
        CyclePair("a reset appeared", p(0, 0, nil, 300), p(320, 4, 5 * hour, 300), .unknown),
        CyclePair("a reset went away", p(0, 9, 5 * hour, 300), p(320, 9, nil, 300), .unknown),
        CyclePair("no length, one reset", p(0, 20, 9 * hour, nil), p(320, 22, 9 * hour, nil), .same),
        CyclePair("no length, the next cycle", p(0, 20, 100, nil), p(320, 0, 100 + day, nil), .next),
        CyclePair("no length, unused and moving", p(0, 0, day, nil), p(700, 0, day + 700, nil), .unknown),
        CyclePair("the clock went back", p(0, 30, 2 * hour, 300), p(-3600, 31, 2 * hour, 300), .unknown),
        CyclePair("the same reading twice", p(0, 30, 2 * hour, 300), p(0, 30, 2 * hour, 300), .same),
        CyclePair("not a number", p(0, .nan, 2 * hour, 300), p(320, 31, 2 * hour, 300), .unknown),
        CyclePair("over 100", p(0, 105, 2 * hour, 300), p(320, 31, 2 * hour, 300), .unknown),
        CyclePair("not a number any more", p(0, 30, 2 * hour, 300), p(320, .nan, 2 * hour, 300), .unknown),
        CyclePair("over 100 now", p(0, 30, 2 * hour, 300), p(320, 105, 2 * hour, 300), .unknown),
    ]

    @Test("every pair has one relation", arguments: session + longer + incomplete)
    func relation(pair: CyclePair) {
        #expect(UsageCycle.relation(pair.before, pair.after) == pair.relation)
    }

    @Test("only a limit that was waiting can answer to two rules, and it is the same cycle")
    func overlaps() {
        var pairs = 0
        for minutes in [300, 1440, 10080, 43200] {
            let length = Double(minutes) * 60
            for used in [0.0, 1, 2, 50, 100] { for after in [0.0, 1, 2, 50, 100] { for gap in [60.0, 320, 3600, 2 * day] {
                for old in [-7 * day, 0, gap + 119, gap + 121, length / 2, length - 61, length - 60, length, length + 61] {
                    for shift in [-601.0, -600, 0, 1, 600, 601, gap, gap + 600, gap + 601, length, 2 * length] {
                        let (a, b) = (p(0, used, old, minutes), p(gap, after, old + shift, minutes))
                        let waiting = UsageCycle.isWaiting(a) && shift >= -600 && shift <= gap + 600
                        let near = abs(shift) <= 600
                        let claims: [(Bool, UsageCycle.Relation)] = [
                            (waiting, .same), (near && used - after <= 1, .same), (near && used - after > 1, .cleared),
                            (shift > 600 && old <= gap + 120, .next), (shift > 600 && old > gap + 120 && after < used, .restarted),
                        ]
                        let answers = claims.filter(\.0).map(\.1)
                        pairs += 1
                        #expect(UsageCycle.relation(a, b) == answers.first ?? .unknown)
                        if Set(answers).count > 1 { #expect(waiting) }
                    }
                }
            } } }
        }
        #expect(pairs == 39_600)
    }

    @Test("a limit is waiting only while it is unused and one whole length away")
    func waiting() {
        #expect(UsageCycle.isWaiting(p(0, 0, 7 * day, 10080)))
        #expect(UsageCycle.isWaiting(p(0, 0, 5 * hour + 60, 300)))
        #expect(!UsageCycle.isWaiting(p(0, 0, 5 * hour + 61, 300)))
        #expect(!UsageCycle.isWaiting(p(0, 0.5, 7 * day, 10080)))
        #expect(!UsageCycle.isWaiting(p(0, 0, 30 * day, 43200)))  // a month's length is nominal
        #expect(!UsageCycle.isWaiting(p(0, 0, 7 * day + 60, 10081)))
        #expect(!UsageCycle.isWaiting(p(0, 0, nil, 300)))
        #expect(!UsageCycle.isWaiting(p(0, 0, 5 * hour, nil)))
    }

    @Test("one tolerance: 600 s is one reset, 601 s is not, an unknown one is neither")
    func sameReset() {
        #expect(UsageCycle.sameReset(epoch, epoch.addingTimeInterval(600)) == true)
        #expect(UsageCycle.sameReset(epoch, epoch.addingTimeInterval(-601)) == false)
        #expect(UsageCycle.sameReset(nil, epoch) == nil && UsageCycle.sameReset(epoch, nil) == nil)
        #expect(UsageAlerts.sameCycleTolerance == UsageCycle.resetTolerance)
    }
}
