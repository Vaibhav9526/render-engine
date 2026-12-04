import AppKit
import OREScene
import ORECursor
import ORERender

/// Turns the model's finished beats and the voice's real timing into a live drawing on a transparent overlay.
/// Marks of a beat are spread across that sentence's spoken length (LinePlanner), and the scene clock is re-synchronised
/// to the audio at the start of every sentence, so the pen follows the voice.
@MainActor
final class LiveInk {
    /// The size the model is told to draw in: the screen, scaled down if the renderer's 2048-point limit needs it.
    let canvas: CGSize
    private let screen: NSScreen
    private var window: InkOverlayWindow?
    private var rebuildQueued = false
    private var blanked: Set<Int> = []
    private var lastAdded: Int?
    private let penCursor: PenCursor
    private let screenSize: CGSize
    private var penPath = PenPath(scene: InkScene(width: 1, height: 1, beats: []))
    private var beats: [Int: Beat] = [:]
    private var durations: [Int: Double] = [:]
    private var starts: [Int: Double] = [:]
    private var pace = PaceEstimator()
    private var shown = false
    private var sketch = SketchActivity(scene: InkScene(width: 1, height: 1, beats: []))
    private var currentKind: SketchKind?
    /// Called when the writing sound should change: .pen while a 2D mark is drawn, .marker while the 3D model is sketched in.
    var onActivity: ((SketchKind?) -> Void)?
    var isVisible: Bool { shown && !stopped && window != nil }
    private var stopped = false
    private(set) var lastError: String?

    init(screen: NSScreen) {
        canvas = Self.fit(screen.frame.size)
        self.screen = screen
        penCursor = PenCursor(screen: screen)
        screenSize = screen.frame.size
    }

    static func fit(_ size: CGSize, limit: Double = 2048) -> CGSize {
        let scale = min(1, limit / max(size.width, size.height))
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    /// A beat's marks are complete. `id` is the beat's position in the reply.
    func add(_ id: Int, _ beat: Beat) {
        guard !stopped else { return }
        beats[id] = beat
        lastAdded = id
        scheduleRebuild()
    }

    func lineStarted(_ id: Int, at time: Double) {
        guard !stopped else { return }
        starts[id] = time
    }

    /// The sentence's real spoken length is known: replan its marks against it.
    func lineDuration(_ id: Int, seconds: Double) {
        guard !stopped else { return }
        durations[id] = seconds
        if let beat = beats[id] { pace.observe(beat.say, duration: seconds) }
        scheduleRebuild()
    }

    /// Speech is over: the drawing stays a moment, then clears (nothing stays on the screen).
    func finish(linger: Double = 1.5) {
        DispatchQueue.main.asyncAfter(deadline: .now() + linger) { [weak self] in self?.stop() }
    }

    /// The answer finished speaking. The drawing STAYS on screen until Escape (or the next question); only the pen cursor
    /// and the writing sound stop.
    func speechEnded() {
        penCursor.hide()
        if currentKind != nil { currentKind = nil; onActivity?(nil) }
    }

    /// Clear the drawing with an animation (peel for Escape, rub for a new question).
    func dismiss(_ style: InkOverlayWindow.DismissStyle) {
        guard !stopped, let target = window else { stop(); return }
        stopped = true
        penCursor.hide()
        if currentKind != nil { currentKind = nil; onActivity?(nil) }
        target.dismiss(style) { [self] in
            // `self` is held until the animation ends so the window is not released mid-peel.
            window = nil
        }
    }

    func stop() {
        stopped = true
        if currentKind != nil { currentKind = nil; onActivity?(nil) }
        window?.hide()
        window = nil
        penCursor.hide()
    }

    /// Several events can arrive in one turn of the run loop (a beat and a duration); rebuild the scene once for all of them.
    private func scheduleRebuild() {
        guard !rebuildQueued else { return }
        rebuildQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.rebuildQueued = false
            if !self.stopped { self.rebuild() }
        }
    }

    private var ordered: [(id: Int, beat: Beat)] { beats.sorted { $0.key < $1.key }.map { ($0.key, $0.value) } }

    private func duration(_ id: Int, _ beat: Beat) -> Double { durations[id] ?? pace.estimate(beat.say) }

    private func rebuild() {
        // A reply that draws nothing (a spoken answer) never creates the overlay window.
        guard beats.values.contains(where: { !$0.marks.isEmpty }), let last = ordered.last else { return }
        for attempt in 0..<2 {
            do {
                let scene = makeScene(through: last.id)
                let target: InkOverlayWindow
                if let window { target = window } else { target = InkOverlayWindow(screen: screen); window = target }
                try target.setScene(scene)
                penPath = PenPath(scene: scene)
                sketch = SketchActivity(scene: scene)
                lastError = nil
                if !shown { shown = true; target.show(clock: { [weak self] in self?.tick() ?? 0 }) }
                return
            } catch {
                lastError = "\(error)"
                // One bad part, colour or mark must not blank every later beat: draw the newest beat without its marks.
                guard attempt == 0, let culprit = lastAdded, !blanked.contains(culprit) else { return }
                blanked.insert(culprit)
            }
        }
    }

    private func makeScene(through lastID: Int) -> InkScene {
        // Beats are indexed by id; fill any gap with an empty beat so ids and positions agree.
        var lined: [Beat] = []
        var lengths: [Double] = []
        for id in 0...lastID {
            if let beat = beats[id] {
                lined.append(blanked.contains(id) ? Beat(say: beat.say, marks: []) : beat)
                lengths.append(duration(id, beat))
            } else {
                lined.append(Beat(say: "", marks: []))
                lengths.append(0)
            }
        }
        // A beat with a stage3d mark also sets the 3D stage and the white sheet sized from the model.
        return StageBuilder.inkScene(width: Int(canvas.width), height: Int(canvas.height), beats: lined, lineDurations: lengths)
    }

    /// One display-link frame: the scene time, with the pen cursor moved to where the pen is at that time. The cursor shows
    /// once the first sentence has started and hides with the overlay.
    private func tick() -> Double {
        let time = sceneTime()
        let kind = starts.isEmpty ? nil : sketch.kind(at: time)
        if kind != currentKind { currentKind = kind; onActivity?(kind) }
        guard !stopped, !starts.isEmpty, let pen = penPath.position(at: time) else { return time }
        penCursor.move(to: PenCursor.displayPoint(pen, canvas: canvas, display: screenSize))
        return time
    }

    /// Scene time on the scene's own axis: the planned start of the latest sentence that has begun, plus the real time
    /// since it began.
    private func sceneTime() -> Double {
        guard let k = starts.keys.max(), let start = starts[k] else { return 0 }
        var planned = 0.0
        for id in 0..<k { planned += beats[id].map { duration(id, $0) } ?? 0 }
        return planned + max(0, CACurrentMediaTime() - start)
    }
}
