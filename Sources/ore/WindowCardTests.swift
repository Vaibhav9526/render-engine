import AppKit
import OREAgent
import ORERender
import OREScene

/// Headless fixtures for the same compositor used by snapshot2d and the live overlay.
func windowCardTests() {
    let source = """
    {
      "width":320,"height":200,"lineDurations":[1,2],"answerEnd":2.8,
      "beats":[
        {"say":"","marks":[
          {"kind":"card","style":"window","cardID":"one","at":[20,20],"width":130,"height":150,
           "text":"A window","duration":0.45,"advance":0.1},
          {"kind":"line","points":[[30,36],[172,36],[172,155],[26,155]],"size":7,"color":"#FF0000",
           "halo":false,"duration":0.5,"advance":0.1}
        ]},
        {"say":"","marks":[
          {"kind":"card","style":"window","cardID":"two","at":[165,20],"width":130,"height":150,
           "text":"Later","duration":0.45,"advance":0.1}
        ]}
      ]
    }
    """
    do {
        var scene = try JSONDecoder().decode(InkScene.self, from: Data(source.utf8))
        let plain = try InkRenderer(scene: scene)
        let early = try windowPixels(plain, at: 0.12)
        let ready = try windowPixels(plain, at: 0.46)
        let both = try windowPixels(plain, at: 2.5)
        let ended = try windowPixels(plain, at: 2.8)
        check("window cards fade and scale to their bounds on the line clock",
              early.near(35, 80, [238, 241, 246]) == false && ready.near(35, 80, [238, 241, 246])
                  && !early.near(21, 80, [238, 241, 246]) && ready.near(21, 80, [238, 241, 246]))
        check("window title bar keeps its color and spatially associated ink clips to its body",
              both.near(46, 36, [201, 208, 220]) && both.near(20, 155, [238, 241, 246])
                  && both.redPixels(x: 45..<133, y: 150..<161) > 40
                  && both.redPixels(x: 150..<182, y: 20..<170) == 0)
        check("window cards appear in beat order and clear together at answer end",
              ready.alpha(210, 80) == 0 && both.near(210, 80, [238, 241, 246])
                  && ended.alpha(80, 80) == 0 && ended.alpha(210, 80) == 0)

        // An oversized rect crosses both the host title bar and the neighboring card.
        scene.stage = StageScene(rect: CGRect(x: 93, y: 15, width: 125, height: 143), cardID: "one", orbit: 0,
                                 parts: [StagePart(kind: "sphere", color: "#3D69AB")])
        let embedded = try InkRenderer(scene: scene)
        var pending = scene
        pending.stageStart = 3
        let blank = try windowPixels(InkRenderer(scene: pending), at: 2.5)
        let result = try windowPixels(embedded, at: 2.5)
        check("embedded 3D fills the window body and clips at its edges",
              result.differences(from: blank, x: 125..<150, y: 52..<150) > 50
                  && result.differences(from: blank, x: 0..<320, y: 0..<49) == 0
                  && result.differences(from: blank, x: 150..<320, y: 50..<180) == 0)
        scene.stage?.rect = CGRect(x: 35, y: 55, width: 105, height: 100)
        scene.stage?.cardID = nil
        let autoHost = try InkRenderer(scene: scene)
        let auto = try windowPixels(autoHost, at: 2.5)
        check("model-hosting window body is white with the same muted title bar",
              auto.near(25, 90, [255, 255, 255]) && auto.near(46, 36, [201, 208, 220]))
        check("an embedded rect without an ID selects its containing window",
              auto.differences(from: blank, x: 38..<135, y: 55..<148) > 50
                  && auto.differences(from: blank, x: 150..<320, y: 20..<170) == 0)

        var label = Mark(kind: "label3d", text: "Pivot", duration: 0.4, advance: 0.2)
        label.style = "handwritten"
        label.partID = 1
        label.at = CGPoint(x: 33, y: 57)
        scene.beats[1].marks.append(label)
        let withLabel = try InkRenderer(scene: scene)
        let labeled = try windowPixels(withLabel, at: 2.5)
        // The label now sits in a column beside the model (its `at` hint is ignored), so look for ink anywhere in the body.
        check("handwritten 3D labels and their leaders use canvas coordinates inside the window",
              labeled.differences(from: auto, x: 20..<150, y: 50..<165) > 60
                  && labeled.differences(from: auto, x: 150..<320, y: 20..<170) == 0)
    } catch {
        check("headless window cards: \(error.localizedDescription)", false)
    }

    do {
        let pose = [StagePose(time: 1, rotation: SIMD3(0, 0, 15)),
                    StagePose(time: 3, rotation: .zero),
                    StagePose(time: 5, rotation: SIMD3(0, 0, -15))]
        let stage = StageScene(orbit: 0, parts: [
            StagePart(kind: "wedge", pos: SIMD3(0, 0.5, 0)),
            StagePart(kind: "box", pos: SIMD3(0, 1.1, 0), scale: SIMD3(4, 0.2, 0.65), pose: pose),
            StagePart(kind: "cylinder", pos: SIMD3(-1.5, 1.4, 0), scale: SIMD3(0.5, 0.4, 0.5), parent: 2),
            StagePart(kind: "cylinder", pos: SIMD3(1.5, 1.4, 0), scale: SIMD3(0.5, 0.4, 0.5), parent: 2)
        ])
        let renderer = try StageRenderer(scene: stage)
        let size = CGSize(width: 300, height: 200)
        let left = renderer.projectedParts(at: 1, canvas: size)
        let level = renderer.projectedParts(at: 3, canvas: size)
        let right = renderer.projectedParts(at: 5, canvas: size)
        let midpoint = renderer.projectedParts(at: 2, canvas: size)
        func y(_ anchors: [Int: CGPoint], _ id: Int) -> CGFloat { anchors[id]?.y ?? -.infinity }
        check("pose interpolation tilts both attached weights around a stationary pivot",
              y(left, 3) > y(midpoint, 3) && y(midpoint, 3) > y(level, 3) && y(level, 3) > y(right, 3)
                  && y(left, 4) < y(level, 4) && y(level, 4) < y(right, 4)
                  && left[1] != nil && left[1] == right[1])
        var invalid = stage
        invalid.parts[1].pose?.reverse()
        check("pose keys must be in increasing stage-time order", (try? StageRenderer(scene: invalid)) == nil)
        invalid = stage
        invalid.parts[2].parent = 4
        check("an animated child cannot reference a later part", (try? StageRenderer(scene: invalid)) == nil)
    } catch {
        check("headless stage poses: \(error.localizedDescription)", false)
    }
}

