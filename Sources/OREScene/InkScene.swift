import CoreGraphics
/// A point-based overlay canvas. Each duration is the full spoken time of
/// the corresponding beat, including any rest after the final mark.
public struct InkScene: Codable, Equatable {
    public var width: Int
    public var height: Int
    public var beats: [Beat]
    public var lineDurations: [Double]?
    public var stage: StageScene?
    public var stageStart: Double?
    /// Where the 3D stage sits, in canvas points (top-left origin). Nil renders it over the whole canvas.
    public var stageRect: CGRect?

    public init(width: Int, height: Int, beats: [Beat], lineDurations: [Double]? = nil,
                stage: StageScene? = nil, stageStart: Double? = nil, stageRect: CGRect? = nil) {
        self.width = width
        self.height = height
        self.beats = beats
        self.lineDurations = lineDurations
        self.stage = stage
        self.stageStart = stageStart
        self.stageRect = stageRect
    }
}
