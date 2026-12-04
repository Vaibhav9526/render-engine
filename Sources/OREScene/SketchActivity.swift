import Foundation

public enum SketchKind: Equatable {
    /// A pen writing or sketching on paper (2D marks being drawn).
    case pen
    /// A marker on a blackboard (the 3D model being sketched in).
    case marker
}

/// When something is actively being drawn, for the writing sounds: the pen sound plays while a 2D stroke or text is being
/// drawn, the marker sound while the 3D model grows in, and nothing in between. Built once per scene.
public struct SketchActivity {
    private let spans: [(start: Double, end: Double)]
    private let stage: (start: Double, end: Double)?

    public init(scene: InkScene) {
        let drawn: Set<String> = ["line", "underline", "curve", "arrow", "text", "circle", "ellipse", "rect", "highlight", "fill", "dot", "ring", "marquee", "capsule", "tag"]
        let plan = (try? InkTimeline.plan(scene)) ?? []
        spans = plan.filter { drawn.contains($0.mark.kind) }.map { ($0.placement.start, $0.placement.start + max($0.placement.duration, 0.2)) }
        if let parts = scene.stage?.parts.count, parts > 0 {
            // Stage 0.35 s, then each part 0.65 s with 0.12 s between parts (the grow-in timing).
            let start = scene.stageStart ?? 0
            stage = (start, start + 0.35 + 0.65 + 0.12 * Double(parts - 1))
        } else {
            stage = nil
        }
    }

    public func kind(at time: Double) -> SketchKind? {
        if let stage, time >= stage.start, time <= stage.end { return .marker }
        return spans.contains { time >= $0.start && time <= $0.end } ? .pen : nil
    }
}
