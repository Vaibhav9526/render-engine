/// A standalone 3D figure. Coordinates use a right-handed, y-up coordinate system.
public struct StageScene: Codable, Equatable {
    public var width: Int?
    public var height: Int?
    public var parts: [StagePart]

    public init(width: Int? = nil, height: Int? = nil, parts: [StagePart]) {
        self.width = width
        self.height = height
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
    /// A real-tone name or six-digit hex. Overrides any tint in `mat`.
    public var color: String?
    public var roughness: Float?
    public var metalness: Float?
    public var clearcoat: Float?
    public var opacity: Float?

    public init(kind: String, pos: SIMD3<Float>? = nil, scale: SIMD3<Float>? = nil,
                rot: SIMD3<Float>? = nil, mat: String? = nil, color: String? = nil,
                roughness: Float? = nil, metalness: Float? = nil, clearcoat: Float? = nil,
                opacity: Float? = nil) {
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
    }
}
