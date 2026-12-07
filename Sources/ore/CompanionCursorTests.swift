import CoreGraphics
import ORECursor

func companionCursorTests() {
    let mouse = CGPoint(x: 50, y: 140)
    let follow = CGPoint(x: 66, y: 122)
    var motion = CompanionMotion()
    func frame(_ t: Double, _ activity: CompanionActivity = .speaking,
               mouse: CGPoint = mouse, target: CompanionMotion.Target? = nil) -> CompanionMotion.Frame? {
        motion.step(now: t, mouse: mouse, activity: activity, microphone: 0.9, target: target)
    }

    check("the companion is hidden at launch", frame(0, .idle) == nil)
    let resting = frame(0.1)
    check("the companion appears down-right of the unchanged pointer", resting?.position == follow)
    check("the ghost has zero offset and zero opacity at rest",
          resting.map { $0.position == $0.ghost && $0.ghostOpacity == 0 } == true)
    let moved = CGPoint(x: 95, y: 140)
    let tracking = frame(0.116, mouse: moved)?.position.x ?? 0
    check("the companion follows with a damped lag", tracking > follow.x && tracking < moved.x + 16)
    _ = frame(0.2, .listening)
    let listening = frame(0.3, .listening)
    check("listening springs in the microphone ticks", (listening?.listening ?? 0) > 0.8 && (listening?.level ?? 0) > 0.8)
    let switching = frame(0.33, .thinking)
    check("the thinking dots crossfade with the listening ticks",
          switching.map { $0.listening > 0 && $0.listening < 1 && $0.thinking > 0 && $0.thinking < 1 } == true)

    let entry = CGPoint(x: 466, y: 122)
    let target = CompanionMotion.Target(beat: 3, entry: entry, tip: entry)
    let start = frame(0.4, target: target)
    check("a distant drawing beat starts an outbound flight",
          motion.phase == .outbound && motion.beat == 3 && (start?.position.x ?? 0) < entry.x)
    let previous = frame(0.62, target: target)
    let mid = frame(0.7, target: target)
    check("the outbound cursor climbs and grows before reaching the ink", (mid?.position.y ?? 0) > entry.y && (mid?.scale ?? 0) > 1.2)
    if let mid, let previous {
        let travel = CGPoint(x: mid.position.x - previous.position.x, y: mid.position.y - previous.position.y)
        let behind = CGPoint(x: mid.ghost.x - mid.position.x, y: mid.ghost.y - mid.position.y)
        check("the in-flight ghost replays the path behind the triangle, with speed-limited opacity",
              travel.x * behind.x + travel.y * behind.y < 0 && mid.ghostOpacity > 0.1 && mid.ghostOpacity <= 0.35)
    } else {
        check("the in-flight ghost has motion samples", false)
    }
    let land = frame(1.02, target: target)
    check("the outbound cursor lands exactly at the first ink point", motion.phase == .drawing && land?.position == entry)
    let pen = CGPoint(x: 500, y: 112)
    let draw = frame(1.05, target: .init(beat: 3, entry: entry, tip: pen))
    check("the drawing cursor rides just below and beside the pen tip with a small wiggle",
          draw.map { $0.position.x == pen.x + 5 && abs($0.position.y - (pen.y - 13)) <= 0.65 } == true)
    _ = frame(1.10)
    _ = frame(1.16, mouse: CGPoint(x: 150, y: 140))
    check("a return survives exactly 100 points of mouse movement", motion.phase == .returning)
    _ = frame(1.19, mouse: CGPoint(x: 151, y: 140))
    check("a return cancels when the mouse moves over 100 points", motion.phase == .following)
    _ = frame(1.20, .idle)
    check("the companion follows for two seconds after the answer",
          frame(2.8, .idle)?.opacity == 1 && frame(3.19, .idle).map { $0.opacity < 0.1 } == true
              && frame(3.21, .idle) == nil)
    check("the guide stays inside its display near a corner",
          CompanionMotion.follow(near: CGPoint(x: 299, y: 1), on: CGRect(x: 0, y: 0, width: 300, height: 200))
              == CGPoint(x: 267, y: 19))

    let flight = GuideFlight(from: .zero, to: CGPoint(x: 800, y: 0))
    let apex = flight.pose(at: 0.5)
    check("companion flight uses raised Bézier controls, smoothstep and a 30 percent scale pulse",
          flight.duration == 1 && abs(apex.position.x - 400) < 0.001 && abs(apex.position.y - 40) < 0.001
              && abs(apex.scale - 1.3) < 0.001 && abs(flight.pose(at: 0.25).position.x - 125) < 0.001)
    check("companion flight duration clamps between 0.6 and 1.4 seconds",
          GuideFlight(from: .zero, to: CGPoint(x: 1, y: 1)).duration == 0.6
              && GuideFlight(from: .zero, to: CGPoint(x: 4000, y: 0)).duration == 1.4)
    check("companion switches amber over dark or teal and defaults to blue without a sample",
          CompanionColor.choose(luminance: 0.1).rawValue == 0xE8A33A
              && CompanionColor.choose(luminance: 0.7, isTeal: true) == .amber
              && CompanionColor.choose(luminance: 0.9).rawValue == 0x2F6BFF
              && CompanionColor.choose(luminance: nil) == .blue)
}
