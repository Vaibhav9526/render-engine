import Foundation
import CoreGraphics
import ImageIO

/// A coarse luminance map of what is on screen, so default ink can flip to light on dark content (and back).
public final class Backdrop {
    private let cols: Int
    private let rows: Int
    private let luma: [Float]
    private let canvas: SIMD2<Float>

    /// Build from a screenshot; `canvas` is the size in points the scene's coordinates refer to.
    public init?(imageURL: URL, canvas: SIMD2<Float>, columns: Int = 96) {
        guard let src = CGImageSourceCreateWithURL(imageURL as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let rows = max(Int((Float(columns) * canvas.y / canvas.x).rounded()), 1)
        var gray = [UInt8](repeating: 0, count: columns * rows)
        let ok = gray.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: rows))
            return true
        }
        guard ok else { return nil }
        self.cols = columns
        self.rows = rows
        self.canvas = canvas
        self.luma = gray.map { Float($0) / 255 }
    }

    /// For tests and synthetic backdrops: a uniform luminance everywhere.
    public init(uniform value: Float, canvas: SIMD2<Float>) {
        cols = 1; rows = 1; luma = [value]; self.canvas = canvas
    }

    /// Mean luminance (0 dark ... 1 light) over `rect` = (x, y, w, h) in canvas points.
    public func luminance(in rect: SIMD4<Float>) -> Float {
        func cell(_ v: Float, _ extent: Float, _ n: Int) -> Int { min(max(Int(v / extent * Float(n)), 0), n - 1) }
        let x0 = cell(rect.x, canvas.x, cols), x1 = cell(rect.x + rect.z, canvas.x, cols)
        let y0 = cell(rect.y, canvas.y, rows), y1 = cell(rect.y + rect.w, canvas.y, rows)
        var sum: Float = 0, n: Float = 0
        for y in y0...max(y0, y1) { for x in x0...max(x0, x1) { sum += luma[y * cols + x]; n += 1 } }
        return n > 0 ? sum / n : 1
    }
}
