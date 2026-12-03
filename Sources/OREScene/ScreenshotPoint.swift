import CoreGraphics

/// Geometry supplied by the app for an attached screenshot. Frames use global bottom-left points.
public struct ScreenshotDisplay: Equatable {
    public let number: Int
    public let frame: CGRect
    public let pixels: CGSize

    public init(number: Int, frame: CGRect, pixels: CGSize) {
        self.number = number
        self.frame = frame
        self.pixels = pixels
    }
}

public struct ScreenshotPoint: Codable, Equatable {
    public let screen: Int
    public let pixel: CGPoint

    public init(screen: Int, pixel: CGPoint) {
        self.screen = screen
        self.pixel = pixel
    }

    /// Maps a top-left image pixel into the matching global display frame.
    public func location(on display: ScreenshotDisplay) -> CGPoint? {
        let frame = display.frame
        let pixels = display.pixels
        guard screen == display.number, pixel.x.isFinite, pixel.y.isFinite,
              frame.minX.isFinite, frame.minY.isFinite, frame.width.isFinite, frame.height.isFinite, !frame.isEmpty,
              pixels.width.isFinite, pixels.height.isFinite, pixels.width > 0, pixels.height > 0 else { return nil }
        let x = min(max(pixel.x / pixels.width, 0), 1)
        let y = min(max(pixel.y / pixels.height, 0), 1)
        return CGPoint(x: frame.minX + x * frame.width, y: frame.maxY - y * frame.height)
    }
}
