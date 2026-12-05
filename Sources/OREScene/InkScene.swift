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
    /// Placement hint from older two-dimensional scenes. Prefer StageScene.rect for new scenes.
    public var stageRect: CGRect?

    /// Clears all window cards together at this scene time. Live answers can clear their overlay externally.
    public var answerEnd: Double?

    /// Canvas rectangles that hold real text on the screen (from OCR). Tags and name pills are placed so they do not cover them.
    public var busyRects: [CGRect]?
    /// Optional style overrides for the live companion's guide marks and paper surfaces.
    public var guideAccent: String?
    public var guidePaperTint: String?

    public init(width: Int, height: Int, beats: [Beat], lineDurations: [Double]? = nil,
                stage: StageScene? = nil, stageStart: Double? = nil, stageRect: CGRect? = nil,
                answerEnd: Double? = nil) {
        self.width = width
        self.height = height
        self.beats = beats
        self.lineDurations = lineDurations
        self.stage = stage
        self.stageStart = stageStart
        self.stageRect = stageRect
        self.answerEnd = answerEnd
    }
}
