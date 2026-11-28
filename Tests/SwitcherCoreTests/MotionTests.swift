import Foundation
import Testing
@testable import SwitcherCore

@Suite("Motion: when the interface moves, and how")
struct MotionTests {
    private let roles = Motion.Role.allCases

    @Test func everyRoleMovesWhenMotionIsAllowed() {
        for role in roles {
            #expect(Motion.timing(role, reduceMotion: false) != nil)
        }
    }

    /// Nothing the user waits on runs longer than three tenths of a second.
    @Test func interfaceMotionStaysShort() {
        for role in roles {
            guard let timing = Motion.timing(role, reduceMotion: false) else { continue }
            #expect(timing.duration > 0)
            #expect(timing.duration <= 0.3)
        }
    }

    /// What answers the pointer has to feel immediate, and going down under it more so.
    @Test func pointerFeedbackIsTheFastest() throws {
        let hover = try #require(Motion.timing(.hover, reduceMotion: false))
        let press = try #require(Motion.timing(.press, reduceMotion: false))
        #expect(hover.duration <= 0.15)
        #expect(press.duration <= 0.1)
        #expect(press.duration <= hover.duration)
        for role in roles where role != .hover && role != .press {
            let other = try #require(Motion.timing(role, reduceMotion: false))
            #expect(other.duration >= hover.duration)
        }
    }

    /// Something leaving takes less time than it took to arrive.
    @Test func leavingIsShorterThanArriving() throws {
        let reveal = try #require(Motion.timing(.reveal, reduceMotion: false))
        let dismiss = try #require(Motion.timing(.dismiss, reduceMotion: false))
        #expect(dismiss.duration < reveal.duration)
    }

    /// What moves has already happened — a click, a new reading — so the screen follows at once:
    /// no curve holds back at its start.
    @Test func nothingStartsSlowly() throws {
        for role in roles {
            let timing = try #require(Motion.timing(role, reduceMotion: false))
            #expect(timing.curve.startsFast)
        }
        // An ease-in, for comparison, would not pass.
        #expect(!Motion.Curve(x1: 0.42, y1: 0, x2: 1, y2: 1).startsFast)
    }

    /// Reduce Motion keeps fades and color and drops whatever travels, resizes or scales.
    @Test func reduceMotionKeepsFadesAndDropsMovement() {
        #expect(!Motion.moves(.hover))
        #expect(!Motion.moves(.swap))
        #expect(Motion.moves(.press))
        #expect(Motion.moves(.reveal))
        #expect(Motion.moves(.dismiss))
        #expect(Motion.moves(.value))
        for role in roles {
            let reduced = Motion.timing(role, reduceMotion: true)
            if Motion.moves(role) {
                #expect(reduced == nil)
            } else {
                #expect(reduced == Motion.timing(role, reduceMotion: false))
            }
        }
    }

    @Test func aPressedControlShrinksALittleAndNotAtAllWithReduceMotion() {
        let scale = Motion.pressScale(reduceMotion: false)
        #expect(scale >= 0.95)
        #expect(scale <= 0.98)
        #expect(Motion.pressScale(reduceMotion: true) == 1)
    }

    /// A launch option slows every animation down so its frames can be looked at; anything that
    /// isn't a positive number leaves the speed alone.
    @Test func theInspectionScaleOnlyAcceptsPositiveNumbers() {
        #expect(Motion.inspectionScale("10") == 10)
        #expect(Motion.inspectionScale("2.5") == 2.5)
        #expect(Motion.inspectionScale(nil) == 1)
        #expect(Motion.inspectionScale("0") == 1)
        #expect(Motion.inspectionScale("-3") == 1)
        #expect(Motion.inspectionScale("fast") == 1)
        #expect(Motion.inspectionScale("inf") == 1)
        #expect(Motion.inspectionScale("nan") == 1)
    }
}

/// The views live in the app executable, which the test target can't import: these read the source.
@Suite("Views take their motion from Motion")
struct MotionSourceTests {
    private static let appSources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/ClaudeSwitcher")
    /// The one file that turns `Motion` into SwiftUI animations.
    private static let bridge = "MotionViews.swift"

    private func viewSources() throws -> [(name: String, text: String)] {
        let files = try FileManager.default.contentsOfDirectory(at: Self.appSources, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != Self.bridge }
        return try files.map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    /// Comments may name what the code avoids.
    private func withoutComments(_ text: String) -> String {
        let lines: [String] = text.components(separatedBy: "\n").map { line in
            guard let comment = line.range(of: "//") else { return line }
            return String(line[..<comment.lowerBound])
        }
        return lines.joined(separator: "\n")
    }

    /// A duration or a curve written into a view escapes the rules above and `--motion-scale`.
    @Test func noViewWritesAnAnimationOfItsOwn() throws {
        let forbidden: [String] = [
            ".easeIn", ".easeOut(", ".easeInOut", ".linear(", ".spring(", ".interactiveSpring", ".bouncy",
            ".snappy", ".smooth", ".timingCurve(", "withAnimation {", "withAnimation(.", ".animation(.default",
            "Animation.default", "repeatForever",
            // an animation built by name, or by AppKit, would pass the list above
            "withAnimation(Animation", ".animation(Animation", "NSAnimationContext", ".animator()", "CABasicAnimation",
        ]
        let sources = try viewSources()
        #expect(sources.count > 10)
        for source in sources {
            let code = withoutComments(source.text)
            for pattern in forbidden {
                #expect(!code.contains(pattern), "\(source.name) writes its own animation: \(pattern)")
            }
        }
    }

    /// The bridge itself builds every animation from a role's timing.
    @Test func theBridgeBuildsAnimationsFromTheTimings() throws {
        let bridge = try String(contentsOf: Self.appSources.appendingPathComponent(Self.bridge), encoding: .utf8)
        #expect(bridge.contains("timing(role, reduceMotion: reduceMotion)"))
        #expect(bridge.contains("LaunchOptions.motionScale"))
    }
}
