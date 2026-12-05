import AppKit

/// The overlay's content view: turns mouse and trackpad events over the 3D card into orbit input. Only ever receives events while
/// the window is told to accept them (over the card, see `OrbitHitTest`); everything else passes through to the apps below.
final class StageInputView: NSView {
    /// Radians of camera yaw per point dragged sideways, and of pitch per point dragged up or down.
    static let yawPerPoint: Float = 0.008
    static let pitchPerPoint: Float = 0.006

    var onBegin: () -> Void = {}
    var onDrag: (_ yaw: Float, _ pitch: Float) -> Void = { _, _ in }
    var onEnd: () -> Void = {}
    var onZoom: (_ factor: Float) -> Void = { _ in }
    var onReset: () -> Void = {}

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount >= 2 { onReset(); return }
        onBegin()
    }

    override func mouseDragged(with event: NSEvent) {
        // Dragging right turns the model to the right (the camera goes left); dragging down brings the camera up over it.
        onDrag(-Float(event.deltaX) * Self.yawPerPoint, Float(event.deltaY) * Self.pitchPerPoint)
    }

    override func mouseUp(with event: NSEvent) { onEnd() }

    override func scrollWheel(with event: NSEvent) {
        let unit: Double = event.hasPreciseScrollingDeltas ? 0.004 : 0.05
        let factor = exp(Float(event.scrollingDeltaY * unit))
        if factor.isFinite { onZoom(factor) }
    }

    override func magnify(with event: NSEvent) {
        let factor = Float(1 + event.magnification)
        if factor.isFinite, factor > 0 { onZoom(factor) }
    }
}
