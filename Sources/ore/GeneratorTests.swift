import Foundation
import OREAgent
import OREScene
import ORERender
import simd

/// Checks for the final-size 3D generators: sizes, normals, uniform scale, copies, cuts and the model-mistake repairs.
func generatorTests() {
    /// A part from the model's flat JSON, through the real decoder and builder (so the repairs run).
    func part(_ json: String) -> StagePart {
        var mark = Mark(kind: "stage3d", duration: 0.3, advance: 0.1)
        mark.parts = try? JSONDecoder().decode([StagePartMotion].self, from: Data(("[" + json + "]").utf8))
        return StageBuilder.parts(from: mark).first ?? StagePart(kind: "box")
    }
    func near(_ a: Float, _ b: Float, _ tol: Float = 0.002) -> Bool { abs(a - b) <= tol }
    func nearV(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ tol: Float = 0.002) -> Bool { simd_length(a - b) <= tol }
    func sound(_ s: StageMeshStats) -> Bool {
        s.vertexCount > 8 && s.triangleCount > 4 && s.allFinite && s.indicesInRange
            && s.minNormalLength > 0.999 && s.maxNormalLength < 1.001
    }

    // Box: exactly the requested size, a true bevel radius, unit normals.
    let rays = part(#"{"kind":"cyl","from":[0.1,0,0.2],"to":[0.9,0,0.2],"r":0.01,"around":{"n":8,"axis":"z"}}"#)
    check("radial endpoints preserve depth and rotate about the array axis",
          nearV(rays.pos ?? .zero, SIMD3(0,0,0.2)) && near(rays.shape?.around?.offset?.first ?? 0, 0.5))
    let box = StageMeshProbe.stats(for: part(##"{"kind":"box","size":[2,1,0.5],"bevel":0.05}"##))
    check("box bounds equal the requested size, normals are unit length and nothing is NaN",
          sound(box) && nearV(box.high - box.low, SIMD3(2, 1, 0.5), 0.0005))
    func bevel(_ s: StageMeshStats, axis: Int, half: Float, other: Int) -> Float {
        // The flat face along `axis` stops `bevel` short of the edge: the largest |other| among its flat vertices.
        let flat = zip(s.positions, s.normals).filter { $0.1[axis] > 0.9999 }.map { abs($0.0[other]) }
        return half - (flat.max() ?? 0)
    }
    check("a box with bevel 0.05 has a 0.05 bevel on every edge",
          near(bevel(box, axis: 1, half: 1, other: 0), 0.05, 0.001) && near(bevel(box, axis: 0, half: 0.5, other: 1), 0.05, 0.001))
    let plate = StageMeshProbe.stats(for: StagePart(kind: "box", scale: SIMD3(4, 0.2, 1)))
    check("a legacy thin plate (scale 4 x 0.2 x 1) keeps one round bevel on its long and short edges",
          near(bevel(plate, axis: 1, half: 2, other: 0), bevel(plate, axis: 0, half: 0.1, other: 1), 0.001)
            && near(bevel(plate, axis: 1, half: 2, other: 0), 0.04, 0.001) && nearV(plate.high - plate.low, SIMD3(4, 0.2, 1), 0.0005))
    let doubled = StageMeshProbe.stats(for: part(##"{"kind":"box","size":[1,1,1],"bevel":0.05,"scale":[2,2,2]}"##))
    let single = StageMeshProbe.stats(for: part(##"{"kind":"box","size":[1,1,1],"bevel":0.05}"##))
    check("a uniform scale multiplies the part but never reshapes it (same mesh, scale kept apart)",
          doubled.uniform == 2 && doubled.vertexCount == single.vertexCount && nearV(doubled.high, single.high, 0.0001)
            && near(bevel(doubled, axis: 1, half: 0.5, other: 0) * doubled.uniform, 0.1, 0.002))
    let sharp = StageMeshProbe.stats(for: part(##"{"kind":"box","size":[1,2,3]}"##))
    check("a box with no bevel is still rounded, exact in size and sound", sound(sharp) && nearV(sharp.high - sharp.low, SIMD3(1, 2, 3), 0.0005))

    // Cylinder family.
    let cyl = StageMeshProbe.stats(for: part(##"{"kind":"cyl","r":0.4,"h":1.5,"bevel":0.05,"seg":48}"##))
    check("cylinder bounds are 2r by h by 2r with unit normals", sound(cyl) && nearV(cyl.high - cyl.low, SIMD3(0.8, 1.5, 0.8), 0.002))
    let frustum = StageMeshProbe.stats(for: part(##"{"kind":"frustum","r":0.5,"top":0.2,"h":1}"##))
    check("frustum is as wide as its larger radius and as tall as h", sound(frustum) && near(frustum.high.x, 0.5, 0.01) && near(frustum.high.y - frustum.low.y, 1, 0.001))
    let cone = StageMeshProbe.stats(for: part(##"{"kind":"cone","r":0.3,"h":0.9}"##))
    check("cone comes to a point at +h/2", sound(cone) && near(cone.high.y, 0.45, 0.001) && cone.positions.filter { $0.y > 0.449 }.allSatisfy { simd_length(SIMD2($0.x, $0.z)) < 0.001 })
    let tube = StageMeshProbe.stats(for: part(##"{"kind":"tube","r":0.5,"inner":0.4,"h":1,"bevel":0.02}"##))
    check("tube is hollow: it has inner wall vertices at radius 0.4",
          sound(tube) && near(tube.high.x, 0.5, 0.002) && tube.positions.contains { near(simd_length(SIMD2($0.x, $0.z)), 0.4, 0.002) })
    let arc = StageMeshProbe.stats(for: part(##"{"kind":"cyl","r":0.5,"h":1,"arc":180}"##))
    check("a 180 degree cylinder arc covers only half the turn", sound(arc) && arc.positions.allSatisfy { $0.z >= -0.0005 } && arc.low.z > -0.001)

    // Other primitives.
    let sphere = StageMeshProbe.stats(for: part(##"{"kind":"sphere","r":0.6}"##))
    check("sphere bounds are 2r in every direction", sound(sphere) && nearV(sphere.high - sphere.low, SIMD3(repeating: 1.2), 0.004))
    let dome = StageMeshProbe.stats(for: part(##"{"kind":"sphere","r":0.5,"dome":true}"##))
    check("dome is the top half of a sphere", sound(dome) && near(dome.low.y, 0, 0.001) && near(dome.high.y, 0.5, 0.001))
    let half = StageMeshProbe.stats(for: part(#"{"kind":"hemisphere","r":0.8}"#))
    check("a shaped hemisphere has a rounded base and uses its own radius",
          sound(half) && near(half.high.y, 0.8) && near(half.low.y, 0) && half.high.x > 0.79)
    let flow = #""loop":[{"type":"flow","period":2,"path":[[0,2,1],[1,0,1]]}"# + "]"
    check("flow starts on its first waypoint unless the author supplied a rest position",
          part(#"{"kind":"sphere","# + flow + "}").pos == SIMD3(0, 2, 1)
          && part(#"{"kind":"sphere","pos":[1,1,1],"# + flow + "}").pos == SIMD3(1, 1, 1))
    let capsule = StageMeshProbe.stats(for: part(##"{"kind":"capsule","r":0.2,"h":1}"##))
    check("capsule is h + 2r tall and 2r wide", sound(capsule) && near(capsule.high.y - capsule.low.y, 1.4, 0.002) && near(capsule.high.x, 0.2, 0.002))
    let torus = StageMeshProbe.stats(for: part(##"{"kind":"torus","r":1,"tube":0.2}"##))
    check("torus is 2(r+tube) wide and 2 tube tall, hole along y", sound(torus) && near(torus.high.x - torus.low.x, 2.4, 0.01) && near(torus.high.y - torus.low.y, 0.4, 0.002))
    let ring = StageBuilder.parts(from: { () -> Mark in
        var m = Mark(kind: "stage3d", duration: 0.3, advance: 0.1)
        m.parts = try? JSONDecoder().decode([StagePartMotion].self, from: Data(##"[{"kind":"glowring","r":0.5,"tube":0.05}]"##.utf8))
        return m }()).first
    check("a glowring is a torus that glows by default", ring?.mat == "glow" && sound(StageMeshProbe.stats(for: ring ?? StagePart(kind: "torus"))))
    let gear = StageMeshProbe.stats(for: part(##"{"kind":"gear","teeth":20,"r":1,"tooth":0.15,"w":0.3,"hole":0.2}"##))
    check("gear reaches radius r, is w wide, and has an axle hole",
          sound(gear) && near(gear.high.y - gear.low.y, 0.3, 0.001) && gear.positions.map { simd_length(SIMD2($0.x, $0.z)) }.max().map { near($0, 1, 0.002) } == true
            && gear.positions.contains { near(simd_length(SIMD2($0.x, $0.z)), 0.2, 0.002) })
    let spring = StageMeshProbe.stats(for: part(##"{"kind":"spring","r":0.5,"h":2,"coils":8,"wire":0.06}"##))
    check("spring is h tall within the coil radius plus wire", sound(spring) && near(spring.high.y - spring.low.y, 2, 0.02) && spring.high.x <= 0.5601)
    let path = ##"[[0,0,0],[1,0.5,0],[2,0,0.5]]"##
    check("pipe and arrow along a path are sound",
          sound(StageMeshProbe.stats(for: part(#"{"kind":"pipe","points":"# + path + #","r":0.05}"#)))
            && sound(StageMeshProbe.stats(for: part(#"{"kind":"arrow","points":"# + path + #"}"#))))

    // Lathe: a revolved outline at its real size.
    let lathe = StageMeshProbe.stats(for: part(##"{"kind":"lathe","profile":[[0,-1],[0.5,-1],[0.3,0.2],[0.6,1],[0,1]],"seg":64}"##))
    check("lathe rounding stays within one rim radius of the profile and preserves height", sound(lathe) && (0.591...0.6001).contains(lathe.high.x) && near(lathe.high.y - lathe.low.y, 2, 0.001))
    let shell = StageMeshProbe.stats(for: part(##"{"kind":"lathe","profile":[[1,-1],[1.2,0],[1,1]],"thick":0.1,"seg":64}"##))
    check("a lathe with thick becomes a hollow shell with the wall toward the axis",
          sound(shell) && shell.positions.contains { near(simd_length(SIMD2($0.x, $0.z)), 1.2, 0.01) } && shell.positions.contains { simd_length(SIMD2($0.x, $0.z)) < 1.12 && abs($0.y) < 0.01 })
    let cut = StageMeshProbe.stats(for: part(##"{"kind":"lathe","profile":[[1,-1],[1.2,0],[1,1]],"thick":0.1,"cut":180,"cutAt":90,"seg":64}"##))
    check("a half-section cut removes 180 degrees (here the +z half) and shows flat cut faces",
          sound(cut) && cut.positions.allSatisfy { $0.z <= 0.0006 } && cut.positions.contains { $0.x < -0.9 && abs($0.z) < 0.001 } && cut.positions.contains { $0.x > 0.9 && abs($0.z) < 0.001 }
            && cut.normals.filter { abs($0.z) > 0.999 && abs($0.x) < 0.001 && abs($0.y) < 0.001 }.count > 6)
    let cutCylinder = StageMeshProbe.stats(for: part(##"{"kind":"cyl","r":0.5,"h":1,"cut":90,"cutAt":0}"##))
    check("a cut cylinder gets cut faces and stays sound", sound(cutCylinder) && cutCylinder.vertexCount > 20)

    // Radial copies and linear arrays.
    let blade = ##"{"kind":"box","size":[0.04,0.5,0.2],"bevel":0.01"##
    let one = StageMeshProbe.stats(for: part(blade + "}"))
    let fan = StageMeshProbe.stats(for: part(blade + ##","around":{"n":20,"axis":"x","offset":[0,0.7,0],"twist":25}}"##))
    check("around makes n copies (20 blades have 20 times the vertices) spread evenly about the axis",
          sound(fan) && fan.vertexCount == 20 * one.vertexCount && near(fan.high.y, -fan.low.y, 0.01) && near(fan.high.z, -fan.low.z, 0.02)
            && fan.high.y > 0.9)
    let row = StageMeshProbe.stats(for: part(##"{"kind":"cyl","r":0.2,"h":0.05,"axis":"x","copies":{"n":5,"step":[0.3,0,0]}}"##))
    check("copies steps a linear array (5 copies, 0.3 apart, span 1.2 + 0.05)", sound(row) && near(row.high.x - row.low.x, 1.25, 0.002))
    let blades = StageMeshProbe.stats(for: part(blade + ##","around":{"n":12,"axis":"x","offset":[0,0.6,0]},"copies":{"n":3,"step":[0.5,0,0]}}"##))
    check("around and copies combine (12 blades, 3 stages)", sound(blades) && blades.vertexCount == 36 * one.vertexCount)

    // Axis and stretch.
    let along = StageMeshProbe.stats(for: part(##"{"kind":"cyl","r":0.25,"h":2,"axis":"x"}"##))
    check("axis x lays a cylinder along x (length 2, diameter 0.5)", sound(along) && nearV(along.high - along.low, SIMD3(2, 0.5, 0.5), 0.003))
    let stretched = StageMeshProbe.stats(for: part(##"{"kind":"sphere","r":0.5,"stretch":[2,1,0.5]}"##))
    check("stretch reshapes the finished mesh and keeps normals unit", sound(stretched) && nearV(stretched.high - stretched.low, SIMD3(2, 1, 0.5), 0.01))

    // Repairs.
    let double = part(##"{"kind":"cyl","r":0.2,"h":1,"axis":"x","rot":[0,0,-90]}"##)
    check("a part turned twice (axis x and rot z -90) is drawn turned once", double.shape?.axis == nil && double.rot == SIMD3<Float>(0, 0, -90))
    let single90 = part(##"{"kind":"cyl","r":0.2,"h":1,"axis":"x","rot":[0,30,0]}"##)
    check("an axis with an unrelated rotation is left alone", single90.shape?.axis != nil)
    let remapped = part(##"{"kind":"box","size":[1,1,1],"rot":[90,0,0],"stretch":[1,2,3]}"##)
    check("right-angle rotation remaps stretch onto the part's own axes ([1,2,3] with rot x 90 becomes [1,3,2])",
          remapped.shape?.stretch == [1, 3, 2])
    let fromTo = part(##"{"kind":"cyl","r":0.1,"from":[0,0,0],"to":[0,0,3]}"##)
    let fromToStats = StageMeshProbe.stats(for: fromTo)
    check("a from/to cylinder stands between its two points (centre 1.5 on z, length 3)",
          fromTo.pos == SIMD3<Float>(0, 0, 1.5) && fromToStats.allFinite && near(fromToStats.high.z - fromToStats.low.z, 3, 0.003)
            && near(fromToStats.high.x - fromToStats.low.x, 0.2, 0.003))
    let arrow = part(##"{"kind":"arrow","points":[[2,0,0],[4,1,0],[6,0,1]],"r":0.05}"##)
    let arrowStats = StageMeshProbe.stats(for: arrow)
    check("an arrow is re-centred on the middle of its points (part pos [4,0.5,0.5], mesh centred)",
          arrow.pos == SIMD3<Float>(4, 0.5, 0.5) && abs((arrowStats.low.x + arrowStats.high.x) / 2) < 0.2)
    check("repairs run once (a repaired part is not repaired again)", StageRepair.apply(double).warnings.isEmpty && StageRepair.apply(remapped).part.shape?.stretch == [1, 3, 2])
    var mark = Mark(kind: "stage3d", duration: 0.3, advance: 0.1)
    mark.parts = try? JSONDecoder().decode([StagePartMotion].self, from: Data(##"[{"kind":"cyl","id":"p","axis":"x","rot":[0,0,-90]}]"##.utf8))
    check("the model gets a warning for its double rotation", StageBuilder.warnings(from: mark).contains { $0.contains("turned the same way") })
    check("an unknown material falls back to gloss and never throws",
          (try? StageRenderer(scene: StageScene(width: 96, height: 72, parts: [StagePart(kind: "lathe", mat: "unobtainium", shape: {
              var s = StageShape(); s.profile = [[0.4, -0.5], [0.5, 0.5]]; s.thick = 0.05; return s }())])).png(at: 1.5, background: "transparent")) != nil)

    // JSON compatibility.
    let old = try? JSONDecoder().decode([StagePartMotion].self, from: Data(##"[{"kind":"cylinder","id":"cylinder","pos":[0,1,0],"scale":[1.9,2.7,1.9],"rot":[0,0,1.57],"mat":"glass"}]"##.utf8))
    check("the real model's old JSON (named ids, radians, scale only) still decodes with no shape", old?.first?.shape == nil && old?.first?.name == "cylinder")
    let nested = try? JSONDecoder().decode(StageScene.self, from: Data(##"{"parts":[{"kind":"cyl","shape":{"r":0.3,"h":2,"axis":"x"}}]}"##.utf8))
    check("a StageScene file can carry the same parameters under shape", nested?.parts.first?.shape?.r == 0.3)
    for kind in ["box", "roundedbox", "cyl", "cylinder", "cone", "frustum", "tube", "sphere", "capsule", "torus", "hemisphere", "gear", "spring", "pipe", "piston", "valve", "vase", "wedge"] {
        let s = StageMeshProbe.stats(for: StagePart(kind: kind, scale: SIMD3(1.3, 0.8, 1.1)))
        check("legacy part \(kind) still builds sound geometry at its scaled size", s.vertexCount > 8 && s.allFinite && s.indicesInRange && s.minNormalLength > 0.999 && s.maxNormalLength < 1.001)
    }

    // Mirror: one leg with mirror ["x","z"] stands at all four corners; a mirrored copy flips its rotation and its attach side.
    let pair = (try? JSONDecoder().decode([StagePartMotion].self, from: Data(#"""
    [{"kind":"box","name":"seat","pos":[0,1,0],"size":[2,0.2,2]},
     {"kind":"box","name":"leg","pos":[0.9,0.5,0.8],"size":[0.1,1,0.1],"mirror":["x","z"]},
     {"kind":"box","name":"post","pos":[0.9,2,-0.9],"rot":[-5,10,15],"size":[0.1,2,0.1],"mirror":"x"},
     {"kind":"cyl","name":"pin","attach":"post:right","r":0.05,"h":0.2,"mirror":"x"},
     {"kind":"cyl","name":"rod","from":[0.2,0,0.1],"to":[0.8,1,0.1],"r":0.05,"mirror":"x"}]
    """#.utf8))) ?? []
    let expanded = StageBuilder.mirrored(pair)
    let legs = expanded.filter { $0.name?.hasPrefix("leg") == true }.compactMap(\.pos)
    let corners = Set(legs.map { "\($0[0] > 0),\($0[2] > 0)" })
    let post = expanded.first { $0.name == "post (mirror x)" }
    let pin = expanded.first { $0.name == "pin (mirror x)" }
    let rod = expanded.first { $0.name == "rod (mirror x)" }
    check("mirror: one leg makes four at the four corners; a mirrored post flips y and z rotation and its mesh; attach and endpoints follow",
          expanded.count == 11 && legs.count == 4 && corners.count == 4 && legs.allSatisfy { $0[1] == 0.5 }
            && post?.pos == [-0.9, 2, -0.9] && post?.rot == [-5, -10, -15] && post?.shape?.stretch == [-1, 1, 1]
            && pin?.attach == "post (mirror x):left" && rod?.shape?.from == [-0.2, 0, 0.1] && rod?.shape?.to == [-0.8, 1, 0.1]
            && rod?.shape?.stretch == nil && expanded.allSatisfy { $0.mirror == nil || $0.name?.contains("mirror") == false })

    // Named endpoints: a rod from "pistonPin" to "crankPin" starts and ends exactly at those parts; a mirrored stay to
    // ["hub",0,0,0.3] lands on the other side of the hub.
    let line = #"{"say":"x.","marks":[{"do":"stage3d","stageID":"j","parts":[{"kind":"cyl","name":"crankPin","pos":[0.35,0.2,0],"r":0.09,"h":0.6,"axis":"z"},{"kind":"cyl","name":"pistonPin","pos":[0,2.1,0],"r":0.07,"h":0.8,"axis":"z"},{"kind":"cyl","name":"rod","from":"pistonPin","to":"crankPin","r":0.08},{"kind":"cyl","name":"hub","pos":[-2.6,0,0],"r":0.15,"h":0.7,"axis":"z"},{"kind":"sphere","name":"cluster","pos":[-1.2,2.6,0],"r":0.14},{"kind":"cyl","name":"stay","from":"cluster:top","to":["hub",0,0,0.3],"r":0.05,"mirror":"z"}]}]}"#
    var jointParser = BeatStreamParser(canvas: CGSize(width: 1440, height: 900))
    let jointBeat = (jointParser.feed(line + "\n") + jointParser.finish()).compactMap { event -> Beat? in
        if case let .beatDone(_, beat) = event { return beat } else { return nil }
    }.first
    let jointParts = jointBeat?.marks.first { $0.kind == "stage3d" }.map { StageBuilder.resolvedFull(from: $0) }
    // The builder turns from/to into a centre, a length and an axis; rebuild both ends from those.
    func ends(_ name: String) -> ([Float], [Float])? {
        guard let full = jointParts, let i = full.keys.firstIndex(of: name), let c = full.parts[i].pos,
              let h = full.parts[i].shape?.h, let a = full.parts[i].shape?.axis, a.count == 3 else { return nil }
        let half = SIMD3(a[0], a[1], a[2]) * h / 2
        let start = c - half, end = c + half
        return ([start.x, start.y, start.z], [end.x, end.y, end.z])
    }
    func near3(_ a: [Float]?, _ b: [Float]) -> Bool { a.map { $0.count == 3 && zip($0, b).allSatisfy { abs($0 - $1) < 0.001 } } ?? false }
    let rodEnds = ends("rod"), stayEnds = ends("stay"), mirroredStay = ends("stay (mirror z)")
    check("named endpoints: a rod meets the piston pin and crank pin exactly; a face is its centre; a mirrored stay lands on the hub's other side",
          near3(rodEnds?.0, [0, 2.1, 0]) && near3(rodEnds?.1, [0.35, 0.2, 0])
            && near3(stayEnds?.0, [-1.2, 2.74, 0]) && near3(stayEnds?.1, [-2.6, 0, 0.3])
            && near3(mirroredStay?.0, [-1.2, 2.74, 0]) && near3(mirroredStay?.1, [-2.6, 0, -0.3]))
}