/// The captured lever's geometry and pose keys, through the snapshot-agent JSON Lines path.
func animatedLeverRegressionTests() {
    let figure = """
    {"do":"stage3d","stageID":"lever","rect":[410,270,650,435],"parts":[
      {"kind":"roundedbox","id":1,"pos":[0,0,0],"scale":[6.4,0.24,0.72],"mat":"paint:blue","pose":[
        {"time":0,"rotation":[0,0,0]},{"time":1.2,"rotation":[0,0,17]},{"time":2.5,"rotation":[0,0,0]},
        {"time":3.8,"rotation":[0,0,-17]},{"time":5.1,"rotation":[0,0,0]},{"time":6.2,"rotation":[0,0,10]},
        {"time":7.3,"rotation":[0,0,0]}]},
      {"kind":"roundedbox","id":2,"parent":1,"pos":[-2.45,0.36,0],"scale":[0.72,0.48,0.62],"mat":"paint:leaf"},
      {"kind":"roundedbox","id":3,"parent":1,"pos":[2.45,0.36,0],"scale":[0.72,0.48,0.62],"mat":"paint:leaf"},
      {"kind":"roundedbox","id":4,"pos":[0,-1.36,0],"scale":[1.95,0.24,1.45],"mat":"wood"},
      {"kind":"frustum","id":5,"pos":[0,-0.68,0],"scale":[1.12,1.18,1.02],"mat":"wood"},
      {"kind":"cyl","id":6,"pos":[0,0,0],"scale":[0.42,1.04,0.42],"rot":[90,0,0],"mat":"brass"}
    ]}
    """.replacingOccurrences(of: "\n", with: "")
    let input = """
    {"say":"The lever rocks around its pivot.","marks":[]}
    {"say":"Watch both ends.","marks":[]}
    {"say":"The weights stay attached.","marks":[{"do":"card","style":"window","rect":[390,220,690,510],"text":"The balancing lever"},\(figure)]}
    {"say":"The pin is the fulcrum.","marks":[{"do":"label3d","stageID":"lever","partID":6,"text":"Fulcrum"}]}
    {"say":"The two weights match.","marks":[{"do":"label3d","stageID":"lever","partID":2,"text":"Equal weight"}]}
    {"say":"The turning effects cancel.","marks":[{"do":"label3d","stageID":"lever","partID":3,"text":"Equal weight"}]}
    """
    var parser = BeatStreamParser(canvas: CGSize(width: 1440, height: 900))
    let beats = parser.feed(input + "\n").compactMap { event -> Beat? in
        if case .beatDone(_, let beat) = event { return beat }
        return nil
    }
    let scene = StageBuilder.inkScene(width: 1440, height: 900, beats: beats, lineDurations: Array(repeating: 3, count: beats.count))
    guard var stage = scene.stage, let start = scene.stageStart, let rect = scene.stageRect, stage.parts.count == 6 else {
        check("captured lever parses into its six-part stage", false)
        return
    }
    do {
        let ink = try InkRenderer(scene: scene)
        let before = try windowPixels(ink, at: 0)
        let rocking = try windowPixels(ink, at: 9)
        let late = try windowPixels(ink, at: 12)
        let centerX = Int(rect.midX), centerY = Int(rect.midY)
        check("captured lever renders at 0, 9 and 12 seconds on the reply clock",
              start == 6 && before.alpha(centerX, centerY) == 0
                  && rocking.alpha(centerX, centerY) == 255 && late.alpha(centerX, centerY) == 255)

        let renderer = try StageRenderer(scene: stage)
        func anchorPositions(_ time: Double) -> [Int: CGPoint] {
            renderer.projectedParts(at: time - start, canvas: rect.size)
        }
        // Let every part grow in before sampling the opening pose. Delaying the same keys keeps
        // the camera's extent calculation identical to the captured reply.
        var delayed = stage
        delayed.parts[0].pose = delayed.parts[0].pose?.map { StagePose(time: $0.time + 2, rotation: $0.rotation) }
        let still = try StageRenderer(scene: delayed)
        let level = still.projectedParts(at: 1.5, canvas: rect.size)
        let tilted = anchorPositions(9)
        let nearEnd = anchorPositions(12)
        let settled = anchorPositions(start + 7.3)
        func span(_ anchors: [Int: CGPoint]) -> CGFloat {
            guard let pivot = anchors[1], let left = anchors[2], let right = anchors[3],
                  left.x < pivot.x, pivot.x < right.x else { return 0 }
            return right.x - left.x
        }
        check("captured lever weights stay at opposite ends at 9 and 12 seconds",
              min(span(tilted), span(nearEnd)) > rect.width * 0.2 && span(level) > rect.width * 0.2)
        check("both weight projections return to their pre-motion positions after the final pose",
              [2, 3].allSatisfy { id in
                  guard let a = level[id], let b = settled[id] else { return false }
                  return hypot(a.x - b.x, a.y - b.y) < 0.01
              })
        stage.orbit = 0.09
        let orbiting = try StageRenderer(scene: stage)
        let movingView = orbiting.projectedParts(at: 7.3, canvas: rect.size)
        check("a model-authored orbit still changes the camera of a pose-keyframed stage",
              abs((movingView[2]?.x ?? 0) - (settled[2]?.x ?? 0)) > 10)
    } catch {
        check("captured lever regression: \(error.localizedDescription)", false)
    }
}

