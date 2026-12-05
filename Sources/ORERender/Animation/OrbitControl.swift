import Foundation

/// The camera offset the person has asked for with the mouse, on top of the authored or turntable camera. It is what the stage
/// renderer reads each frame. `identity` leaves the camera exactly as authored.
public struct StageUserView: Equatable {
    /// Extra yaw and pitch in radians (pitch positive looks from higher up) and a zoom factor (above 1 is closer).
    public var yaw: Float
    public var pitch: Float
    public var zoom: Float
    /// The time the automatic camera (turntable or sway) is at. Nil follows the stage clock. While the person holds the model the
    /// automatic camera is paused, so this stops advancing and later continues from the same place.
    public var autoTime: Float?

    public static let identity = StageUserView(yaw: 0, pitch: 0, zoom: 1, autoTime: nil)

    public init(yaw: Float = 0, pitch: Float = 0, zoom: Float = 1, autoTime: Float? = nil) {
        self.yaw = yaw; self.pitch = pitch; self.zoom = zoom; self.autoTime = autoTime
    }

    var isIdentity: Bool { abs(yaw) < 1e-5 && abs(pitch) < 1e-5 && abs(zoom - 1) < 1e-5 }
}

/// The state machine behind dragging a 3D model: yaw and pitch from drag deltas (pitch clamped), zoom from scroll or pinch, a short
/// decaying spin on release, a double-click reset, and the pause and smooth resume of the automatic turntable. Pure: no AppKit, no
/// clock of its own. Callers pass wall-clock seconds (`now`) and the stage clock.
public struct OrbitControl: Equatable {
    public static let pitchLimit: Float = 80 * .pi / 180
    public static let zoomRange: ClosedRange<Float> = 0.6...2.5
    /// The turntable waits this long after the last touch, then speeds back up over `resumeRamp` (smoothstep).
    public static let resumeDelay = 2.0
    public static let resumeRamp = 1.0
    /// Release velocity decays as exp(-inertiaDecay * t); below `restSpeed` rad/s it stops.
    public static let inertiaDecay: Float = 3.2
    public static let restSpeed: Float = 0.02
    public static let maxSpeed: Float = 12
    /// The double-click reset eases with this time constant.
    public static let resetTime: Float = 0.12
    /// Zoom changes ease with this time constant so a notchy scroll wheel looks smooth.
    public static let zoomTime: Float = 0.07

    public private(set) var yaw: Float = 0
    public private(set) var pitch: Float = 0
    public private(set) var zoom: Float = 1
    public private(set) var yawVelocity: Float = 0
    public private(set) var pitchVelocity: Float = 0
    public private(set) var isDragging = false
    public private(set) var isResetting = false
    private var zoomGoal: Float = 1
    private var lastTouch: Double?
    private var lastDragSample: Double?
    private var lastNow: Double?
    private var lastStage: Double?
    private var paused: Double = 0

    public init() {}

    /// True when the person has moved the camera away from the authored one.
    public var isActive: Bool { isDragging || abs(yaw) > 1e-4 || abs(pitch) > 1e-4 || abs(zoom - 1) > 1e-4 || abs(zoomGoal - 1) > 1e-4 }

    // MARK: Input

    public mutating func beginDrag(now: Double) {
        guard now.isFinite else { return }
        isDragging = true
        isResetting = false
        yawVelocity = 0
        pitchVelocity = 0
        lastTouch = now
        lastDragSample = now
    }

    /// Drag deltas in radians (already scaled from points by the caller).
    public mutating func drag(yaw dYaw: Float, pitch dPitch: Float, now: Double) {
        guard isDragging, now.isFinite, dYaw.isFinite, dPitch.isFinite else { return }
        let dt = Float(max(1.0 / 240, min(0.1, now - (lastDragSample ?? now))))
        yaw = Self.wrap(yaw + dYaw)
        pitch = min(max(pitch + dPitch, -Self.pitchLimit), Self.pitchLimit)
        let blend: Float = 0.55
        yawVelocity += (min(max(dYaw / dt, -Self.maxSpeed), Self.maxSpeed) - yawVelocity) * blend
        pitchVelocity += (min(max(dPitch / dt, -Self.maxSpeed), Self.maxSpeed) - pitchVelocity) * blend
        lastDragSample = now
        lastTouch = now
    }

    /// Release. A drag that stopped before the button went up has no spin.
    public mutating func endDrag(now: Double) {
        guard isDragging, now.isFinite else { return }
        isDragging = false
        if now - (lastDragSample ?? now) > 0.08 { yawVelocity = 0; pitchVelocity = 0 }
        lastTouch = now
    }

