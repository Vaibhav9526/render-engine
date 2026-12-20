import Foundation
import OREScene
import simd

func geometrySelfTests() -> [(String, Bool)] {
    func closed(_ mesh: MeshData) -> Bool {
        !mesh.indices.isEmpty && mesh.vertexCount < StageGenerators.maxVertices && MeshValidation.check(mesh).isClosed
    }
    func almost(_ a: Float, _ b: Float) -> Bool { abs(a - b) < 0.0001 }
    func faceCount(_ mesh: MeshData, normal: SIMD3<Float>, distance: Float) -> Int {
        stride(from: 0, to: mesh.indices.count, by: 3).filter { i in
            mesh.indices[i..<(i + 3)].allSatisfy {
                simd_distance(mesh.normal(Int($0)), normal) < 0.0001
                    && almost(simd_dot(mesh.position(Int($0)), normal), distance)
            }
        }.count
    }

    var heart = StageShape()
    heart.balls = [[-0.44, 0.37, 0, 0.57], [0.44, 0.37, 0, 0.57], [0, -0.22, 0, 0.53]]
    heart.sticks = [[-0.40, 0.27, 0, 0, -0.94, 0, 0.39, 0.10], [0.40, 0.27, 0, 0, -0.94, 0, 0.39, 0.10]]
    heart.blend = 0.25
    heart.detail = 8
    let (heartMesh, heartWarnings) = GeometryBlob.build(heart)
    let groups = MeshValidation.topology(heartMesh)
    let heartVolume = stride(from: 0, to: heartMesh.indices.count, by: 3).reduce(Float.zero) { sum, i in
        let a = heartMesh.position(Int(heartMesh.indices[i]))
        let b = heartMesh.position(Int(heartMesh.indices[i + 1]))
        let c = heartMesh.position(Int(heartMesh.indices[i + 2]))
        return sum + simd_dot(a, simd_cross(b, c)) / 6
    }
    var checks = [
        ("geometry: three-ball two-stick heart is closed and finite", heartWarnings.isEmpty && closed(heartMesh)
         && heartMesh.bounds.low.y < -0.95 && groups.positions.count == heartMesh.vertexCount && heartVolume > 0
         && (0..<heartMesh.vertexCount).allSatisfy { almost(simd_length(heartMesh.normal($0)), 1) }),
        ("geometry: surface nets stay below 120k vertices", heartMesh.vertexCount > 100 && heartMesh.vertexCount < 120_000)
    ]

    var empty = heart
    empty.balls = []
    empty.sticks = []
    let (fallback, fallbackWarnings) = GeometryBlob.build(empty)
    checks.append(("geometry: zero primitives warn and return a small sphere", !fallbackWarnings.isEmpty && closed(fallback)
                   && almost(fallback.bounds.high.y, 0.15) && almost(fallback.bounds.low.y, -0.15)))

    // The original decoded shapes from held-out turns 05 (octopus) and 11 (molar).
    func decodeParts(_ json: String) -> [StageShape] {
        (try? JSONDecoder().decode([StageShape].self, from: Data(json.utf8))) ?? []
    }
    let octopus = decodeParts(#"""
    [
    {"kind":"blob","name":"armPair1","pos":[0,1.0,0],"sticks":[[0,0,0,1.6,-0.6,0.6,0.32,0.1],[1.6,-0.6,0.6,2.6,-1.4,1.2,0.1,0.04],[0,0,0,-1.6,-0.6,0.6,0.32,0.1],[-1.6,-0.6,0.6,-2.6,-1.4,1.2,0.1,0.04]],"blend":0.3,"mat":"paint:tan","step":1},
    {"kind":"blob","name":"armPair2","pos":[0,1.0,0],"sticks":[[0,0,0,2.2,-0.3,-0.4,0.3,0.09],[2.2,-0.3,-0.4,3.2,-0.9,-0.9,0.09,0.03],[0,0,0,-2.2,-0.3,-0.4,0.3,0.09],[-2.2,-0.3,-0.4,-3.2,-0.9,-0.9,0.09,0.03]],"blend":0.3,"mat":"paint:tan","step":1},
    {"kind":"blob","name":"armPair3","pos":[0,1.0,0],"sticks":[[0,0,0,1.0,-0.8,-1.4,0.3,0.09],[1.0,-0.8,-1.4,1.6,-1.6,-2.2,0.09,0.03],[0,0,0,-1.0,-0.8,-1.4,0.3,0.09],[-1.0,-0.8,-1.4,-1.6,-1.6,-2.2,0.09,0.03]],"blend":0.3,"mat":"paint:tan","step":1},
    {"kind":"blob","name":"armPair4","pos":[0,1.0,0],"sticks":[[0,0,0,0.5,-0.9,1.2,0.28,0.08],[0.5,-0.9,1.2,0.8,-1.5,2.0,0.08,0.03],[0,0,0,-0.5,-0.9,1.2,0.28,0.08],[-0.5,-0.9,1.2,-0.8,-1.5,2.0,0.08,0.03]],"blend":0.3,"mat":"paint:tan","step":1}
    ]
    """#)
    checks.append(("geometry: all four live octopus arm pairs mesh from tapered sticks alone",
                   octopus.count == 4 && octopus.allSatisfy { shape in
        let (mesh, warnings) = GeometryBlob.build(shape)
        guard warnings.isEmpty, closed(mesh), let sticks = shape.sticks, sticks.count == 4 else { return false }
        return [sticks[1], sticks[3]].allSatisfy { stick in
            let tip = SIMD3(stick[3], stick[4], stick[5])
            return (0..<mesh.vertexCount).contains { simd_distance(mesh.position($0), tip) < 0.6 }
        }
    }))
    let molar = decodeParts(#"""
    [
    {"kind":"blob","name":"crownDentin","step":0,"balls":[[0,3.4,0,2.6],[0,4.6,0,2.4],[1.6,4.4,0,1.5],[-1.6,4.4,0,1.5],[0,4.4,1.6,1.5],[0,4.4,-1.6,1.5]],"blend":0.4,"mat":"ceramic","clip":[0,0,1,0]},
    {"kind":"blob","name":"rootDentin","step":0,"balls":[[0,1.6,0,1.9],[0,0.2,0,1.6]],"sticks":[[0,1.8,0,1.3,-3.6,0.9,1.5,0.5],[0,1.8,0,-1.3,-3.6,0.9,1.5,0.5],[0,1.8,0,0,-3.8,-1.2,1.5,0.5]],"blend":0.35,"mat":"ceramic","clip":[0,0,1,0]},
    {"kind":"blob","name":"enamelCap","step":1,"balls":[[0,4.6,0,2.5],[1.7,4.5,0,1.6],[-1.7,4.5,0,1.6],[0,4.5,1.7,1.6],[0,4.5,-1.7,1.6]],"blend":0.35,"mat":"glass","clip":[0,0,1,0]},
    {"kind":"blob","name":"pulpChamber","step":2,"balls":[[0,3.6,0,1.1],[0,4.4,0,0.9]],"sticks":[[0,4.2,0,1.1,4.9,0,0.5,0.3],[0,4.2,0,-1.1,4.9,0,0.5,0.3],[0,4.2,0,0,4.9,1.1,0.5,0.3],[0,4.2,0,0,4.9,-1.1,0.5,0.3]],"blend":0.3,"mat":"paint:red","clip":[0,0,1,0]}
    ]
    """#)
    checks.append(("geometry: all four live molar blobs seal at the requested plane",
                   molar.count == 4 && molar.allSatisfy { shape in
        guard let plane = shape.clip.flatMap(GeometryClip.Plane.init) else { return false }
        let (base, baseWarnings) = GeometryBlob.build(shape)
        let (cut, cutWarnings) = GeometryClip.apply(base, plane)
        return baseWarnings.isEmpty && closed(base) && cutWarnings.isEmpty && closed(cut)
            && almost(cut.bounds.high.z, 0) && faceCount(cut, normal: SIMD3(0, 0, 1), distance: 0) > 0
    }))

    let repeated = decodeParts(#"""
    [
      {"size":[0.2,0.2,0.2],"around":{"n":8,"offset":[0,0,1]},"stretch":[1,1,0.5]},
      {"r":1.1,"h":0.2,"stretch":[1,1,0.5]},
      {"size":[0.2,0.2,0.2],"copies":{"n":3,"step":[0,0,0.6]},"stretch":[1,1,0.5]}
    ]
    """#)
    let ring = StageGenerators.shaped("box", repeated.first ?? StageShape())
    let tubeBounds = StageGenerators.shaped("tube", repeated.dropFirst().first ?? StageShape()).bounds
    let ringExtent = ring.bounds.high - ring.bounds.low
    checks.append(("geometry: stretch turns an eight-box ring into an oval matching a stretched tube",
                   repeated.count == 3 && closed(ring)
                   && ring.vertexCount == 8 * StageGenerators.box(SIMD3(repeating: 0.2), radius: 0.04 * 0.2).vertexCount
                   && almost(ringExtent.z, ringExtent.x * 0.5)
                   && simd_distance(ring.bounds.low, tubeBounds.low) < 0.0001
                   && simd_distance(ring.bounds.high, tubeBounds.high) < 0.0001))
    let row = StageGenerators.shaped("box", repeated.last ?? StageShape())
    checks.append(("geometry: stretch scales spacing between linear copies",
                   repeated.count == 3 && closed(row) && almost(row.bounds.high.z - row.bounds.low.z, 0.7)))

    var cylinder = StageShape()
    cylinder.r = 0.65
    cylinder.h = 1.6
    cylinder.clip = [0, 2, 0, 0]
    let cylinderMesh = StageGenerators.shaped("cylinder", cylinder)
    checks.append(("geometry: cylinder middle clip seals a flat face", closed(cylinderMesh)
                   && almost(cylinderMesh.bounds.high.y, 0) && faceCount(cylinderMesh, normal: SIMD3(0, 1, 0), distance: 0) > 0))

    // Exact arenaFloor from the live Colosseum dump, v1/01.jsonl.
    let arenaFloor = decodeParts(#"""
    [{"kind":"cyl","name":"arenaFloor","pos":[0,0.12,0],"r":2.3,"h":0.06,"clip":[0,0,1,0],"stretch":[1.205,1,1],"mat":"wood","step":5}]
    """#)
    if let floor = arenaFloor.first {
        var uncut = floor
        uncut.clip = nil
        uncut.stretch = nil
        let base = StageGenerators.shaped("cyl", uncut)
        let cut = StageGenerators.shaped("cyl", floor)
        checks.append(("geometry: live Colosseum arena floor clips and seals across the diameter",
                       closed(base) && closed(cut) && almost(cut.bounds.high.z, 0)
                       && almost(cut.bounds.low.z, -2.3) && almost(cut.bounds.high.x, 2.3 * 1.205)
                       && faceCount(cut, normal: SIMD3(0, 0, 1), distance: 0) > 0))
    } else {
        checks.append(("geometry: decode live Colosseum arenaFloor fixture", false))
    }

    var lathe = StageShape()
    lathe.profile = [[0.7, -0.8], [0.55, -0.25], [0.74, 0.4], [0.6, 0.8]]
    lathe.clip = [0, 1, 0, 0]
    let openCut = StageGenerators.shaped("lathe", lathe)
    let openReport = MeshValidation.check(openCut)
    checks.append(("geometry: open lathe clips without a section face", !openCut.indices.isEmpty && !openReport.hasInvalidFaces
                   && openReport.openEdges > 0 && almost(openCut.bounds.high.y, 0)
                   && faceCount(openCut, normal: SIMD3(0, 1, 0), distance: 0) == 0))

    var sphere = StageShape()
    sphere.r = 1
    let sphereMesh = StageGenerators.shaped("sphere", sphere)
    sphere.thick = 0.2
    let shell = StageGenerators.shaped("sphere", sphere)
    checks.append(("geometry: sphere thickness adds a consistently wound inner wall", closed(shell)
                   && shell.vertexCount == sphereMesh.vertexCount * 2
                   && (sphereMesh.vertexCount..<shell.vertexCount).allSatisfy {
                       almost(simd_length(shell.position($0)), 0.8) && simd_dot(shell.position($0), shell.normal($0)) < -0.79
                   }))

    sphere.clip = [0, 1, 0, 0]
    let rim = StageGenerators.shaped("sphere", sphere)
    let planar = (0..<rim.vertexCount).filter { rim.normal($0) == SIMD3(0, 1, 0) && almost(rim.position($0).y, 0) }
    checks.append(("geometry: clipped sphere shell seals the rim around its cavity", closed(rim) && almost(rim.bounds.high.y, 0)
                   && planar.contains { almost(simd_length(rim.position($0)), 0.8) }
                   && planar.contains { almost(simd_length(rim.position($0)), 1) }
                   && planar.allSatisfy { simd_length(rim.position($0)) > 0.79 }))

    lathe.thick = 0.1
    let latheShell = StageGenerators.shaped("lathe", lathe)
    checks.append(("geometry: clipping a thick open lathe seals both rims", closed(latheShell)
                   && almost(latheShell.bounds.high.y, 0)))

    var tube = cylinder
    tube.inner = 0.38
    let tubeCut = StageGenerators.shaped("tube", tube)
    let section = (0..<tubeCut.vertexCount).filter { tubeCut.normal($0) == SIMD3(0, 1, 0) && almost(tubeCut.position($0).y, 0) }
    checks.append(("geometry: planar tube section retains the through-hole", closed(tubeCut) && almost(tubeCut.bounds.high.y, 0)
                   && !section.isEmpty && section.allSatisfy { simd_length(tubeCut.position($0)) > 0.36 }))

    let (solid, warnings) = GeometryShell.apply(sphereMesh, clipped: sphereMesh, plane: nil, thickness: 1.2)
    checks.append(("geometry: thickness above half the extent warns and keeps a solid", warnings.contains { $0.contains("half") }
                   && solid.vertices == sphereMesh.vertices && solid.indices == sphereMesh.indices))

    var arch = StageShape()
    arch.points = [[-1, -1], [-1, 1], [1, 1], [1, -1], [0.55, -1], [0.55, 0.2], [0, 0.55], [-0.55, 0.2], [-0.55, -1]]
    arch.d = 0.5
    let extrude = StageGenerators.shaped("extrude", arch)
    checks.append(("geometry: concave extrude stays closed", closed(extrude) && almost(extrude.bounds.high.z, 0.25)))

    arch.clip = [0, 1, 0, -0.4]
    let separated = StageGenerators.shaped("extrude", arch)
    let caps = (0..<separated.vertexCount).filter { separated.normal($0) == SIMD3(0, 1, 0)
        && almost(separated.position($0).y, -0.4) }
    checks.append(("geometry: concave clip seals separate islands without bridging the arch",
                   closed(separated) && almost(separated.bounds.high.y, -0.4) && !caps.isEmpty
                   && caps.allSatisfy { abs(separated.position($0).x) >= 0.5499 }))

    let twisted = try? JSONDecoder().decode(StageShape.self, from: Data("""
    {"rings":[[-1,0.5,0.2],[0,0.8,0.3,0.2,0,30],[1,0.4,0.1,0.3,0,60]],"copies":{"n":3,"step":[2,0,0]}}
    """.utf8))
    let halfTurn = try? JSONDecoder().decode(StageShape.self, from: Data("""
    {"rings":[[0,1,0.2],[2,1,0.2,0,0,180]]}
    """.utf8))
    let rings = halfTurn?.loftSections ?? []
    checks.append(("geometry: a half-turn preserves its width midway", rings.count > 2
                   && almost(abs(rings[rings.count / 2][0].z), 1)))
    let leaf = try? JSONDecoder().decode(StageShape.self, from: Data("""
    {"rings":[[-1.5,0.06,0.025],[-1.18,0.67,0.12],[-0.45,1.02,0.17],[0.48,0.76,0.13],[1.55,0.012,0.008]],"cutFacing":true,"thick":0.012}
    """.utf8))
    let leafWall = StageGenerators.shaped("loft", leaf ?? StageShape())
    checks.append(("geometry: thin leaf retains its closed inner wall up to the tip",
                   closed(leafWall) && leafWall.vertexCount > 2 * 60 * 64))
    let ribbed = try? JSONDecoder().decode(StageShape.self, from: Data("""
    {"rings":[[0,1,1],[2,0.5,0.4]],"flutes":24,"relief":0.08}
    """.utf8))
    let ribMesh = StageGenerators.shaped("loft", ribbed ?? StageShape())
    checks.append(("geometry: surface ribs follow a taper and remain sealed", closed(ribMesh) && almost(ribMesh.bounds.high.x, 1.08)))
    let loftCopies = StageGenerators.shaped("loft", twisted ?? StageShape())
    checks.append(("geometry: twisted asymmetric sections form three complete closed copies",
                   loftCopies.batches == 3 && closed(loftCopies) && loftCopies.bounds.high.x > 4.4))
    var loft = StageShape()
    let bottom: [[Float]] = [[-1, -1, -1], [1, -1, -1], [1, -1, 1], [-1, -1, 1]]
    loft.sections = [bottom, bottom.map { [$0[0] / 2, 1, $0[2] / 2] }]
    let loftMesh = StageGenerators.shaped("loft", loft)
    checks.append(("geometry: equal-size loft sections remain a closed part", closed(loftMesh)
                   && almost(loftMesh.bounds.high.y, 1) && almost(loftMesh.bounds.low.y, -1)))

    for kind in ["ovoid", "blade", "cushion", "sweep"] {
        var form = StageShape()
        form.size = [1.2, 2, kind == "blade" ? 0.3 : 1]
        form.bend = 0.14
        form.points = [[-0.7, -1, 0], [0.4, 0, 0], [0.1, 1, 0]]
        form.r = 0.18
        form.top = 0.12
        let whole = StageGenerators.shaped(kind, form)
        form.cut = 180
        form.thick = 0.02
        let section = StageGenerators.shaped(kind, form)
        form.cut = nil
        form.clip = [0, 0, 1, 0]
        let clipped = StageGenerators.shaped(kind, form)
        checks.append(("geometry: \(kind) has smooth normals, closed ends and a hollow cut with both plane formats",
                       closed(whole) && closed(section) && closed(clipped)
                       && almost(section.bounds.high.z, 0) && almost(clipped.bounds.high.z, 0)
                       && whole.bounds.low.y <= -0.99 && whole.bounds.high.y >= 0.99
                       && (0..<whole.vertexCount).allSatisfy { almost(simd_length(whole.normal($0)), 1) }
                       && (0..<section.vertexCount).contains { section.position($0).z < -0.05 && section.normal($0).z > 0.8 }))
    }

    let chest = decodeParts(#"""
    [{"rings":[[-1.6,1.22,0.68],[-1.3,1.48,0.82],[-0.4,1.65,0.94],[0.6,1.58,0.86],[1.12,1.34,0.7],[1.42,0.76,0.5],[1.56,0.45,0.39]],
      "cut":180,"cutAt":90,"thick":0.045}]
    """#).first ?? StageShape()
    let openChest = StageGenerators.shaped("loft", chest)
    checks.append(("geometry: a tapered loft keeps a sealed rear wall and an open front even at a tight shoulder",
                   closed(openChest) && almost(openChest.bounds.high.z, 0)
                   && (0..<openChest.vertexCount).contains { openChest.position($0).z < -0.8 && openChest.normal($0).z > 0.9 }))
    let gear = StageGenerators.gear(teeth: 16, r: 1, tooth: nil, width: 0.2, hole: 0.25)
    checks.append(("geometry: rounded tooth rims and axle hole form a closed gear within budget",
                   closed(gear) && gear.vertexCount <= 3072 && closed(MeshFactory.wedge())))

    var oblique = StageShape()
    oblique.size = [2, 2, 2]
    oblique.clip = [2, -1, 1, 0.3]
    let obliqueBox = StageGenerators.shaped("box", oblique)
    let plane = GeometryClip.Plane(oblique.clip ?? [])
    checks.append(("geometry: oblique clip respects the unnormalized plane", closed(obliqueBox) && plane.map { plane in
        faceCount(obliqueBox, normal: plane.normal, distance: plane.distance) > 0
            && (0..<obliqueBox.vertexCount).allSatisfy { simd_dot(obliqueBox.position($0), plane.normal) <= plane.distance + 0.0001 }
    } == true))

    var invalid = StageShape()
    invalid.balls = [[.nan, 0, 0, 1]]
    invalid.sticks = [[0]]
    let (bad, badWarnings) = GeometryBlob.build(invalid)
    let decoded = try? JSONDecoder().decode(StageShape.self, from: Data(#"{"balls":[["NaN",0,0,1]],"clip":[0,0,0,1],"thick":"NaN","detail":1e35}"#.utf8))
    checks.append(("geometry: NaN and missing inputs warn with finite fallbacks",
                   closed(bad) && !badWarnings.isEmpty
                   && !GeometryBlob.build(StageShape()).1.isEmpty
                   && GeometryClip.Plane([.nan, 0, 0, 0]) == nil
                   && GeometryClip.Plane([0, 0, 0, 1]) == nil
                   && closed(StageGenerators.shaped("blob", decoded ?? StageShape()))
                   && closed(StageGenerators.shaped("loft", StageShape()))))

    var malformed = MeshData()
    let n = SIMD3<Float>(0, 0, 1)
    for p in [SIMD3<Float>(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, -1, 0), SIMD3(.nan, 0, 0)] {
        _ = malformed.add(p, n)
    }
    malformed.indices = [0, 1, 2, 0, 1, 3, 0, 0, 1, 0, 1, 10]
    let report = MeshValidation.check(malformed)
    checks.append(("geometry: validator reports non-finite, degenerate, open, winding and index faults",
                   report.nonFiniteValues == 1 && report.degenerateTriangles == 1 && report.openEdges == 4
                   && report.inconsistentWinding == 1 && report.invalidIndices == 1))

    checks.append(("geometry: soft finishes are matte", ["flesh", "skin", "fabric", "foam", "rubber"].allSatisfy {
        guard let material = try? StageMaterial(part: StagePart(kind: "sphere", mat: $0)) else { return false }
        return material.surface.x >= 0.8 && material.surface.y == 0 && material.surface.z == 0
    }))
    // Crank-slider: crank radius 0.42, rod 1.48, piston pin starting at its rest height 1.9 above the crank centre. For every crank
    // angle the solved pin height is the textbook r cos(t) + sqrt(L^2 - r^2 sin^2(t)), and the rod is its own length again.
    let crankOK = stride(from: Float(0), to: 2 * .pi, by: .pi / 2).allSatisfy { t in
        let pin = SIMD3<Float>(0.42 * sin(t), 0.42 * cos(t), 0)
        let start = SIMD3<Float>(0, 1.9, 0)
        let shift = StudioStage.sliderShift(here: start, there: pin, axis: SIMD3(0, 1, 0), length: 1.48)
        let solved = start + SIMD3(0, shift, 0)
        let textbook = 0.42 * cos(t) + (1.48 * 1.48 - 0.42 * 0.42 * sin(t) * sin(t)).squareRoot()
        return abs(simd_distance(solved, pin) - 1.48) < 1e-4 && abs(solved.y - textbook) < 1e-4
    }
    checks.append(("linkage: a piston on a crank keeps its rod's length and sits at the crank-slider height at every angle", crankOK))

    // Gears: a 24-tooth driver turning a 12-tooth gear beside it. The driven gear turns the other way at twice the speed, and each
    // time a driver tooth crosses the line between the centres the driven gear has a gap there (its nearest tooth is half a step off).
    let z = SIMD3<Float>(0, 0, 1)
    let big = StudioWheel(teeth: 24, radius: 1, tooth0: SIMD3(1, 0, 0), axis: z)
    let small = StudioWheel(teeth: 12, radius: 0.5, tooth0: SIMD3(0, 1, 0), axis: z)
    let drivenCentre = SIMD3<Float>(1.4, 0, 0)
    func smallTurn(_ a: Float) -> Float {
        StudioStage.drivenAngle(driver: big, driverNow: simd_quatf(angle: a, axis: z).act(big.tooth0), driverCentre: .zero,
                                driven: small, drivenCentre: drivenCentre, axis: z, belt: false)
    }
    let stepBig = 2 * Float.pi / 24, stepSmall = 2 * Float.pi / 12
    func wrap(_ x: Float) -> Float { atan2(sin(x), cos(x)) }
    let ratioOK = stride(from: Float(0), to: 2 * .pi, by: 0.37).allSatisfy { a in
        abs(wrap(smallTurn(a + 0.01) - smallTurn(a)) + 0.02) < 1e-3
    }
    // Driver tooth k on the contact line (+x): its tooth 0 at -k*step. The driven gear's teeth then sit half a step off -x.
    let gapOK = (0..<24).allSatisfy { k in
        let turned = simd_quatf(angle: smallTurn(-Float(k) * stepBig), axis: z).act(small.tooth0)
        let off = StudioStage.angle(from: SIMD3(-1, 0, 0), to: turned, about: z)
        let fromTooth = abs(wrap(off - stepSmall * (off / stepSmall).rounded(.down)) - stepSmall / 2)
        return fromTooth < 1e-3
    }
    let belted = StudioStage.drivenAngle(driver: big, driverNow: simd_quatf(angle: 0.3, axis: z).act(big.tooth0), driverCentre: .zero,
                                         driven: StudioWheel(teeth: 0, radius: 0.5, tooth0: SIMD3(1, 0, 0), axis: z),
                                         drivenCentre: SIMD3(3, 0, 0), axis: z, belt: true)
    checks.append(("gears: a meshed gear turns the other way by the tooth ratio with a gap on every driver tooth; a belt keeps the direction",
                   ratioOK && gapOK && abs(belted - 0.6) < 1e-4))
    return checks
}
