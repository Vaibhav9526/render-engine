import CoreGraphics
import Foundation
import ORERender
import OREScene

func orbitMotionPolishTests() {
    do {
        let fixture = try FrameKit.scene(beatsFile: "Samples/turbofan-labelled.jsonl")
        guard let stage = fixture.stage, let sheet = fixture.stageRect else {
            check("orbit polish loads the labelled turbofan fixture", false)
            return
        }
        let ink = try InkRenderer(scene: fixture)
        var orbit = OrbitControl()
        var time = 9.0
        var previous: [Int: LabelDebug] = [:]
        func step() -> [LabelDebug] {
            ink.setStageView(orbit.update(now: time, stageTime: ink.stageClock(at: time)))
            return ink.labelDebug(at: time)
        }
        for _ in 0..<45 {
            previous = Dictionary(uniqueKeysWithValues: step().map { ($0.part, $0) })
            time += 1.0 / 30
        }

        var frames = 0, comparisons = 0
        var largestMove: CGFloat = 0
        var origin: (yaw: Float, pitch: Float) = (0, 0)
        // Seven 21-frame drags with the same targets as orbit-frames, including the steep pitch change.
        for i in 0..<7 {
            let goal: (yaw: Float, pitch: Float) = (Float(min(i, 5)) * .pi / 3, i == 6 ? 55 * .pi / 180 : 0)
            orbit.beginDrag(now: time)
            var prior = origin
            for frame in 1...21 {
                let u = Float(frame) / 21
                let eased = u * u * (3 - 2 * u)
                let yaw = origin.yaw + (goal.yaw - origin.yaw) * eased
                let pitch = origin.pitch + (goal.pitch - origin.pitch) * eased
                orbit.drag(yaw: yaw - prior.yaw, pitch: pitch - prior.pitch, now: time)
                prior = (yaw, pitch)
                let labels = step()
                for label in labels where !label.occluded && label.alpha > 0.3 {
                    guard let old = previous[label.part], old.alpha > 0.3, label.alpha + 0.0001 >= old.alpha else { continue }
                    largestMove = max(largestMove,
                                      hypot(label.rect.midX - old.rect.midX, label.rect.midY - old.rect.midY),
                                      hypot(label.anchor.x - old.anchor.x, label.anchor.y - old.anchor.y),
                                      hypot(label.attach.x - old.attach.x, label.attach.y - old.attach.y))
                    comparisons += 1
                }
                previous = Dictionary(uniqueKeysWithValues: labels.map { ($0.part, $0) })
                frames += 1
                time += 1.0 / 30
            }
            orbit.endDrag(now: time)
            origin = goal
        }
        check(String(format: "147-frame orbit drag keeps each visible label and leader under 25 pt/frame (%.1f pt)", largestMove),
              frames == 147 && comparisons > 147 && largestMove < 25)

        let renderer = try StageRenderer(scene: stage)
        func occupancy(elevation: Float) -> CGFloat {
            // StageBuilder uses the studio's 15-degree nominal elevation.
            let view = StageUserView(yaw: 5 * .pi / 3, pitch: (elevation - 15) * .pi / 180, autoTime: 0)
            guard let bounds = renderer.projectedBounds(at: 6, canvas: sheet.size, user: view) else { return 0 }
            return max(bounds.width / sheet.width, bounds.height / sheet.height)
        }
        let ratio = occupancy(elevation: 55) / occupancy(elevation: 0)
        check(String(format: "projected turbofan size ratio from 0 to 55 degrees stays within 0.85...1.15 (%.3f)", ratio),
              (0.85...1.15).contains(ratio))

        let volcano = try FrameKit.scene(beatsFile: "Samples/live-motion-volcano.jsonl")
        let volcanoInk = try InkRenderer(scene: volcano)
        if let model = volcano.stage, let rect = volcanoInk.stageInteractionRect(at: 11) {
            let stageRenderer = try StageRenderer(scene: model)
            let coverage = (stageRenderer.projectedBounds(at: 5, canvas: rect.size, user: .identity)?.width ?? 0) / rect.width
            check(String(format: "volcano model fills about 70%% of its sheet width (%.1f%%)", coverage * 100),
                  (0.65...0.75).contains(coverage))
        } else {
            check("volcano model has a fitted sheet", false)
        }
        try particleOcclusionChecks()
        try groundShadowCheck()
    } catch {
        check("orbit motion polish fixtures render: \(error)", false)
    }
}

private func particleOcclusionChecks() throws {
    // A stationary red sprite aligned with the camera ray through a blue panel.
    func redAtCentre(opacity: Float, particleDistance: Double?) throws -> Int {
        let panel = StagePart(kind: "box", scale: SIMD3(1, 1, 0.15), mat: "matte", color: "#256cca", opacity: opacity)
        var scene = StageScene(width: 96, height: 96, orbit: 0, elevation: 0, parts: [panel])
        if let distance = particleDistance {
            var emitter = StageEmitter(pos: [distance * sin(0.57), 0, distance * cos(0.57)], life: 0.5, rate: 2)
            emitter.speed = [0, 0]
            emitter.size = [0.44, 0.44]
            emitter.color = ["#f01010", "#f01010"]
            emitter.alpha = [1, 1]
            scene.emitters = [emitter]
        }
        let png = try StageRenderer(scene: scene).png(at: 2.1, background: "#ffffff")
        guard let image = FrameKit.image(png)?.cropping(to: CGRect(x: 48, y: 48, width: 1, height: 1)) else { return -1 }
        var rgba = [UInt8](repeating: 0, count: 4)
        return rgba.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: FrameKit.srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return -1 }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return Int(bytes[0])
        }
    }
    let opaque = try redAtCentre(opacity: 1, particleDistance: nil)
    let hidden = try redAtCentre(opacity: 1, particleDistance: -0.4)
    let behind = try redAtCentre(opacity: 0.55, particleDistance: -0.4)
    let inFront = try redAtCentre(opacity: 0.55, particleDistance: 0.4)
    check("particle sprites pass in front of clear geometry, attenuate behind clear geometry and disappear behind opaque geometry",
          opaque >= 0 && abs(opaque - hidden) <= 4 && behind > opaque + 10 && inFront > behind + 20)
}

private func groundShadowCheck() throws {
    let part = StagePart(kind: "box", scale: SIMD3(1, 1, 1), mat: "matte", color: "#e47b63")
    let renderer = try StageRenderer(scene: StageScene(width: 160, height: 160, orbit: 0, parts: [part]))
    func contactPixels() throws -> Int {
        let png = try renderer.png(at: 2, background: "transparent")
        guard let image = FrameKit.image(png) else { return -1 }
        let width = image.width, height = image.height
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        return rgba.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: FrameKit.srgb,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return -1 }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            var count = 0
            for i in stride(from: 0, to: bytes.count, by: 4) {
                let alpha = bytes[i + 3]
                let brightest = max(bytes[i], bytes[i + 1], bytes[i + 2])
                if (8...120).contains(alpha), Int(brightest) * 3 <= Int(alpha) + 2 { count += 1 }
            }
            return count
        }
    }
    let above = try contactPixels()
    renderer.userView = StageUserView(pitch: -.pi / 3)
    let below = try contactPixels()
    check("contact shadow fades below the ground plane", (above > 0) == StageRenderer.shadowsEnabled && below == 0)
}
