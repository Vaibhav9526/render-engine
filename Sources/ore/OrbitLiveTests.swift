import AppKit
import ORERender
import OREAgent
import OREScene

/// Orbit control and live motion: the pure logic in ORERender, plus hit-testing, the validator, the stage builder and a render.
func orbitLiveTests() {
    for (name, passed) in orbitLiveSelfTests() { check(name, passed) }

    // Hit testing: the overlay takes mouse events over the 3D card only. Window is 2880x1800 points here for a 1440x900 canvas.
    let card = CGRect(x: 300, y: 100, width: 400, height: 300)       // top-left canvas points
    let canvas = CGSize(width: 1440, height: 900), window = CGSize(width: 2880, height: 1800)
    // Card centre (500, 250) canvas = (1000, 500) window top-left = (1000, 1300) AppKit bottom-left.
    check("hit test: the pointer over the card takes events", OrbitHitTest.accepts(mouse: CGPoint(x: 1000, y: 1300), card: card, canvas: canvas, window: window))
    check("hit test: the same point flipped vertically is outside", !OrbitHitTest.accepts(mouse: CGPoint(x: 1000, y: 500), card: card, canvas: canvas, window: window))
    check("hit test: everywhere else passes through", !OrbitHitTest.accepts(mouse: CGPoint(x: 100, y: 100), card: card, canvas: canvas, window: window)
          && !OrbitHitTest.accepts(mouse: CGPoint(x: 1000, y: 1300), card: nil, canvas: canvas, window: window))
    check("hit test: edges are inclusive of the card and garbage is refused",
          OrbitHitTest.accepts(mouse: CGPoint(x: 601, y: 1599), card: card, canvas: canvas, window: window)
          && !OrbitHitTest.accepts(mouse: CGPoint(x: Double.nan, y: 1), card: card, canvas: canvas, window: window)
          && !OrbitHitTest.accepts(mouse: CGPoint(x: 1, y: 1), card: card, canvas: .zero, window: window))

    // Validator: loops and emitters.
    let json = """
    {"do":"stage3d","stageID":"s","parts":[{"kind":"sphere","name":"a","r":0.3,"loop":[{"type":"bob","amp":0.1,"period":2},{"type":"bob","period":0.01},{"type":"flow","period":2},{"type":"spin","period":-3},{"type":"teleport"},{"type":"pulse","amp":0.1},{"type":"pulse","amp":0.2},{"type":"pulse","amp":0.3},{"type":"pulse","amp":0.4}]}],
     "emitters":[{"pos":[0,1,0],"life":1,"rate":50,"max":9999},{"pos":[0,1,0],"life":99,"rate":50},{"pos":[0,1],"life":1,"rate":50},{"pos":[0,1,0],"life":1,"rate":50,"color":["red","blue"]},
                 {"pos":[0,1,0],"life":1,"rate":20},{"pos":[0,2,0],"life":1,"rate":20},{"pos":[0,3,0],"life":1,"rate":20},{"pos":[0,4,0],"life":1,"rate":20}]}
    """
    var parser = BeatStreamParser(canvas: CGSize(width: 1440, height: 900))
    var mark: Mark?
    let flat = json.replacingOccurrences(of: "\n", with: " ")
    for event in parser.feed("{\"say\":\"x\",\"marks\":[" + flat + "]}\n") { if case let .beatDone(_, beat) = event { mark = beat.marks.first } }
    let loops = mark?.parts?.first?.loop ?? []
    check("validator drops loops with bad ranges and keeps at most 4 per part", loops.count == 4 && loops.allSatisfy { $0.problem == nil })
    let emitters = mark?.emitters ?? []
    check("validator keeps 3 emitters per stage and drops bad ones (life, pos, colour)", emitters.count == 3 && emitters.allSatisfy { $0.problem == nil })
    check("validator caps particles at 300 per emitter", emitters.allSatisfy { ($0.max ?? 0) <= 300 } && emitters.first?.max == 300)

    // Builder: copies, legacy fields, emitter start times.
    var built = Mark(kind: "stage3d", duration: 0.35, advance: 0.12)
    var drop = StagePartMotion(kind: "sphere", name: "drop")
    drop.loop = [StagePartLoop(type: "flow", period: 2, path: [[0, 2, 0], [0, 0, 0]], count: 3)]
    var old = StagePartMotion(kind: "box", name: "fan")
    old.spin = [3]
    built.parts = [StagePartMotion(kind: "box", name: "base"), drop, old]
    var emitter = StageEmitter(pos: [0, 1, 0], life: 1, rate: 10)
    emitter.after = "drop"
    built.emitters = [emitter]
    let resolved = StageBuilder.resolved(from: built)
    check("a flow loop with count 3 becomes three parts with spread phases",
          resolved.parts.count == 5 && Set(resolved.parts.compactMap { $0.loops?.first?.phase }).count == 3 && resolved.keys.contains("drop#3"))
    check("the older spin field becomes a spin loop", resolved.parts.last?.loops?.first?.type == "spin")
    let started = StageBuilder.emitters(from: built, keys: resolved.keys)
    check("an emitter starts when the part it waits for has grown in", started.first?.start == StageEmitter.grownAt(index: 1) + 0.1)

    // Render: the loop starts after growth, the emitter draws, and the camera answers to the user view.
    do {
        var scene = StageScene(parts: [
            StagePart(kind: "box", pos: SIMD3(0, 0, 0), scale: SIMD3(2, 0.2, 2)),
            { var p = StagePart(kind: "sphere", pos: SIMD3(0, 2, 0), scale: SIMD3(0.3, 0.3, 0.3))
              p.loops = [StagePartLoop(type: "flow", period: 2, path: [[0, 2, 0], [0, 0.4, 0]], from: 0, to: 0.8)]; return p }()
        ])
        scene.width = 400; scene.height = 300
        var e = StageEmitter(pos: [0, 0.5, 0], life: 1, rate: 40); e.glow = true; e.start = 0.3; e.speed = [1, 2]
        scene.emitters = [e]
        let renderer = try StageRenderer(scene: scene)
        let canvas = CGSize(width: 400, height: 300)
        let grown = StageEntry.partGrown(index: 1)
        let early = renderer.projectedParts(at: grown + 0.2, canvas: canvas)[2]
        let late = renderer.projectedParts(at: grown + 1.0, canvas: canvas)[2]
        check("a looping part moves right after it has grown in, on the stage clock", early != nil && late != nil && abs((early?.y ?? 0) - (late?.y ?? 0)) > 5)
        let plain = renderer.projectedParts(at: 3, canvas: canvas)[1]
        renderer.userView = StageUserView(yaw: 1.2, pitch: 0.5, zoom: 1.5)
        let turned = renderer.projectedParts(at: 3, canvas: canvas)[1]
        renderer.userView = .identity
        check("labels' part anchors follow the user camera", plain != nil && turned != nil && plain != turned)
        let png = try renderer.png(at: 3, background: "#ffffff")
        check("a stage with particles renders", png.count > 1000)
        renderer.userView = StageUserView(yaw: 2, pitch: -1.3, zoom: 2.5)
        check("a stage renders at extreme user views", (try renderer.png(at: 3, background: "#ffffff")).count > 1000)
    } catch {
        check("live motion render (\(error))", false)
    }
}
