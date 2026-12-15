import Foundation

public struct InkTimelineError: Error, Equatable {
    public let message: String
    init(_ message: String) { self.message = message }
}

public struct MarkPlacement: Equatable {
    public let index: Int
    public let start: Double
    public let duration: Double
}

/// When each mark of a scene is drawn, on the scene's own time axis: every beat's marks are spread across that beat's
/// spoken line (`LinePlanner`) and the lines follow one another. The renderer and the pen follow this one plan.
public enum InkTimeline {
    public static func plan(_ scene: InkScene) throws -> [(mark: Mark, placement: MarkPlacement)] {
        if let durations = scene.lineDurations {
            guard durations.count == scene.beats.count, durations.allSatisfy({ (0...3_600).contains($0) }) else {
                throw InkTimelineError("Provide one finite line duration per beat")
            }
        }
        var time = 0.0
        var output: [(mark: Mark, placement: MarkPlacement)] = []
        for (index, beat) in scene.beats.enumerated() {
            guard beat.marks.allSatisfy({ (0...3_600).contains($0.duration) && (0...3_600).contains($0.advance) }) else {
                throw InkTimelineError("Mark duration and advance must be finite and nonnegative")
            }
            let natural = beat.marks.dropLast().reduce(0) { $0 + $1.advance } + (beat.marks.last?.duration ?? 0)
            let length = scene.lineDurations?[index] ?? natural
            let line = LinePlanner.plan(beat.marks, lineDuration: length)
            // A dense sketch must finish inside its sentence even when the natural pace hits the floor.
            let end = line.marks.map { $0.start + $0.duration }.max() ?? 0
            let fit = !beat.say.isEmpty && length > 0 && end > length ? length / end : 1
            for mark in line.marks {
                output.append((beat.marks[mark.index], MarkPlacement(index: output.count, start: time + mark.start * fit, duration: mark.duration * fit)))
            }
            time += length
        }
        return output
    }
}
