import simd

struct StageModel {
    let localToWorld: float4x4
    let color: RGBA
    let glow: Float
}

struct StageLabelTiming {
    let event: StageMark
    let progress: Float
}

struct StageFrame {
    let view: StageView
    let models: [Int: StageModel]
    let partIndices: [Int: Int]
    let labels: [StageLabelTiming]
}

struct StageAnimation {
    private let parts: [PartMotion]
    private let indices: [Int: Int]
    private let parents: [Int?]
    private let camera: CameraMotion
    let events: [StageMark]

    init(parts definitions: [Part3D], camera: Camera3D, events: [StageMark]) {
        var indices: [Int: Int] = [:]
        for (index, part) in definitions.enumerated() {
            let id = part.id ?? index + 1
            if id > 0, indices[id] == nil { indices[id] = index }
        }
        self.indices = indices
        parents = definitions.map { part in part.parent.flatMap { indices[$0] } }
        parts = definitions.map(PartMotion.init)
        self.camera = CameraMotion(camera)
        self.events = events
    }

    func frame(stageStart: Double, time: Double, aspect: Float, timeline: Timeline) -> StageFrame {
        let age = Float(time - stageStart)
        var animation = parts
        var camera = camera
        var labels: [StageLabelTiming] = []
        let active = events.enumerated().compactMap { order, event -> (Int, StageMark, Double)? in
            let plan = timeline.plans[event.index.beat][event.index.mark]
            return plan.start <= time ? (order, event, plan.start) : nil
        }.sorted { lhs, rhs in
            lhs.2 == rhs.2 ? lhs.0 < rhs.0 : lhs.2 < rhs.2
        }

        for (_, event, start) in active {
            let markAge = Float(max(0, start - stageStart))
            switch event.action {
            case .camera:
                camera.apply(event, at: markAge)
            case .tick3d:
                for tick in event.ticks {
                    if let index = indices[tick.partID] { animation[index].apply(tick) }
                }
            case .label3d:
                let progress = timeline.progress(beat: event.index.beat, mark: event.index.mark, at: time) ?? 0
                labels.append(StageLabelTiming(event: event, progress: Float(progress)))
            default:
                if let id = event.mark.partID, let index = indices[id] {
                    animation[index].apply(event, at: markAge)
                }
            }
        }

        var models: [Int: StageModel] = [:]
        var visited = Set<Int>()
        func resolve(_ index: Int) -> StageModel? {
            // Insert before visiting the parent so invalid cycles resolve to no drawable model.
            guard visited.insert(index).inserted else { return models[index] }
            let part = animation[index]
            let since = age - part.delay
            guard since > 0 else { return nil }
            let pose = part.pose(at: age)
            guard pose.visible else { return nil }
            let local = Mat.translation(pose.position) * pose.rotation * Mat.scale(pose.scale * (part.isGroup ? 1 : grow(since)))
            let world: float4x4
            if let parent = parents[index] {
                guard let model = resolve(parent) else { return nil }
                world = model.localToWorld * local
            } else {
                world = local
            }
            var tint = pose.tint
            tint.a *= min(since / 0.2, 1)
            let model = StageModel(localToWorld: world, color: tint, glow: pose.glow)
            models[index] = model
            return model
        }
        for index in parts.indices { _ = resolve(index) }
        return StageFrame(view: camera.view(at: age, aspect: aspect), models: models, partIndices: indices, labels: labels)
    }

    private func grow(_ age: Float) -> Float {
        let t = min(age / 0.5, 1) - 1
        let c: Float = 1.70158
        return 1 + (c + 1) * t * t * t + c * t * t
    }
}
