import CoreGraphics
import Foundation

@_spi(Testing) public enum GuideCursorSelfTests {
    public static func run() -> [(String, Bool)] {
        let home = CGPoint(x: 100, y: 100)
        let moved = CGPoint(x: 760, y: 420)
        let anchor = CGPoint(x: 460, y: 256)
        let second = CGPoint(x: 522, y: 290)
        func target(_ beat: Int, _ tip: CGPoint) -> CompanionMotion.Target {
            .init(beat: beat, entry: tip, tip: tip, precise: true)
        }
        var motion = CompanionMotion()
        _ = motion.step(now: 0, mouse: home, activity: .thinking, microphone: 0, target: nil)
        let thinking = motion.step(now: 0.14, mouse: home, activity: .thinking, microphone: 0, target: nil)
        let departure = motion.step(now: 0.2, mouse: home, activity: .speaking, microphone: 0, target: target(1, anchor))
        let arrival = motion.step(now: 0.7, mouse: moved, activity: .speaking, microphone: 0, target: target(1, anchor))
        let holds = (0..<8).compactMap { index in
            let angle = Double(index) * .pi / 4
            let pointer = CGPoint(x: 700 + 130 * cos(angle), y: 390 + 100 * sin(angle))
            return motion.step(now: 0.8 + Double(index) * 0.02, mouse: pointer, activity: .idle,
                               microphone: 0, target: target(1, anchor))
        }
        let next = motion.step(now: 1.0, mouse: moved, activity: .speaking, microphone: 0, target: target(2, second))
        let nextArrival = motion.step(now: 1.2, mouse: home, activity: .speaking, microphone: 0, target: target(2, second))
        let retract = motion.step(now: 1.3, mouse: moved, activity: .idle, microphone: 0, target: nil)
        let stillReturning = motion.step(now: 1.4, mouse: home, activity: .idle, microphone: 0, target: nil)
        let back = motion.step(now: 2.0, mouse: moved, activity: .idle, microphone: 0, target: nil)
        let after = motion.step(now: 2.1, mouse: moved, activity: .idle, microphone: 0, target: nil)

        let rect = CGRect(x: 210, y: 92, width: 80, height: 20)
        let first = CGPoint(x: 60, y: 100), labelEdge = CGPoint(x: 200, y: 100)
        let line = GuideInkTip.position(anchor: first, attach: labelEdge, rect: rect, leaderProgress: 0.25,
                                        visibleCharacters: 0, characterCount: 2, glyphEdges: [0, 6, 30])
        let letter = GuideInkTip.position(anchor: first, attach: labelEdge, rect: rect, leaderProgress: 0.8,
                                          visibleCharacters: 1.5, characterCount: 2, glyphEdges: [0, 6, 30])
        return [
            ("guide: thinking animates before leaving for work",
             (thinking?.thinking ?? 0) > 0.6 && departure?.flight != nil),
            ("guide: work tip and parked guide ignore an injected pointer",
             arrival?.position == anchor && holds.count == 8 && holds.allSatisfy { $0.position == anchor && $0.anchored }),
            ("guide: a nearby second part gets its own flight and landing",
             next?.flight != nil && nextArrival?.position == second),
            ("guide: lands beside the current pointer without a second jump",
             retract?.flight != nil && stillReturning?.flight != nil
             && back?.position == CompanionMotion.follow(near: moved) && after?.position == back?.position && after?.flight == nil),
            ("guide: label tip follows the leader and fractional proportional glyph edges",
             line == CGPoint(x: 95, y: 100) && abs(letter.x - 258) < 0.001 && abs(letter.y - 108.8) < 0.001)
        ]
    }

}
