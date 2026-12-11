import CoreGraphics
import Foundation

/// The screen under the drawing as a grid of tiles about 60 points wide: each tile's mean brightness and how much detail (edges of
/// words, controls, photos) it holds. The product floats a model on calm space and gives it a light card only when the space under
/// it is busy (decoded recordings: the Burj floats on empty dark Excalidraw and sits on a card over a detailed wallpaper).
public struct BackdropTiles {
    public static let columns = 24, rows = 15
    /// A tile counts as busy when its mean brightness change between neighbouring samples is above this (0...1 luminance).
    public static let busyEdge = 0.045
    /// Share of busy tiles under the model that calls for a card.
    public static let busyShare = 0.08

    public let luma: [Double]
    public let edge: [Double]
    /// The downsampled image, for per-label ink decisions in the renderer.
    public let image: CGImage?

    public init?(image source: CGImage) {
        let samples = 8, w = Self.columns * samples, h = Self.rows * samples
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let made: CGImage? = pixels.withUnsafeMutableBytes { raw in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.interpolationQuality = .medium
            ctx.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
            return ctx.makeImage()
        }
        guard let made else { return nil }
        func l(_ x: Int, _ y: Int) -> Double {   // row 0 is the top of the screen
            let i = (y * w + x) * 4
            return (0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i + 1]) + 0.0722 * Double(pixels[i + 2])) / 255
        }
        var luma = [Double](), edge = [Double]()
        for ty in 0..<Self.rows {
            for tx in 0..<Self.columns {
                var sum = 0.0, change = 0.0, n = 0.0
                for y in (ty * samples)..<((ty + 1) * samples) {
                    for x in (tx * samples)..<((tx + 1) * samples) {
                        let v = l(x, y)
                        sum += v; n += 1
                        if x + 1 < w { change += abs(l(x + 1, y) - v) }
                        if y + 1 < h { change += abs(l(x, y + 1) - v) }
                    }
                }
                luma.append(sum / n); edge.append(change / (2 * n))
            }
        }
        self.luma = luma; self.edge = edge; image = made
    }

    /// A uniform screen (offline evaluation and tests have no screenshot).
    public init(uniform luminance: Double, busy: Bool) {
        luma = Array(repeating: luminance, count: Self.columns * Self.rows)
        edge = Array(repeating: busy ? 0.2 : 0, count: Self.columns * Self.rows)
        image = nil
    }

    private func tiles(in rect: CGRect, canvas: CGSize) -> [Int] {
        guard canvas.width > 0, canvas.height > 0, rect.width > 0, rect.height > 0 else { return [] }
        let c0 = max(0, Int(rect.minX / canvas.width * Double(Self.columns))), c1 = min(Self.columns - 1, Int(rect.maxX / canvas.width * Double(Self.columns)))
        let r0 = max(0, Int(rect.minY / canvas.height * Double(Self.rows))), r1 = min(Self.rows - 1, Int(rect.maxY / canvas.height * Double(Self.rows)))
        guard c0 <= c1, r0 <= r1 else { return [] }
        return (r0...r1).flatMap { r in (c0...c1).map { r * Self.columns + $0 } }
    }

    /// Share of busy tiles under `rect` (canvas points, top left).
    public func busyShare(in rect: CGRect, canvas: CGSize) -> Double {
        let list = tiles(in: rect, canvas: canvas)
        guard !list.isEmpty else { return 0 }
        return Double(list.filter { edge[$0] > Self.busyEdge }.count) / Double(list.count)
    }

    /// The brightness of every tile under `rect`.
    public func lumas(in rect: CGRect, canvas: CGSize) -> [Double] { tiles(in: rect, canvas: canvas).map { luma[$0] } }

    public func luminance(in rect: CGRect, canvas: CGSize) -> Double? {
        let list = tiles(in: rect, canvas: canvas)
        return list.isEmpty ? nil : list.map { luma[$0] }.reduce(0, +) / Double(list.count)
    }
}
