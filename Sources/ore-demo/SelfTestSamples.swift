import Foundation
import ORE

/// Checks every scene in Samples/library against the limits the prompt and renderer rely on.
/// Paths are relative to the current directory, so run from the package root.
func runSampleTests() -> Bool {
    let canvas = SIMD2<Float>(1440, 900)
    let width = Double(canvas.x), height = Double(canvas.y)
    let dir = URL(fileURLWithPath: "Samples/library", isDirectory: true)
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
        .filter { $0.hasSuffix(".json") }
        .sorted()
    var failures = 0
    func check(_ name: String, _ ok: Bool) {
        print(ok ? "PASS" : "FAIL", name)
        if !ok { failures += 1 }
    }
    check("Samples/library holds at least one scene", !names.isEmpty)

    func inside(_ x: Double, _ y: Double) -> Bool {
        x >= 0 && y >= 0 && x <= width && y <= height
    }

    for file in names {
        let url = dir.appendingPathComponent(file)
        let name = "library/\(file)"
        guard let scene = try? Scene.load(url) else {
            check("\(name) decodes with Scene.load", false)
            continue
        }
        check("\(name) decodes with Scene.load", true)
        check("\(name) declares a 1440 x 900 canvas", scene.canvas == [1440, 900])

        let raw = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let parsed = try? SceneValidator.parse(raw, canvas: canvas)
        let before = scene.beats.reduce(0) { $0 + $1.marks.count }
        let after = parsed?.beats.reduce(0) { $0 + $1.marks.count } ?? -1
        check("\(name) keeps all \(scene.beats.count) beats through SceneValidator",
              parsed?.beats.count == scene.beats.count)
        check("\(name) keeps all \(before) marks through SceneValidator", before == after)

        let longest = scene.beats.map { $0.words.count }.max() ?? 0
        check("\(name) every say is at most 30 words (longest \(longest))",
              scene.beats.allSatisfy { $0.words.count <= 30 })

        var problems: [String] = []
        for (b, beat) in scene.beats.enumerated() {
            for (m, mk) in beat.marks.enumerated() {
                let tag = "beat \(b) mark \(m) (\(mk.do))"
                if let at = mk.at {
                    if at.count < 2 || !inside(at[0], at[1]) { problems.append("\(tag) at \(at)") }
                    if at.count == 2 {
                        switch mk.do {
                        case "rect", "highlight":
                            if let w = mk.w, let h = mk.h, !inside(at[0] + w, at[1] + h) {
                                problems.append("\(tag) box runs off canvas")
                            }
                        case "circle", "ellipse":
                            let rx = mk.rx ?? mk.r ?? 0, ry = mk.ry ?? mk.r ?? 0
                            if !(inside(at[0] - rx, at[1] - ry) && inside(at[0] + rx, at[1] + ry)) {
                                problems.append("\(tag) ring runs off canvas")
                            }
                        default: break
                        }
                    }
                }
                for p in mk.pts ?? [] where p.count < 2 || !inside(p[0], p[1]) {
                    problems.append("\(tag) pts point \(p)")
                }
                if let r = mk.rect, r.count != 4 || r[0] < 0 || r[1] < 0 || r[0] + r[2] > width || r[1] + r[3] > height {
                    problems.append("\(tag) rect \(r)")
                }
            }
        }
        check("\(name) has no mark outside the canvas", problems.isEmpty)
        for p in problems.prefix(5) { print("  \(p)") }
    }
    print(failures == 0 ? "all sample scenes passed" : "\(failures) sample checks failed")
    return failures == 0
}
