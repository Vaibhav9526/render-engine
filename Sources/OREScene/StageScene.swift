import CoreGraphics

/// A standalone 3D figure. Coordinates use a right-handed, y-up coordinate system.
public struct StageScene: Codable, Equatable {
    public var width: Int?
    public var height: Int?
    /// Optional top-left canvas rect in points for an embedded stage.
    public var rect: CGRect?
    /// Identifies the window card that clips this stage. With no ID, the rect centre selects the card.
    public var cardID: String?
    /// Optional orbit rate in radians per second. Zero holds the opening view.
    public var orbit: Float?
    public var parts: [StagePart]

    public init(width: Int? = nil, height: Int? = nil, rect: CGRect? = nil, cardID: String? = nil, orbit: Float? = nil, parts: [StagePart]) {
        self.width = width
        self.height = height
        self.rect = rect
        self.cardID = cardID
        self.orbit = orbit
        self.parts = parts
    }
}

public struct StagePart: Codable, Equatable {
    public var kind: String
    /// Translation, nonzero scale and Euler angles in degrees, respectively.
    public var pos: SIMD3<Float>?
    public var scale: SIMD3<Float>?
    public var rot: SIMD3<Float>?
    /// A material preset, colour name, or a preset tinted with `preset:colour`.
    public var mat: String?
    /// Relative Euler rotations over the stage clock, in strictly increasing time order.
    public var pose: [StagePose]?
    /// One-based index of an earlier part. Position remains in stage coordinates at rest.
    public var parent: Int?
    /// A real-tone name or six-digit hex. Overrides any tint in `mat`.
    public var color: String?
    public var roughness: Float?
    public var metalness: Float?
    public var clearcoat: Float?
    public var opacity: Float?

    public init(kind: String, pos: SIMD3<Float>? = nil, scale: SIMD3<Float>? = nil,
                rot: SIMD3<Float>? = nil, mat: String? = nil, color: String? = nil,
                roughness: Float? = nil, metalness: Float? = nil, clearcoat: Float? = nil,
                opacity: Float? = nil, pose: [StagePose]? = nil, parent: Int? = nil) {
        self.kind = kind
        self.pos = pos
        self.scale = scale
        self.rot = rot
        self.mat = mat
        self.color = color
        self.roughness = roughness
        self.metalness = metalness
        self.clearcoat = clearcoat
        self.opacity = opacity
        self.pose = pose
        self.parent = parent
    }
}

public struct StagePose: Codable, Equatable {
    public var time: Float
    public var rotation: SIMD3<Float>

    public init(time: Float, rotation: SIMD3<Float>) {
        self.time = time
        self.rotation = rotation
    }
}
