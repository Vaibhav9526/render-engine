import CoreGraphics
import Foundation
import simd

/// The shared model-reply entry point used by the app and the snapshot-agent command.
public enum StageBuilder {
    public static func inkScene(width: Int, height: Int, beats: [Beat], lineDurations: [Double]) throws -> InkScene {
        try InkScene(width: width, height: height, beats: beats, lineDurations: lineDurations).withAgentStage()
    }

    /// The renderer projects the actual mesh bounds. This function sizes and places the resulting card.
    public static func sheetRect(projectedAspect: CGFloat, proposed: CGRect, anchor: CGRect,
                                 canvas: CGSize, titleBarHeight: CGFloat) -> CGRect {
        let longest = max(420, proposed.width, proposed.height) * 1.12
        let width = min(canvas.width * 0.70, max(420, longest * min(1, projectedAspect)))
        let height = min(canvas.height * 0.70, max(320, longest * min(1, 1 / projectedAspect) + titleBarHeight))
        return CGRect(x: min(max(0, anchor.midX - width / 2), canvas.width - width),
                      y: min(max(0, anchor.midY - height / 2), canvas.height - height),
                      width: width, height: height)
    }
}

extension InkScene {
    /// Turns the first validated stage3d mark into the scene's stage. Keeps the beat and mark indices
    /// so narration, drawing and pen tracking use the same timeline.
    public func withAgentStage() throws -> InkScene {
        if var stage {
            guard stage.rect == nil, let stageRect else { return self }
            var adapted = self
            stage.rect = stageRect
            stage.fitSheet = true
            adapted.stage = stage
            return adapted
        }
        let timeline = try InkTimeline.plan(self)
        guard let source = timeline.first(where: { $0.mark.kind == "stage3d" && $0.mark.parts?.isEmpty == false }),
              let definitions = source.mark.parts else { return self }

        var ids: [Int: Int] = [:]
        let limited = definitions.prefix(128)
        for (index, part) in limited.enumerated() where ids[part.id ?? index + 1] == nil {
            ids[part.id ?? index + 1] = index + 1
        }

        let start = stageStart ?? source.placement.start
        var actions: [Int: [StagePartAction]] = [:]
        for (mark, placement) in timeline where Self.matchesStage(mark, source.mark) {
            guard let id = mark.partID, let index = ids[id] else { continue }
            let time = Float(max(0, placement.start - start))
            let motion = mark.motion
            let direction = Self.axis(Self.vector(motion?.axis))
            switch mark.kind {
            case "spin":
                actions[index, default: []].append(.spin(start: time, axis: direction,
                                                         period: Self.bound(motion?.period, 0.15...120, 6)))
            case "bob":
                actions[index, default: []].append(.bob(start: time, axis: direction,
                                                        period: Self.bound(motion?.period, 0.15...120, 3),
                                                        amplitude: Self.bound(motion?.amplitude, -1_000...1_000, 0.1)))
            case "move":
                if let position = Self.vector(motion?.position) {
                    actions[index, default: []].append(.move(start: time, position: position,
                                                             duration: Self.bound(motion?.duration, 0...3_600,
                                                                                  Float(placement.duration))))
                }
            default: break
            }
        }

        let parts = limited.enumerated().map { i, part -> StagePart in
            let index = i + 1
            let kind = part.kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let scale = Self.vector(part.scale).map { vector in
                SIMD3(Self.nonzero(vector.x), Self.nonzero(vector.y), Self.nonzero(vector.z))
            }
            let keys = (part.pose ?? []).prefix(128).filter { key in
                (0...3_600).contains(key.time) && [key.rotation.x, key.rotation.y, key.rotation.z]
                    .allSatisfy { $0.isFinite && abs($0) <= 360 }
            }.sorted { $0.time < $1.time }
            var pose: [StagePose] = []
            for key in keys where pose.last?.time != key.time { pose.append(key) }

            var partActions: [StagePartAction] = []
            if let spin = Self.vector(part.spin), simd_length(spin) > 0.0001 {
                partActions.append(.spin(start: 0, axis: Self.axis(spin),
                                         period: max(0.15, 2 * .pi / simd_length(spin))))
            }
            if let bob = part.bob, bob.isFinite, bob != 0 {
                partActions.append(.bob(start: 0, axis: SIMD3(0, 1, 0), period: .pi,
                                        amplitude: Self.bound(bob, -1_000...1_000, 0)))
            }
            partActions += actions[index] ?? []
            return StagePart(kind: Self.stageKinds.contains(kind) ? kind : "box", pos: Self.vector(part.pos),
                             scale: scale, rot: Self.vector(part.rot), mat: part.mat, color: part.color,
                             pose: pose.isEmpty ? nil : pose, parent: part.parent.flatMap { ids[$0] }.flatMap { $0 < index ? $0 : nil },
                             actions: partActions.isEmpty ? nil : partActions)
        }

        var converted = self
        let rect = source.mark.rect ?? stageRect ?? CGRect(x: Double(width) * 0.68 - 65,
                                                          y: Double(height) * 0.46 - 48, width: 130, height: 96)
        let title = source.mark.text?.isEmpty == false ? source.mark.text : nil
        let camera = source.mark.camera
        let elevation = camera?.height.map { height in
            let rise = Self.bound(height, 0...10_000, 0.86)
            let run = Self.bound(camera?.distance, 0.01...10_000, 3.2)
            return min(45, atan2(rise, run) * 180 / .pi)
        }
        converted.stage = StageScene(rect: rect, cardID: source.mark.cardID,
                                     orbit: camera?.orbit.map { Self.bound($0, -6...6, 0) }, elevation: elevation,
                                     fitSheet: true, title: title, parts: parts)
        converted.stageStart = start
        converted.beats = beats.map { beat in
            Beat(say: beat.say, marks: beat.marks.map { mark in
                guard mark.kind == "label3d" else { return mark }
                var label = mark
                label.partID = Self.matchesStage(mark, source.mark) ? mark.partID.flatMap { ids[$0] } : nil
                if mark.partID != nil && label.partID == nil { label.anchor = nil }
                label.style = label.style ?? "handwritten"
                return label
            })
        }
        return converted
    }

    private static let stageKinds: Set<String> = [
        "box", "roundedbox", "wedge", "cyl", "cylinder", "cone", "frustum", "tube", "sphere", "capsule",
        "torus", "gear", "spring", "pipe", "piston", "valve", "vase", "hemisphere"
    ]

    private static func matchesStage(_ mark: Mark, _ stage: Mark) -> Bool {
        mark.stageID == nil || stage.stageID == nil || mark.stageID == stage.stageID
    }

    private static func vector(_ values: [Double]?) -> SIMD3<Float>? {
        guard let values, values.count == 3, values.allSatisfy(\.isFinite) else { return nil }
        return SIMD3(bound(values[0], -10_000...10_000, 0), bound(values[1], -10_000...10_000, 0),
                     bound(values[2], -10_000...10_000, 0))
    }

    private static func axis(_ vector: SIMD3<Float>?) -> SIMD3<Float> {
        guard let vector, simd_length(vector) > 0.0001 else { return SIMD3(0, 1, 0) }
        return simd_normalize(vector)
    }

    private static func nonzero(_ value: Float) -> Float { abs(value) < 0.0001 ? 1 : value }

    private static func bound(_ value: Double?, _ limits: ClosedRange<Float>, _ fallback: Float) -> Float {
        guard let value, value.isFinite else { return fallback }
        return min(max(Float(value), limits.lowerBound), limits.upperBound)
    }
}
