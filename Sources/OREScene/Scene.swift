import CoreGraphics
import Foundation

/// One thing the pen draws. Kept minimal on purpose; the renderer interprets `kind`.
public struct Mark: Codable, Equatable {
    public var kind: String
    public var text: String?
    public var at: CGPoint?
    public var points: [CGPoint]?
    public var rect: CGRect?
    public var width: Double?
    public var height: Double?
    public var radius: Double?
    public var radiusX: Double?
    public var radiusY: Double?
    public var size: Double?
    public var color: String?
    public var tint: String?
    public var board: String?
    /// "window" for a window card or "handwritten" for a 3D label.
    public var style: String?
    /// Names a window card or associates a mark with that card.
    public var cardID: String?
    public var tool: String?
    public var font: String?
    public var alpha: Double?
    public var halo: Bool?
    public var number: Int?
    /// A fallback part anchor for snapshots with a pre-rendered 3D backdrop.
    public var anchor: CGPoint?
    public var stageID: String?
    public var partID: Int?
    public var parts: [StagePartMotion]?
    public var camera: StageCamera?
    public var motion: StageMotion?
    public var side: String?
    /// For screen cues, `at` stays empty and the original screenshot coordinate is kept here.
    public var screenPoint: ScreenshotPoint?
    /// Global bottom-left display coordinates, when the capture geometry is available.
    public var screenLocation: CGPoint?
    /// Natural drawing time at pace 1.0, and the pause before the next mark starts, in seconds.
    public var duration: Double
    public var advance: Double
    public init(kind: String, text: String? = nil, duration: Double, advance: Double) {
        self.kind = kind; self.text = text; self.duration = duration; self.advance = advance
    }
}

public struct StagePartMotion: Codable, Equatable {
    public var kind: String
    public var id: Int?
    public var pos: [Double]?
    public var scale: [Double]?
    public var rot: [Double]?
    public var mat: String?
    public var color: String?
    public var pose: [StagePose]?
    /// ID of an earlier stage part, using its explicit ID or its one-based source index.
    public var parent: Int?
    public var spin: [Double]?
    public var delay: Double?
    public var bob: Double?
}

public struct StageCamera: Codable, Equatable {
    public var distance: Double?
    public var height: Double?
    public var orbit: Double?
}

public struct StageMotion: Codable, Equatable {
    public var axis: [Double]?
    public var period: Double?
    public var amplitude: Double?
    public var position: [Double]?
    public var duration: Double?
    public var turn: Double?
    public var tilt: Double?
    public var zoom: Double?
}

/// One spoken sentence and the marks drawn while it is spoken. Marks are never pinned to words.
public struct Beat: Codable, Equatable {
    public var say: String
    public var marks: [Mark]
    public init(say: String, marks: [Mark]) { self.say = say; self.marks = marks }
}
