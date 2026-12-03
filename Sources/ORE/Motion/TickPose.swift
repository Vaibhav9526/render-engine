import simd

/// The wire record is a part ID, a presence mask, then twelve Float32 payload values.
struct TickPose {
    static let width = 14
    let partID: Int
    let position: StageVector?
    let rotation: StageVector?
    let scale: Float?
    let visible: Bool?
    let glow: Float?
    let color: RGBA?

    init?(_ values: ArraySlice<Float>) {
        guard values.count == Self.width else { return nil }
        let i = values.startIndex
        guard let id = Int(exactly: values[i]), id > 0,
              let mask = UInt32(exactly: values[i + 1]), mask <= 63 else { return nil }
        partID = id

        func scalar(_ offset: Int, _ bit: UInt32) -> Float? {
            let value = values[i + offset]
            return mask & bit != 0 && value.isFinite ? value : nil
        }
        func vector(_ offset: Int, _ bit: UInt32) -> StageVector? {
            guard let x = scalar(offset, bit), let y = scalar(offset + 1, bit),
                  let z = scalar(offset + 2, bit) else { return nil }
            return StageVector(x, y, z)
        }
        position = vector(2, 1)
        rotation = vector(5, 2)
        scale = scalar(8, 4)
        visible = scalar(9, 8).map { $0 != 0 }
        glow = scalar(10, 16)
        color = vector(11, 32).map { rgb in
            let clamped = simd_clamp(rgb, .zero, StageVector(repeating: 1))
            return RGBA(r: clamped.x, g: clamped.y, b: clamped.z, a: 1)
        }
    }

    static func unpack(_ floats: [Float]) -> [TickPose] {
        stride(from: 0, to: floats.count - floats.count % width, by: width).compactMap {
            TickPose(floats[$0..<$0 + width])
        }
    }
}