    /// Scroll or pinch: multiply the zoom (factor above 1 zooms in).
    public mutating func zoom(by factor: Float, now: Double) {
        guard factor.isFinite, factor > 0, now.isFinite else { return }
        zoomGoal = min(max(zoomGoal * factor, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        lastTouch = now
        isResetting = false
    }

    /// Double-click: ease back to the authored view (the turntable then resumes as usual).
    public mutating func reset(now: Double) {
        guard now.isFinite else { return }
        isDragging = false
        isResetting = true
        yawVelocity = 0
        pitchVelocity = 0
        zoomGoal = 1
        lastTouch = now
    }

    // MARK: Time

    /// Weight of the automatic camera right now: 1 untouched, 0 while the person holds or spins the model, then smoothly back to 1.
    public func autoWeight(now: Double) -> Float {
        guard let lastTouch else { return 1 }
        if isDragging { return 0 }
        let t = Float((now - lastTouch - Self.resumeDelay) / Self.resumeRamp)
        let c = min(max(t, 0), 1)
        return c * c * (3 - 2 * c)
    }

    /// Advances by wall time `now` and stage time `stageTime`; returns the view for this frame. The automatic camera's clock
    /// advances only by the weighted share of the stage time, so it resumes from exactly where it was paused (no jump).
    @discardableResult
    public mutating func update(now: Double, stageTime: Double) -> StageUserView {
        guard now.isFinite, stageTime.isFinite else { return view(stageTime: stageTime.isFinite ? stageTime : 0) }
        let dt = Float(max(0, min(0.1, now - (lastNow ?? now))))
        let dStage = max(0, min(0.25, stageTime - (lastStage ?? stageTime)))
        paused += dStage * Double(1 - autoWeight(now: now))
        lastNow = now
        lastStage = stageTime
        if dt > 0 { step(dt) }
        return view(stageTime: stageTime)
    }

    public func view(stageTime: Double) -> StageUserView {
        guard lastTouch != nil else { return StageUserView(yaw: yaw, pitch: pitch, zoom: zoom, autoTime: nil) }
        return StageUserView(yaw: yaw, pitch: pitch, zoom: zoom, autoTime: Float(max(0, stageTime - paused)))
    }

    // MARK: Internals

    private mutating func step(_ dt: Float) {
        if isResetting {
            let k = 1 - exp(-dt / Self.resetTime)
            yaw = Self.wrap(yaw)
            yaw -= yaw * k
            pitch -= pitch * k
            if abs(yaw) < 1e-3, abs(pitch) < 1e-3 { yaw = 0; pitch = 0; isResetting = false }
        } else if !isDragging {
            if abs(yawVelocity) > Self.restSpeed || abs(pitchVelocity) > Self.restSpeed {
                let decay = exp(-Self.inertiaDecay * dt)
                // Exact integral of an exponentially decaying velocity over dt.
                let travel = (1 - decay) / Self.inertiaDecay
                yaw = Self.wrap(yaw + yawVelocity * travel)
                pitch = min(max(pitch + pitchVelocity * travel, -Self.pitchLimit), Self.pitchLimit)
                yawVelocity *= decay
                pitchVelocity *= decay
                if abs(pitch) >= Self.pitchLimit { pitchVelocity = 0 }
            } else {
                yawVelocity = 0
                pitchVelocity = 0
            }
        }
        let z = 1 - exp(-dt / Self.zoomTime)
        zoom += (zoomGoal - zoom) * z
        zoom = min(max(zoom, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        if abs(zoom - zoomGoal) < 1e-4 { zoom = zoomGoal }
    }

    /// Wraps an angle into (-pi, pi].
    static func wrap(_ angle: Float) -> Float {
        guard angle.isFinite else { return 0 }
        var a = angle.truncatingRemainder(dividingBy: 2 * .pi)
        if a > .pi { a -= 2 * .pi } else if a <= -.pi { a += 2 * .pi }
        return a
    }
}

/// Where the overlay window should take mouse events: only over the 3D card, only while it is shown.
public enum OrbitHitTest {
    /// `card` is the 3D sheet in top-left canvas points; `canvas` is the drawing size and `window` the overlay size in points.
    /// `mouse` is in window points, bottom-left (AppKit). Returns true when the mouse is over the card.
    public static func accepts(mouse: CGPoint, card: CGRect?, canvas: CGSize, window: CGSize, slop: CGFloat = 0) -> Bool {
        guard let card, canvas.width > 0, canvas.height > 0, window.width > 0, window.height > 0,
              mouse.x.isFinite, mouse.y.isFinite else { return false }
        let sx = window.width / canvas.width, sy = window.height / canvas.height
        let x = mouse.x / sx
        let y = (window.height - mouse.y) / sy
        return card.insetBy(dx: -slop, dy: -slop).contains(CGPoint(x: x, y: y))
    }
}
