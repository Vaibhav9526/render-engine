import AppKit
import ScreenCaptureKit

enum BackdropSample {
    /// Sample only a 24-point square. The border avoids the guide glyph on APIs that composite it.
    static func color(at rect: CGRect, below window: CGWindowID) async -> CompanionColor {
        let image: CGImage?
        if #available(macOS 15.2, *) {
            image = try? await SCScreenshotManager.captureImage(in: rect)
        } else if #unavailable(macOS 15) {
            image = CGWindowListCreateImage(rect, .optionOnScreenBelowWindow, window, .nominalResolution)
        } else {
            image = await captureUsingDisplay(rect: rect, excluding: window)
        }
        guard let image else { return .blue }
        let side = 12
        var rgba = [UInt8](repeating: 0, count: side * side * 4)
        return rgba.withUnsafeMutableBytes { bytes in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: bytes.baseAddress, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .blue }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            var values = [Double]()
            var teal = 0
            for y in 0..<side {
                for x in 0..<side where x < 2 || x >= side - 2 || y < 2 || y >= side - 2 {
                    let i = (y * side + x) * 4
                    guard bytes[i + 3] > 230 else { continue }
                    let red = Double(bytes[i]), green = Double(bytes[i + 1]), blue = Double(bytes[i + 2])
                    values.append((0.2126 * red + 0.7152 * green + 0.0722 * blue) / 255)
                    if min(green, blue) - red > 30, abs(green - blue) < 50 { teal += 1 }
                }
            }
            let median = values.isEmpty ? nil : values.sorted()[values.count / 2]
            return CompanionColor.choose(luminance: median, isTeal: teal > values.count / 2)
        }
    }

    private static func captureUsingDisplay(rect: CGRect, excluding id: CGWindowID) async -> CGImage? {
        guard let shareable = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = shareable.displays.first(where: { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) }) else { return nil }
        let filter = SCContentFilter(display: display, excludingWindows: shareable.windows.filter { $0.windowID == id })
        let config = SCStreamConfiguration()
        config.sourceRect = rect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        config.width = 24
        config.height = 24
        config.showsCursor = false
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}
