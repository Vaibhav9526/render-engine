import CoreGraphics

/// Conversions between the three coordinate spaces a pointer position passes through. All of them are pure so the
/// multi-display and Retina cases are tested without a screen.
///
/// - cocoa:  `NSEvent.mouseLocation` and `NSScreen.frame`: origin at the bottom left of the primary display, y up.
/// - local:  points on one display, origin at that display's top left, y down (what `Trail` and the crop use).
/// - global: the Accessibility and CoreGraphics window space: origin at the top left of the primary display, y down.
public enum SpatialSpace {
    public static func local(fromCocoa p: CGPoint, screenFrame: CGRect) -> CGPoint {
        CGPoint(x: p.x - screenFrame.minX, y: screenFrame.maxY - p.y)
    }

    /// `primaryHeight` is the height of the primary display (`NSScreen.screens[0].frame.height`).
    public static func global(fromLocal p: CGPoint, screenFrame: CGRect, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: screenFrame.minX + p.x, y: (primaryHeight - screenFrame.maxY) + p.y)
    }

    public static func local(fromGlobal p: CGPoint, screenFrame: CGRect, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: p.x - screenFrame.minX, y: p.y - (primaryHeight - screenFrame.maxY))
    }

    /// Index of the display under a cocoa point; the nearest display when the point sits on no frame (a pointer on a seam).
    public static func displayIndex(containing p: CGPoint, frames: [CGRect]) -> Int? {
        guard !frames.isEmpty else { return nil }
        if let i = frames.firstIndex(where: { $0.contains(p) }) { return i }
        func gap(_ f: CGRect) -> CGFloat {
            let dx = max(f.minX - p.x, 0, p.x - f.maxX), dy = max(f.minY - p.y, 0, p.y - f.maxY)
            return hypot(dx, dy)
        }
        return frames.indices.min { gap(frames[$0]) < gap(frames[$1]) }
    }
}
