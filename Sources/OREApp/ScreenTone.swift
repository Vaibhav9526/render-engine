import CoreGraphics
import Foundation
import ImageIO

/// How bright the screen is where a drawing will go: the mean luminance (0 black ... 1 white) of the middle of a screenshot.
/// A 3D model that floats on the screen picks its label ink and its optional backing from this.
enum ScreenTone {
    static func luminance(file: URL) -> Double? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                          kCGImageSourceThumbnailMaxPixelSize: 48] as CFDictionary) else { return nil }
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        return average(pixels: pixels, width: width, height: height)
    }

    /// Mean of the central half of an RGBA8 buffer.
    static func average(pixels: [UInt8], width: Int, height: Int) -> Double? {
        guard width > 3, height > 3, pixels.count >= width * height * 4 else { return nil }
        var total = 0.0, count = 0.0
        for y in (height / 4)..<(height * 3 / 4) {
            for x in (width / 4)..<(width * 3 / 4) {
                let i = (y * width + x) * 4
                total += 0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i + 1]) + 0.0722 * Double(pixels[i + 2])
                count += 1
            }
        }
        return count > 0 ? total / count / 255 : nil
    }
}
