import Foundation
@_spi(Testing) import ORERender
import OREScene

func studioRenderingTests() {
    let body = StagePart(kind: "sphere", scale: SIMD3(repeating: 1.4), mat: "chrome",
                         roughness: 0, metalness: 1, clearcoat: 1)
    let hidden = StagePart(kind: "sphere", scale: SIMD3(repeating: 0.7), mat: "water")
    let far = StagePart(kind: "sphere", pos: SIMD3(-0.18, 0, 0.92),
                        scale: SIMD3(1.1, 1.25, 0.15), mat: "water:#3e8fda")
    let near = StagePart(kind: "sphere", pos: SIMD3(0.18, 0, 1.20),
                         scale: SIMD3(1.1, 1.25, 0.16), mat: "glass:#f6a659")
    func renderer(_ parts: [StagePart]) throws -> StageRenderer {
        try StageRenderer(scene: StageScene(width: 128, height: 96, orbit: 0, parts: parts))
    }
    let time: Float = 8
    do {
        let studio = try renderer([near, body, far])
        let first = try studio.linearSamples(at: time)
        check("studio resolves finite premultiplied shading for chrome, glass and water",
              first.count == 128 * 96 * 4 && first.allSatisfy(\.isFinite) &&
              stride(from: 0, to: first.count, by: 4).allSatisfy { i in
                  let alpha = first[i + 3]
                  return (0...1).contains(alpha) && first[i...i + 2].allSatisfy { (0...alpha).contains($0) }
              })
        _ = try studio.linearSamples(at: 0.24)
        let repeated = try studio.linearSamples(at: time)
        check("studio shading is deterministic after another frame", first == repeated && first.contains(1))

        let reordered = try renderer([far, body, near]).linearSamples(at: time)
        // Hide the interfaces without moving the camera or changing the scene's fitted bounds.
        var invisibleFar = far
        invisibleFar.opacity = 0
        var invisibleNear = near
        invisibleNear.opacity = 0
        let opaque = try renderer([invisibleNear, body, invisibleFar]).linearSamples(at: time)
        let occluded = try renderer([invisibleNear, body, invisibleFar, hidden]).linearSamples(at: time)
        check("glass and water sort by view depth independently of input order", first == reordered && first != opaque)
        check("opaque depth rejects transparent surfaces completely enclosed by a solid", occluded == opaque)
        let peakRedChange = stride(from: 0, to: first.count, by: 4).contains { i in
            opaque[i + 3] == 1 && first[i + 3] == 1 && abs(first[i] - opaque[i]) > 0.035
        }
        check("a transparent interface in front of a solid modifies its color without punching a hole", peakRedChange)
    } catch {
        check("studio Metal shading tests (\(error.localizedDescription))", false)
    }
}
