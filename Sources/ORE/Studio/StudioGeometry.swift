import Foundation
import Metal
import simd

final class StudioStage {
    let rect: SIMD4<Float>
    let parts: [StudioPart]
    let camera: Camera3D
    let shadow: StudioShadowFrame
    let hasTransparency: Bool
    var targets: StudioTargets?
    /// Beat-timed motion (poses, camera moves, labels). When set it replaces the built-in spin/bob/orbit.
    var animation: StageAnimation?
    /// Set by the renderer each frame: the stage's start, the session time and the timeline that holds the motion marks.
    var motionContext: (start: Double, time: Double, timeline: Timeline)?
    /// The animated frame used for the last render, so labels can be projected from the same poses.
    private(set) var lastFrame: StageFrame?
    var labelTextures: [StageMarkIndex: StageLabelTexture] = [:]

    init(rect: SIMD4<Float>, parts: [StudioPart], camera: Camera3D) {
        self.rect = rect
        self.parts = parts
        self.camera = camera
        hasTransparency = parts.contains { $0.color.a > 0 && $0.color.a < 1 }
        var low = SIMD3<Float>(repeating: .infinity)
        var high = -low
        var ground = Float.infinity
        for part in parts where part.color.a > 0 {
            let model = Mat.rotation(part.rot) * Mat.scale(part.scale)
            var extent = SIMD3<Float>.zero
            var radiusSquared: Float = 0
            let positions = part.mesh.vertexBuffer.contents().assumingMemoryBound(to: Float.self)
            for i in stride(from: 0, to: part.mesh.vertexBuffer.length / MemoryLayout<Float>.stride, by: 6) {
                let p = model * SIMD4(positions[i], positions[i + 1], positions[i + 2], 1)
                let v = SIMD3(p.x, p.y, p.z)
                ground = min(ground, part.pos.y + v.y)
                extent = simd_max(extent, abs(v))
                radiusSquared = max(radiusSquared, simd_length_squared(v))
            }
            // Allow for the pop overshoot and animated pose while keeping the light frustum
            // and ground plane fixed. Spinning objects can sweep their entire rotation sphere.
            if part.spin != .zero { extent = SIMD3(repeating: sqrt(radiusSquared)) }
            extent *= 1.11
            extent.y += abs(part.bob)
            low = simd_min(low, part.pos - extent)
            high = simd_max(high, part.pos + extent)
        }
        if !ground.isFinite {
            low = .zero
            high = .zero
            ground = 0
        }
        shadow = StudioShadowFrame(center: (low + high) / 2,
                                   radius: max(simd_length(high - low) / 2, 0.01), ground: ground)
    }

    func frame(at time: Float, viewport: StudioViewport) -> StudioFrame {
        if let animation, let ctx = motionContext { return animatedFrame(animation, ctx, viewport: viewport) }
        lastFrame = nil
        let distance = Float(camera.distance ?? 3.2)
        let angle = time * Float(camera.orbit ?? 0.35)
        let eye = SIMD3(sin(angle) * distance, Float(camera.height ?? 1.1), cos(angle) * distance)
        let view = Mat.lookAt(eye: eye, target: SIMD3(0, 0.1, 0), up: SIMD3(0, 1, 0))
        let projection = Mat.perspective(fovY: Float(camera.fov ?? 38) * .pi / 180,
                                         aspect: rect.z / rect.w, near: 0.1, far: 50)
        let objects: [StudioObject] = parts.compactMap { part in
            let age = time - part.delay
            guard age > 0, part.color.a > 0 else { return nil }
            let t = min(age / 0.5, 1) - 1
            let pop: Float = 1 + 2.70158 * t * t * t + 1.70158 * t * t
            var pos = part.pos
            pos.y += part.bob * sin(time * 2 + pos.x)
            let rot = Mat.rotation(part.rot + part.spin * time)
            let scale = part.scale * pop
            let model = Mat.translation(pos) * rot * Mat.scale(scale)
            // Reciprocal scales retain the correct normals for non-uniform and mirrored parts.
            let inverseScale = SIMD3(scale.x == 0 ? 0 : 1 / scale.x,
                                     scale.y == 0 ? 0 : 1 / scale.y,
                                     scale.z == 0 ? 0 : 1 / scale.z)
            var color = part.color.simd
            color.w *= min(age / 0.2, 1)
            return StudioObject(mesh: part.mesh, model: model, normal: rot * Mat.scale(inverseScale),
                                color: color, opaque: part.color.a == 1, id: part.id)
        }
        let forward = -SIMD3(view.columns.0.z, view.columns.1.z, view.columns.2.z)
        return StudioFrame(viewProjection: viewport.crop * projection * view, eye: eye, forward: forward, yaw: angle,
                           shadow: shadow, objects: objects)
    }
}

