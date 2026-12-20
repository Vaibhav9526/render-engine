import AppKit
import Metal
import OREScene
import simd

/// Exercised by `ore selftest`. The render checks need Metal but no display or window.
public func stageSelfTests() -> [(String, Bool)] {
    var checks = geometrySelfTests() + solverSelfTests()
    // The extrude generator: an arch outline (concave) becomes a closed solid with caps and walls at +-depth/2.
    let arch: [[Float]] = [[-0.45, -0.7], [-0.45, 0.7], [0.45, 0.7], [0.45, -0.7], [0.3, -0.7], [0.3, 0.2], [0.15, 0.5], [0, 0.55], [-0.15, 0.5], [-0.3, 0.2], [-0.3, -0.7]]
    let extruded = StageGenerators.extrude(outline: arch, depth: 0.5)
    let zs = stride(from: 2, to: extruded.vertices.count, by: 6).map { extruded.vertices[$0] }
    checks.append(("extrude: an arch outline gives whole triangles with caps at plus and minus half the depth, and bad input still gives a solid",
                   !extruded.indices.isEmpty && extruded.indices.count % 3 == 0 && abs((zs.max() ?? 0) - 0.25) < 1e-5 && abs((zs.min() ?? 0) + 0.25) < 1e-5
                   && !StageGenerators.extrude(outline: [], depth: 1).indices.isEmpty))
    let red = try? StageMaterial(part: StagePart(kind: "box", mat: "red"))
    let explicit = try? StageMaterial(part: StagePart(kind: "box", mat: "paint:red", color: "#ff7711"))
    let orange = try? StageMaterial(part: StagePart(kind: "box", mat: "glow:orange"))
    let chrome = try? StageMaterial(part: StagePart(kind: "box", mat: "chrome"))
    let rubber = try? StageMaterial(part: StagePart(kind: "box", mat: "rubber"))
    let glass = try? StageMaterial(part: StagePart(kind: "box", mat: "glass"))
    checks.append(("3D names use real tones and explicit hex overrides the tint",
                   red?.color == SIMD4(StageMaterial.rgb(0xa8352d), 1)
                   && explicit?.color == SIMD4(StageMaterial.rgb(0xff7711), 1)))
    checks.append(("3D materials resolve different metal, roughness, glow and glass values",
                   chrome?.surface.y == 1 && (chrome?.surface.x ?? 1) < (rubber?.surface.x ?? 0)
                   && glass?.effects.y == 1 && (glass?.color.w ?? 1) < 0.5
                   && orange?.color == SIMD4(StageMaterial.rgb(0xff9a3c), 1) && orange?.effects.z == 0.9))
    let defaultGloss = try? StageMaterial(part: StagePart(kind: "box", mat: "gloss"))
    let fallback = try? StageMaterial(part: StagePart(kind: "box", mat: "mystery", color: "unknown"))
    let missingTint = try? StageMaterial(part: StagePart(kind: "box", mat: "chrome:unknown"))
    checks.append(("3D unknown material and colour names resolve without dropping the part",
                   fallback?.color == defaultGloss?.color && fallback?.surface == defaultGloss?.surface
                   && missingTint?.color == chrome?.color && fallback != nil))
    let presets = ["titanium", "alu", "aluminum", "aluminium", "iron", "water", "paper", "soft", "matte", "metal"]
    checks.append(("3D additional presets differ from the gloss fallback",
                   presets.allSatisfy { name in
                       let preset = try? StageMaterial(part: StagePart(kind: "box", mat: name))
                       return preset != nil && preset?.surface != defaultGloss?.surface
                   }))
    let tones = ["lilac", "violet", "peach"].compactMap { try? StageMaterial(part: StagePart(kind: "box", mat: $0)) }
    checks.append(("3D lilac, violet and peach resolve as separate muted tones",
                   tones.count == 3 && Set(tones.map(\.color)).count == 3
                   && tones.allSatisfy { $0.color != defaultGloss?.color }))
    checks.append(("3D stage and part timing", StageTiming.opacity(at: 0.175) == 0.5
                   && StageTiming.growth(for: 0, at: 0.12) == 0
                   && StageTiming.growth(for: 0, at: 0.2) > 0
                   && StageTiming.growth(for: 1, at: 0.2) == 0
                   && abs(StageTiming.growth(for: 0, at: 0.77) - 1) < 0.0001))
    let corners: [SIMD3<Float>] = [SIMD3(-1.4, -0.15, -0.25), SIMD3(1.4, 0.15, 0.25)]
    let fit = StageFraming(points: corners.map { ($0, 0) })
    let camera = fit.camera(at: 0, aspect: 0.55)
    let tilt = requireTilt(-camera.forward)   // the view direction; the eye sits on it, off-centre targets included
    let inside = stride(from: Float(0), through: 36, by: 1).allSatisfy { time in
        let camera = fit.camera(at: time, aspect: 0.55)
        return corners.allSatisfy { p in
            let clip = camera.viewProjection * SIMD4(p, 1)
            return clip.w > 0 && max(abs(clip.x), abs(clip.y)) / clip.w < 0.9
        }
    }
    checks.append(("3D camera fits a wide part in a portrait canvas for a full turn at 15 degrees",
                   inside && abs(tilt - Float(15)) < 0.001 && abs(StageFraming.fov * 180 / .pi - 35) < 0.001
                   && fit.camera(at: 2, aspect: 0.55).yaw != camera.yaw))
    for kind in ["box", "cylinder", "cone", "frustum", "tube"] {
        let mesh = MeshFactory.make(kind)
        let vertices = mesh?.vertices ?? []
        let diagonalNormals = stride(from: 0, to: vertices.count, by: 6).filter {
            let y = abs(vertices[$0 + 4])
            return y > 0.08 && y < 0.98
        }.count
        checks.append(("3D \(kind) has bevel normals and valid index bounds",
                       diagonalNormals > 8 && !(mesh?.indices.isEmpty ?? true)
                       && (mesh?.indices.allSatisfy { Int($0) < vertices.count / 6 } ?? false)))
    }
    checks.append(("3D mechanism shapes upload indexed geometry",
                   ["gear", "spring", "pipe", "piston", "valve", "vase", "hemisphere", "torus"].allSatisfy { name in
                       guard let mesh = MeshFactory.make(name) else { return false }
                       return mesh.indices.count > 12 && mesh.vertices.allSatisfy(\.isFinite)
                           && mesh.indices.allSatisfy { Int($0) < mesh.vertices.count / 6 }
                   }))

    do {
        if let device = MTLCreateSystemDefaultDevice() {
            let stack = StageScene(parts: [
                StagePart(kind: "box", scale: SIMD3(2, 0.25, 2)),
                StagePart(kind: "box", pos: SIMD3(0, 0.25, 0), scale: SIMD3(1, 0.25, 1)),
                StagePart(kind: "cylinder", pos: SIMD3(0, 0.625, 0), scale: SIMD3(0.5, 0.5, 0.5))
            ])
            let stage = try StudioStage(scene: stack, device: device)
            let times: [Float] = [0.2, 0.4, 0.7, 1.5]
            let attached = times.allSatisfy { time in
                let heights = stage.growthPlacements(at: time)
                return (1..<heights.count).allSatisfy { i in
                    let support = stage.parts[i - 1]
                    let top = heights[i - 1].bottom + (support.high.y - support.low.y) * heights[i - 1].growth
                    return abs(heights[i].bottom - top) < 0.0001
                }
            }
            checks.append(("3D growing stack keeps every part in contact with its support", attached))
        }
        let scene = StageScene(width: 192, height: 144, parts: [
            StagePart(kind: "box", scale: SIMD3(1.2, 0.28, 0.9), mat: "rubber"),
            StagePart(kind: "cylinder", pos: SIMD3(0.15, 0.46, 0), scale: SIMD3(0.66, 0.64, 0.65), mat: "brass"),
            StagePart(kind: "tube", pos: SIMD3(-0.35, 0.35, 0), scale: SIMD3(0.36, 0.39, 0.39), mat: "glass")
        ])
        let renderer = try StageRenderer(scene: scene)
        let before = try renderer.png(at: 0, background: "transparent")
        let early = try renderer.png(at: 0.21, background: "transparent")
        let full = try renderer.png(at: 1.3, background: "transparent")
        let spun = try renderer.png(at: 4.3, background: "transparent")
        let light = try renderer.png(at: 1.3, background: "#faf7ee")
        let dark = try renderer.png(at: 1.3, background: "#171c25")
        func coverage(_ png: Data) -> Int {
            guard let image = NSBitmapImageRep(data: png) else { return -1 }
            var count = 0
            for y in 0..<image.pixelsHigh {
                for x in 0..<image.pixelsWide where (image.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.02 {
                    count += 1
                }
            }
            return count
        }
        func matchesCorner(_ png: Data, _ hex: UInt32) -> Bool {
            guard let image = NSBitmapImageRep(data: png), image.bitsPerSample == 8,
                  (3...4).contains(image.samplesPerPixel) else { return false }
            var components = [Int](repeating: 255, count: 4)
            image.getPixel(&components, atX: 0, y: 0)
            let actual = SIMD3(Float(components[0]), Float(components[1]), Float(components[2])) / 255
            return simd_length(actual - StageMaterial.rgb(hex)) < 0.005 && components[3] == 255
        }
        func shadowPixels(_ png: Data) -> Int {
            guard let image = NSBitmapImageRep(data: png), image.samplesPerPixel == 4 else { return -1 }
            var pixel = [Int](repeating: 0, count: 4)
            var count = 0
            for y in 0..<image.pixelsHigh {
                for x in 0..<image.pixelsWide {
                    image.getPixel(&pixel, atX: x, y: y)
                    // The receiver is a cool neutral tint. Only count partially covered pixels in its colour range.
                    if (8...125).contains(pixel[3]), let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                       abs(color.redComponent - 0.227) < 0.035, abs(color.greenComponent - 0.248) < 0.035,
                       abs(color.blueComponent - 0.281) < 0.035 { count += 1 }
                }
            }
            return count
        }
        let earlyCoverage = coverage(early)
        let fullCoverage = coverage(full)
        checks.append(("headless Metal renders a transparent stage that grows and spins",
                       coverage(before) == 0 && earlyCoverage > 0 && fullCoverage > earlyCoverage && full != spun))
        let bottle: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1.2, 0.5), SIMD2(0.8, 1), SIMD2(0.3, 1.5), SIMD2(0.3, 2)]
        let smooth = StageGenerators.smoothProfile(bottle, closed: false)
        let kept = bottle.allSatisfy { p in smooth.contains { simd_distance($0, p) < 1e-5 } }
        checks.append(("lathe profile: curved runs become a smooth curve through the model's points, the base corner and the axis stay put",
                       smooth.count > 30 && kept && smooth.first == bottle.first && smooth.last == bottle.last
                       && smooth.prefix(9).allSatisfy { abs($0.y) < 1e-5 }))
        checks.append(("headless PNG preserves light and dark backgrounds", matchesCorner(light, 0xfaf7ee)
                       && matchesCorner(dark, 0x171c25) && light != dark))
        var glassScene = scene
        glassScene.parts = scene.parts.map { part in
            var part = part
            part.mat = "glass"
            return part
        }
        let glassStage = try StageRenderer(scene: glassScene)
        let glassPNG = try glassStage.png(at: 1.3, background: "transparent")
        checks.append(("only opaque parts cast a tinted contact shadow when enabled",
                       (shadowPixels(full) > 0) == StageRenderer.shadowsEnabled && shadowPixels(glassPNG) == 0))
        let sphere = try StageRenderer(scene: StageScene(width: 101, height: 99, parts: [
            StagePart(kind: "sphere", mat: "ceramic")
        ]))
        let resolved = try sphere.png(at: 2, background: "transparent")
        let image = NSBitmapImageRep(data: resolved)
        let softEdge = (0..<99).contains { y in
            (0..<101).contains { x in
                let alpha = image?.colorAt(x: x, y: y)?.alphaComponent ?? 0
                return (0.60...0.96).contains(alpha)
            }
        }
        checks.append(("3D live encoder resolves fractional opaque silhouettes into odd-sized targets", softEdge))
    } catch {
        checks.append(("headless 3D Metal test: " + error.localizedDescription, false))
    }
    return checks
}

private func requireTilt(_ eye: SIMD3<Float>) -> Float {
    asin(simd_normalize(eye).y) * 180 / .pi
}
