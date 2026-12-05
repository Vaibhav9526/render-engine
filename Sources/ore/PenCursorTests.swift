import CoreGraphics
import Foundation
import OREScene
import ORECursor

private func mark(_ kind: String, duration: Double = 1, advance: Double = 1, _ configure: (inout Mark) -> Void = { _ in }) -> Mark {
    var m = Mark(kind: kind, duration: duration, advance: advance); configure(&m); return m
}

private func near(_ p: CGPoint?, _ x: Double, _ y: Double, tolerance: Double = 0.5) -> Bool {
    guard let p else { return false }
    return abs(Double(p.x) - x) <= tolerance && abs(Double(p.y) - y) <= tolerance
}

func penCursorTests() {
    // Scene: a card (centre 200,150), then a line from (50,50) to (250,50), then a chip at (400,300). One beat of 6 s, pace 1:
    // marks start at 0, 1 (card advance 1), 2 and last lasts its duration. Durations 1 each.
    let card = mark("card") { $0.rect = CGRect(x: 100, y: 100, width: 200, height: 100) }
    let line = mark("line") { $0.points = [CGPoint(x: 50, y: 50), CGPoint(x: 250, y: 50)] }
    let chip = mark("chip") { $0.text = "Pivot"; $0.at = CGPoint(x: 400, y: 300) }
    let scene = InkScene(width: 800, height: 600, beats: [Beat(say: "x", marks: [card, line, chip])], lineDurations: [3])
    let path = PenPath(scene: scene)
    check("the pen path exists for a scene with geometry", !path.isEmpty)
    check("before the first mark there is no pen position", path.position(at: -0.1) == nil)
    check("a card is placed at its centre", near(path.position(at: 0.5), 200, 150))
    check("a stroke's pen is at its start when it begins and half way at half progress", near(path.position(at: 1.0), 50, 50, tolerance: 2) && near(path.position(at: 1.5), 150, 50, tolerance: 2))
    check("a stroke's pen reaches its end", near(path.position(at: 1.999), 250, 50, tolerance: 2))
    check("a chip is placed at its position", near(path.position(at: 2.5), 400, 300))
    check("after the last mark the pen rests at its end", near(path.position(at: 20), 400, 300))
    check("a time that is not finite gives no position", path.position(at: .nan) == nil && path.position(at: .infinity) == nil)

    // Gap between marks: the card (0...0.5 at pace 1.0 here) then the line starts later; the pen glides between them.
    let spaced = InkScene(width: 800, height: 600, beats: [Beat(say: "x", marks: [mark("dot", duration: 0.2, advance: 2) { $0.at = CGPoint(x: 0, y: 0) },
                                                                                    mark("dot", duration: 0.2, advance: 1) { $0.at = CGPoint(x: 100, y: 200) }])], lineDurations: [2.2])
    let glide = PenPath(scene: spaced)
    let mid = glide.position(at: 1.1)
    check("between marks the pen glides from the last position toward the next", mid != nil && mid!.x > 10 && mid!.x < 90 && near(mid, 50, 100, tolerance: 20))   // the pen arrives PenPath.arrivalLead early, so the middle of the gap is a little past half way
    check("the glide is monotone toward the next mark", glide.position(at: 0.8)!.x < glide.position(at: 1.4)!.x)

    // Voice only: marks without geometry give nothing.
    let silent = InkScene(width: 800, height: 600, beats: [Beat(say: "just words", marks: [])], lineDurations: [3])
    check("a scene with no marks has no pen path", PenPath(scene: silent).isEmpty && PenPath(scene: silent).position(at: 1) == nil)
    let unknown = InkScene(width: 800, height: 600, beats: [Beat(say: "x", marks: [mark("point"), mark("screen")])], lineDurations: [2])
    check("marks of kinds without geometry give no pen position", PenPath(scene: unknown).position(at: 1) == nil)
    let cue = mark("point") { $0.at = CGPoint(x: 220, y: 80) }
    let marquee = mark("marquee") { $0.rect = CGRect(x: 300, y: 140, width: 60, height: 80) }
    let cues = PenPath(scene: InkScene(width: 800, height: 600, beats: [Beat(say: "", marks: [cue, marquee])]))
    check("the guide settles inside a point cue and at the corner of a marquee",
          near(cues.entry, 220, 80) && near(cues.position(at: 1.2), 300, 140))
    let broken = InkScene(width: 800, height: 600, beats: [Beat(say: "x", marks: [card])], lineDurations: [-1])
    check("an invalid timeline gives no pen path instead of a crash", PenPath(scene: broken).isEmpty)
    let circle = InkScene(width: 800, height: 600, beats: [Beat(say: "x", marks: [mark("circle") { $0.at = CGPoint(x: 300, y: 300); $0.radius = 50 }])], lineDurations: [1])
    let ring = PenPath(scene: circle)
    check("a circle's pen stays on the ring", [0.1, 0.4, 0.8].allSatisfy { t in ring.position(at: t).map { abs(hypot($0.x - 300, $0.y - 300) - 50) < 1.5 } ?? false })
    let text = InkScene(width: 800, height: 600, beats: [Beat(say: "x", marks: [mark("text") { $0.text = "hello"; $0.at = CGPoint(x: 100, y: 100); $0.size = 20 }])], lineDurations: [1])
    let written = PenPath(scene: text)
    check("a text mark's pen writes left to right along its line", written.position(at: 0.1)!.x < written.position(at: 0.9)!.x && abs(written.position(at: 0.5)!.y - 110) < 0.5)

    // The pen follows the one timeline the renderer uses.
    let planned = try? InkTimeline.plan(scene)
    check("the pen shares the renderer's timeline", planned?.count == 3 && abs(planned![1].placement.start - 1.0) < 1e-9)

    // Cursor: spring settling, ghost lag, canvas mapping, the look.
    var follower = PenFollower(at: CGPoint(x: 0, y: 0))
    for _ in 0..<60 { follower.step(toward: CGPoint(x: 300, y: 100), elapsed: 1.0 / 60) }
    check("the spring settles on a fixed target within a second", hypot(follower.position.x - 300, follower.position.y - 100) < 1)
    var chase = PenFollower(at: .zero)
    for i in 1...20 { chase.step(toward: CGPoint(x: Double(i) * 10, y: 0), elapsed: 1.0 / 60) }
    check("the ghost trails behind the triangle while it moves", chase.ghost.x < chase.position.x - 1)
    for _ in 0..<60 { chase.step(toward: CGPoint(x: 200, y: 0), elapsed: 1.0 / 60) }
    check("the ghost fully merges and disappears once the pen rests", chase.ghost == chase.position && chase.ghostOpacity == 0)
    var lagged = PenFollower(at: .zero)
    let positions = (1...30).map { index in
        lagged.step(toward: CGPoint(x: index * 10, y: 0), elapsed: 1.0 / 60)
        return lagged.position.x
    }
    let expectedGhost = positions[24] + 0.2 * (positions[25] - positions[24])
    check("the moving ghost samples the triangle's own path 80 ms ago", abs(lagged.ghost.x - expectedGhost) < 0.01)
    var huge = PenFollower(at: .zero)
    huge.step(toward: CGPoint(x: 100, y: 0), elapsed: 5)
    check("a stalled frame does not fling the cursor past the target", huge.position.x <= 100.0001 && huge.position.x > 0)
    let tri = PenCursorStyle.triangle(center: CGPoint(x: 50, y: 50), size: 16)
    let centroid = CGPoint(x: tri.map(\.x).reduce(0, +) / 3, y: tri.map(\.y).reduce(0, +) / 3)
    check("the triangle's centroid is the pen point and it points right", abs(centroid.x - 50) < 0.01 && abs(centroid.y - 50) < 0.01 && tri[2].x > tri[0].x)
    check("the ghost is 55% size at 35% opacity", PenCursorStyle.ghostScale == 0.55 && PenCursorStyle.ghostOpacity == 0.35 && PenCursorStyle.size == 16)
    check("canvas points map to display points", PenCursor.displayPoint(CGPoint(x: 1024, y: 640), canvas: CGSize(width: 2048, height: 1280), display: CGSize(width: 3072, height: 1920)) == CGPoint(x: 1536, y: 960))
}