private struct WindowPixels {
    let bitmap: NSBitmapImageRep

    func alpha(_ x: Int, _ y: Int) -> Int { bitmap.colorAt(x: x, y: y).map { Int(($0.alphaComponent * 255).rounded()) } ?? -1 }

    func near(_ x: Int, _ y: Int, _ rgb: [Int]) -> Bool {
        guard let color = bitmap.colorAt(x: x, y: y), color.alphaComponent > 0.99 else {
            return false
        }
        return zip([color.redComponent, color.greenComponent, color.blueComponent], rgb)
            .allSatisfy { abs($0 * 255 - CGFloat($1)) < 4 }
    }

    func redPixels(x: Range<Int>, y: Range<Int>) -> Int {
        count(x: x, y: y) { x, y in
            guard let color = bitmap.colorAt(x: x, y: y) else { return false }
            return color.alphaComponent > 0.5 && color.redComponent > 0.80 && color.greenComponent < 0.39
        }
    }

    func differences(from other: Self, x: Range<Int>, y: Range<Int>) -> Int {
        count(x: x, y: y) { bitmap.colorAt(x: $0, y: $1) != other.bitmap.colorAt(x: $0, y: $1) }
    }

    func count(x: Range<Int>, y: Range<Int>, where matches: (Int, Int) -> Bool) -> Int {
        y.reduce(0) { rows, row in rows + x.reduce(0) { $0 + (matches($1, row) ? 1 : 0) } }
    }
}

private func windowPixels(_ renderer: InkRenderer, at time: Double) throws -> WindowPixels {
    guard let bitmap = NSBitmapImageRep(data: try renderer.png(at: time, background: "transparent")) else {
        throw CocoaError(.fileReadCorruptFile)
    }
    return WindowPixels(bitmap: bitmap)
}
