import AppKit
import CoreImage
import Metal
import OREScene

/// A premultiplied Metal readback of the drawing, with a tight extent in Core Image coordinates.
struct InkFrameReadback {
    let pixels: MTLBuffer
    let width: Int
    let height: Int
    let rowBytes: Int
    static let colors = CGColorSpace(name: CGColorSpace.sRGB)!

    init(copying texture: MTLTexture, on buffer: MTLCommandBuffer) throws {
        width = texture.width
        height = texture.height
        rowBytes = (width * 4 + 255) & ~255
        guard let pixels = texture.device.makeBuffer(length: rowBytes * height, options: .storageModeShared),
              let blit = buffer.makeBlitCommandEncoder() else { throw InkError("Could not read the overlay frame") }
        self.pixels = pixels
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: width, height: height, depth: 1),
                  to: pixels, destinationOffset: 0, destinationBytesPerRow: rowBytes,
                  destinationBytesPerImage: rowBytes * height)
        blit.endEncoding()
    }

    func image() throws -> CGImage {
        let bytes = Data(bytes: pixels.contents(), count: rowBytes * height)
        let info = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue))
        guard let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: rowBytes, space: Self.colors, bitmapInfo: info, provider: provider,
                                  decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
            throw InkError("Could not create an overlay image")
        }
        return image
    }

    func visibleBounds() -> CGRect {
        var left = width, right = -1, top = height, bottom = -1
        let bytes = pixels.contents().assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            let row = bytes.advanced(by: y * rowBytes + 3)
            for x in 0..<width where row[x * 4] > 8 {
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = y
            }
        }
        guard right >= left else { return .null }
        return CGRect(x: left, y: height - 1 - bottom, width: right - left + 1, height: bottom - top + 1)
    }
}

/// Reuses a single snapshot and a Metal-backed Core Image context throughout dismissal.
struct InkDismissal {
    let context: CIContext
    let extent: CGRect
    private let sheet: CGRect
    private let source: CIImage
    private let back: CIImage
    private let empty: CIImage
    private let filter: CIFilter?

    init(readback: InkFrameReadback, device: MTLDevice) throws {
        let image = CIImage(cgImage: try readback.image())
        let sheet = readback.visibleBounds()
        self.sheet = sheet
        extent = image.extent
        source = image
        context = CIContext(mtlDevice: device, options: [.cacheIntermediates: false])
        empty = CIImage(color: .clear).cropped(to: extent)
        let paper = CIImage(color: CIColor(red: 244 / 255.0, green: 239 / 255.0, blue: 226 / 255.0))
            .cropped(to: extent)
        back = paper.applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: empty, kCIInputMaskImageKey: image
        ])
        filter = CIFilter(name: "CIPageCurlWithShadowTransition")
    }

    func frame(_ progress: Double, style: InkOverlayWindow.DismissStyle) -> CIImage {
        if sheet.isNull || progress >= 1 { return empty }
        if progress <= 0 { return source }
        if style == .rub || filter == nil {
            let edge = sheet.minX + sheet.width * progress
            return source.cropped(to: CGRect(x: edge, y: 0, width: max(0, extent.maxX - edge), height: extent.height))
                .composited(over: empty)
        }
        guard let filter else { return empty }
        // The Core Image diagonal starts on the lower-left. Mirror the filter inputs and output
        // so the drawn sheet lifts from its right-hand side and still reads correctly on the front.
        let mirror = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: extent.maxX, ty: 0)
        let eased = 0.55 * progress + 0.45 * progress * progress * (3 - 2 * progress)
        let radius = min(68, max(13, min(sheet.width, sheet.height) * 0.11))
        let crop = sheet.applying(mirror).insetBy(dx: -2, dy: -2).intersection(extent)
        filter.setValue(source.transformed(by: mirror).cropped(to: crop), forKey: kCIInputImageKey)
        filter.setValue(empty.cropped(to: crop), forKey: kCIInputTargetImageKey)
        filter.setValue(back.transformed(by: mirror).cropped(to: crop), forKey: "inputBacksideImage")
        filter.setValue(CIVector(cgRect: crop), forKey: kCIInputExtentKey)
        filter.setValue(eased, forKey: kCIInputTimeKey)
        filter.setValue(0.38, forKey: kCIInputAngleKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        filter.setValue(0.29, forKey: "inputShadowSize")
        filter.setValue(0.08, forKey: "inputShadowAmount")
        filter.setValue(CIVector(cgRect: crop), forKey: "inputShadowExtent")
        guard let curled = filter.outputImage?.transformed(by: mirror).cropped(to: extent) else { return empty }
        // The filter's cast shadow needs a receiver. Add a soft alpha shadow that also works over transparency.
        let opacity = sin(.pi * progress) * 0.30
        let shadow = curled.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: opacity)
        ]).applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius * 0.24])
            .transformed(by: CGAffineTransform(translationX: 0, y: -radius * 0.13))
        return curled.composited(over: shadow).cropped(to: extent)
    }
}

/// Offscreen access to the live dismissal for frame sequences and headless checks.
public final class InkDismissalPreview {
    private let dismissal: InkDismissal

    public init(scene: InkScene, at time: Double, backdropLuminance: Float = 0.9) throws {
        let live = try InkLiveCompositor(scene: scene, scale: 1, backdropLuminance: backdropLuminance)
        let (buffer, frame) = try live.capture(at: time, scale: 1)
        buffer.commit()
        buffer.waitUntilCompleted()
        if let error = buffer.error { throw error }
        dismissal = try InkDismissal(readback: frame, device: live.device)
    }

    public func image(progress: Double, style: InkOverlayWindow.DismissStyle = .peel,
                      background: CGColor? = nil) throws -> CGImage {
        var frame = dismissal.frame(progress, style: style)
        if let background {
            frame = frame.composited(over: CIImage(color: CIColor(cgColor: background)))
        }
        guard let image = dismissal.context.createCGImage(frame, from: dismissal.extent,
                                                           format: .BGRA8, colorSpace: InkFrameReadback.colors) else {
            throw InkError("Could not render the dismissal frame")
        }
        return image
    }
}