extension StudioStage {
    /// Build the frame from the beat-timed motion model instead of the built-in turntable.
    fileprivate func animatedFrame(_ animation: StageAnimation, _ ctx: (start: Double, time: Double, timeline: Timeline),
                                   viewport: StudioViewport) -> StudioFrame {
        let sf = animation.frame(stageStart: ctx.start, time: ctx.time, aspect: rect.z / rect.w, timeline: ctx.timeline)
        setLastFrame(sf)
        let objects: [StudioObject] = parts.enumerated().compactMap { index, part in
            guard let m = sf.models[index], m.color.a > 0 else { return nil }
            // Normal matrix: inverse transpose of the model, without translation.
            let n = simd_transpose(simd_inverse(m.localToWorld))
            let normal = float4x4(columns: (SIMD4(n.columns.0.x, n.columns.0.y, n.columns.0.z, 0), SIMD4(n.columns.1.x, n.columns.1.y, n.columns.1.z, 0),
                                            SIMD4(n.columns.2.x, n.columns.2.y, n.columns.2.z, 0), SIMD4(0, 0, 0, 1)))
            var color = m.color.simd
            // Glow lifts the colour toward white (a cheap emissive).
            let lift = min(max(m.glow, 0), 1) * 0.45
            color = SIMD4(color.x + (1 - color.x) * lift, color.y + (1 - color.y) * lift, color.z + (1 - color.z) * lift, color.w)
            return StudioObject(mesh: part.mesh, model: m.localToWorld, normal: normal, color: color, opaque: color.w >= 0.999, id: part.id)
        }
        return StudioFrame(viewProjection: viewport.crop * sf.view.viewProjection, eye: sf.view.eye, forward: sf.view.forward,
                           yaw: sf.view.yaw, shadow: shadow, objects: objects)
    }

    fileprivate func setLastFrame(_ f: StageFrame) { lastFrame = f }
}

struct StudioPart {
    var mesh: GPUMesh
    var pos: SIMD3<Float>, scale: SIMD3<Float>, rot: SIMD3<Float>, spin: SIMD3<Float>
    var color: RGBA
    var delay: Float
    var bob: Float
    var id: UInt32
}

struct StudioObject {
    let mesh: GPUMesh
    var model: float4x4
    var normal: float4x4
    var color: SIMD4<Float>
    var opaque: Bool
    var id: UInt32
}

struct StudioFrame {
    var viewProjection: float4x4
    var eye: SIMD3<Float>
    var forward: SIMD3<Float>
    var yaw: Float
    var shadow: StudioShadowFrame
    var objects: [StudioObject]
}

/// The offscreen stage covers only the visible pixels. Crop clip space to keep the
/// original projection when a stage straddles the screen edge.
package struct StudioViewport {
    package let x: Int, y: Int, width: Int, height: Int
    package let crop: float4x4
    let scale: Float

    package init?(rect: SIMD4<Float>, offset: Point, scale: Float, targetWidth: Int, targetHeight: Int) {
        let x = ((rect.x + offset.x) * scale).rounded()
        let y = ((rect.y + offset.y) * scale).rounded()
        let width = (rect.z * scale).rounded()
        let height = (rect.w * scale).rounded()
        let left = max(x, 0), top = max(y, 0)
        let right = min(x + width, Float(targetWidth)), bottom = min(y + height, Float(targetHeight))
        guard scale.isFinite, scale > 0, x.isFinite, y.isFinite, width.isFinite, height.isFinite,
              right > left, bottom > top else { return nil }
        self.x = Int(left)
        self.y = Int(top)
        self.width = Int(right - left)
        self.height = Int(bottom - top)
        self.scale = scale
        let sx = width / Float(self.width), sy = height / Float(self.height)
        let tx = sx - 1 - 2 * (left - x) / Float(self.width)
        let ty = 1 - sy + 2 * (top - y) / Float(self.height)
        crop = Mat.translation(SIMD3(tx, ty, 0)) * Mat.scale(SIMD3(sx, sy, 1))
    }
}

package struct StudioShadowFrame {
    static let mapSize = 1024
    static let light = simd_normalize(SIMD3<Float>(0.5, 0.9, 0.7))
    package let viewProjection: float4x4
    package let ground: SIMD4<Float> // center xz, floor y, half size
    let direction: SIMD3<Float>
    let radius: Float
    let depthRange: Float

    package init(center: SIMD3<Float>, radius: Float, ground: Float) {
        self.radius = radius
        self.ground = SIMD4(center.x, center.z, ground, 1.9 * radius)
        let light = Self.light
        let view = Mat.lookAt(eye: center + light * (4 * radius), target: center, up: SIMD3(0, 1, 0))
        depthRange = 8 * radius
        let halfWidth = 3.5 * radius
        let ortho = Mat.scale(SIMD3(1 / halfWidth, 1 / halfWidth, -1 / depthRange))
        viewProjection = ortho * view
        direction = SIMD3(view.columns.0.z, view.columns.1.z, view.columns.2.z)
    }
}
