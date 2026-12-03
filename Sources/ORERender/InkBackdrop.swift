import CoreGraphics
import simd

/// Low-resolution luminance from a backdrop image, independent of Metal and display capture.
public struct InkBackdrop {
    private let width: Int
    private let height: Int
    private let values: [Float]

    public init(luminance: Float) {
        width = 1
        height = 1
        values = [luminance]
    }

    public init?(image: CGImage) {
        let width = 64
        let height = 64
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.width = width
        self.height = height
        values = stride(from: 0, to: pixels.count, by: 4).map { index in
            let rgb = SIMD4(Float(pixels[index]), Float(pixels[index + 1]), Float(pixels[index + 2]), 255) / 255
            return InkColor.luminance(rgb)
        }
    }

    func luminance(in rect: SIMD4<Float>, canvas: InkPoint) -> Float {
        func cell(_ value: Float, _ extent: Float, _ count: Int) -> Int {
            Int(min(max(value / extent * Float(count), 0), Float(count - 1)))
        }
        let left = cell(rect.x, canvas.x, width), right = cell(rect.x + rect.z, canvas.x, width)
        let top = cell(rect.y, canvas.y, height), bottom = cell(rect.y + rect.w, canvas.y, height)
        var total: Float = 0
        for y in top...bottom {
            for x in left...right { total += values[y * width + x] }
        }
        return total / Float((right - left + 1) * (bottom - top + 1))
    }
}
