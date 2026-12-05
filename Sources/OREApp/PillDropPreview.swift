import AppKit

// Preview of the pill drop: frames at chosen times, rendered from the same pure poses (`PillDrop`) the layers use.

extension PillPreview {
    /// A vertical strip: one row per time, each row the notch bar with the pills at that moment of the drop.
    @MainActor
    public static func dropStrip(times: [TimeInterval], dark: Bool) -> Data? {
        let labels = ["Show both airflow paths", "Show how the shafts connect", "Quiz me on the engine", "Clear"]
        let screen = CGRect(x: 0, y: 0, width: 900, height: 200)
        let notch = NotchGeometry(screen: screen, safeTop: 32).frame
        let frames = PillLayout.frames(labels: labels, screen: screen, notch: notch)
        guard let union = frames.reduce(nil, { (u: CGRect?, f) in u.map { $0.union(f) } ?? f }) else { return nil }
        let left = max(0, notch.minX - 40)
        let crop = CGRect(x: left, y: union.minY - 30, width: screen.width - left, height: screen.maxY - union.minY + 30)
        var images: [CGImage] = []
        for (index, frame) in frames.enumerated() {
            let view = PillView(label: labels[index], isClear: index == labels.count - 1, frame: CGRect(origin: .zero, size: frame.size))
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let image = rep.cgImage else { return nil }
            images.append(image)
        }
        let scale = 2
        let cellW = Int(crop.width) * scale, cellH = Int(crop.height) * scale
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: cellW, height: cellH * times.count, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        for (row, time) in times.enumerated() {
            context.saveGState()
            context.translateBy(x: 0, y: CGFloat(cellH * (times.count - 1 - row)))
            context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            context.clip(to: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
            context.translateBy(x: -crop.minX, y: -crop.minY)
            context.setFillColor(dark ? CGColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 1)
                                      : CGColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1))
            context.fill(crop)
            context.setFillColor(dark ? CGColor(gray: 0.16, alpha: 1) : CGColor(gray: 0.82, alpha: 1))
            context.fill(CGRect(x: 0, y: screen.height - notch.height, width: screen.width, height: notch.height))
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.addPath(CGPath(roundedRect: notch, cornerWidth: 9, cornerHeight: 9, transform: nil))
            context.fillPath()
            for (index, frame) in frames.enumerated() {
                let pose = PillDrop.pose(index: index, elapsed: time)
                guard pose.opacity > 0 else { continue }
                context.saveGState()
                context.setAlpha(pose.opacity)
                context.translateBy(x: frame.midX, y: frame.midY + pose.offset)
                context.scaleBy(x: pose.scale, y: pose.scale)
                context.draw(images[index], in: CGRect(x: -frame.width / 2, y: -frame.height / 2, width: frame.width, height: frame.height))
                context.restoreGState()
            }
            context.restoreGState()
        }
        guard let image = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}
