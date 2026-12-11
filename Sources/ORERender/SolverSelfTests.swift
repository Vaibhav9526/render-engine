import OREScene
import simd

func solverSelfTests() -> [(String, Bool)] {
    func solve(_ lines: [String]) -> (parts: [StagePartMotion], warnings: [String]) {
        let parsed = lines.map(CompactPart.parse)
        let solved = StageSolver.solve(parsed.compactMap(\.part))
        return (solved.parts, parsed.compactMap(\.problem) + solved.warnings)
    }

    func meshes(_ motions: [StagePartMotion]) -> [(low: SIMD3<Float>, high: SIMD3<Float>)] {
        motions.map { motion in
            let position = motion.pos ?? [0, 0, 0]
            let part = StagePart(kind: motion.kind, shape: motion.shape)
            let local = StageGenerators.build(part).mesh.bounds
            let pos = SIMD3(Float(position[0]), Float(position[1]), Float(position[2]))
            return (local.low + pos, local.high + pos)
        }
    }

    func near(_ a: Float, _ b: Float) -> Bool { abs(a - b) < 0.001 }

    let six = solve([
        "box base size=4,1,4 at=1,1,0",
        "cyl top r=1 h=1 on=base offset=0.25,0",
        "box underside size=1,2,2 under=base",
        "box inside size=1,0.2,1 inside=base offset=1,0",
        "box side size=1,1,1 attach=base:right offset=1,0.25",
        "tube collar r=1 inner=0.8 h=0.3 around=top"
    ])
    // Boxes and the collar use symmetric profiles, so measured mesh bounds have no proxy error.
    let b = meshes(six.parts)
    let contact = b.count == 6 && near(b[0].high.y, b[1].low.y)
        && near(b[0].low.y, b[2].high.y) && near(b[0].low.y, b[3].low.y) && near(b[0].high.x, b[3].high.x)
        && near(b[0].high.x, b[4].low.x) && near((b[4].low.z + b[4].high.z) / 2, 1)
        && near(six.parts[5].shape?.inner ?? 0, 1) && near((b[5].low.x + b[5].high.x) / 2, 2)

    let colosseum = solve([
        "cyl ground r=10 h=0.3 mat=stone",
        "arcade arcade r=9 h=2 n=80 storeys=3 thick=0.3 stretch=1,1,0.83 on=ground @1",
        "bowl seats r=8 inner=4 h=3 steps=6 thick=0.06 inside=arcade @2",
        "tube attic r=9.15 inner=8.85 h=0.8 stretch=1,1,0.83 on=arcade @3"
    ])
    let c = meshes(colosseum.parts)
    let colosseumOK = c.count == 6 && colosseum.parts.map(\.name) == ["ground", "arcade", "arcade_2", "arcade_3", "seats", "attic"]
        && (1...3).allSatisfy { i in
            let shape = colosseum.parts[i].shape
            return colosseum.parts[i].kind == "extrude" && shape?.around?.n == 80 && shape?.around?.offset == [0, 0, 9]
                && (shape?.points?.count ?? 0) >= 12 && shape?.stretch == [1, 1, 0.83] && near(c[i - 1].high.y, c[i].low.y)
        }
        && colosseum.parts[4].kind == "lathe" && colosseum.parts[4].shape?.profile?.count == 13
        && colosseum.parts[4].shape?.thick == 0.06 && near(c[1].low.y, c[4].low.y) && near(c[3].high.y, c[5].low.y)

    let armLines = (0..<8).map { i in
        let sides = ["front", "right", "back", "left"]
        let side = sides[i % 4]
        let offset = i < 4 ? 0.11 : -0.11
        let fractions = i % 2 == 0 ? "\(offset),0" : "0,\(offset)"
        return "limb arm\(i + 1) len=1.7 r=0.21 taper=0.25 n=5 attach=mantle:\(side) offset=\(fractions) @1"
    }
    let octopus = solve(["body mantle r=0.75 len=1.1 shape=egg mat=flesh"] + armLines)
    let octopusOK = octopus.parts.count == 9 && octopus.parts[0].shape?.balls?.count == 3
        && (1...8).allSatisfy { i in
            let arm = octopus.parts[i]
            return arm.name == "arm\(i)" && arm.kind == "blob" && arm.step == 1
                && arm.shape?.sticks?.count == 5 && arm.shape?.balls == nil
                && (arm.shape?.sticks?.first?[6] ?? 0) > (arm.shape?.sticks?.last?[7] ?? 1)
                && (arm.pos?.contains(where: { abs($0) > 0.75 }) ?? false)
        }

    let lamp = solve([
        "cyl base r=0.8 h=0.25 mat=metal at=0,0.125,0",
        "cyl arm r=0.08 h=1.4 on=base @1",
        "frustum shade r=0.45 top=0.2 h=0.4 attach=arm:top mat=paint:blue @2"
    ])
    let l = meshes(lamp.parts)
    let lampOK = l.count == 3 && near(l[0].high.y, l[1].low.y) && near(l[1].high.y, l[2].low.y)
        && lamp.parts.last?.mat == "paint:blue" && lamp.parts.last?.step == 2

    let tower = solve(["tower tower r=2 h=1 storeys=3 taper=0.5", "sphere crown r=0.2 on=tower"])
    let t = meshes(tower.parts)
    let towerOK = t.count == 4 && tower.parts.prefix(3).map { $0.shape?.r } == [2, 1, 0.5]
        && tower.parts.prefix(3).map { $0.shape?.top } == [1, 0.5, 0.25]
        && (1..<4).allSatisfy { near(t[$0 - 1].high.y, t[$0].low.y) }

    let motion = solve(["lathe turn profile=1,0;2,1 stretch=1,2,1 color=#aabbcc axis=x spin=-z:2 bob=0.3 @4"])
    let authored = motion.parts.first
    let motionOK = authored?.shape?.profile == [[1, 0], [2, 1]] && authored?.shape?.axis == [1, 0, 0]
        && authored?.color == "#aabbcc" && authored?.step == 4 && authored?.bob == 0.3
        && authored?.loop == [StagePartLoop(type: "spin", axis: [0, 0, -1], period: 2),
                              StagePartLoop(type: "bob", axis: [0, 1, 0], period: 2, amp: 0.3)]

    let bad = solve([
        "box early on=later",
        "box lost under=missing",
        "box later size=1,1,1",
        "box badFace attach=later:diagonal",
        "limb short len=-1 r=1e100 n=1000 spin=foo",
        "body unknown shape=potato",
        "sphere broken r=nan",
        "box twice on=early under=later"
    ])
    let badOK = bad.parts.count == 6 && ["early", "lost", "badFace"].allSatisfy { name in
        bad.parts.first(where: { $0.name == name })?.pos == [0, 0, 0]
    } && ["later", "missing", "attach", "must be positive", "out-of-range", "clamped", "invalid spin", "potato",
          "bad number", "more than one relation"].allSatisfy { fragment in
        bad.warnings.contains(where: { $0.contains(fragment) })
    }

    return [
        ("solver: six-part scene touches its targets", contact && six.warnings.isEmpty),
        ("solver: Colosseum arch rings stack, bowl sits inside, attic rests on full arcade", colosseumOK && colosseum.warnings.isEmpty),
        ("solver: octopus uses a ball body and eight tapered-stick limbs attached around it", octopusOK && octopus.warnings.isEmpty),
        ("solver: desk lamp arm and shade meet their targets", lampOK && lamp.warnings.isEmpty),
        ("solver: tower frustums taper and stack", towerOK && tower.warnings.isEmpty),
        ("solver: compact parameters, steps and spin/bob reach the renderer format", motionOK && motion.warnings.isEmpty),
        ("solver: malformed parameters and unresolved targets warn without moving or dropping usable parts", badOK)
    ]
}
