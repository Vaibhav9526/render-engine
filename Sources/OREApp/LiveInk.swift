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
    private let window: InkOverlayWindow
    private let penCursor: PenCursor
    private let screenSize: CGSize
    private var penPath = PenPath(scene: InkScene(width: 1, height: 1, beats: []))
    private var beats: [Int: Beat] = [:]
    private var durations: [Int: Double] = [:]
    private var starts: [Int: Double] = [:]
    private var pace = PaceEstimator()
    private var shown = false
    private var stopped = false
    private(set) var lastError: String?

    init(screen: NSScreen) {
        canvas = Self.fit(screen.frame.size)
        window = InkOverlayWindow(screen: screen)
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
        rebuild()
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
        rebuild()
    }

    /// Speech is over: the drawing stays a moment, then clears (nothing stays on the screen).
    func finish(linger: Double = 1.5) {
        DispatchQueue.main.asyncAfter(deadline: .now() + linger) { [weak self] in self?.stop() }
    }

    func stop() {
        stopped = true
        window.hide()
        penCursor.hide()
    }

    private var ordered: [(id: Int, beat: Beat)] { beats.sorted { $0.key < $1.key }.map { ($0.key, $0.value) } }

    private func duration(_ id: Int, _ beat: Beat) -> Double { durations[id] ?? pace.estimate(beat.say) }

    private func rebuild() {
        let list = ordered
        guard let last = list.last else { return }
        // Beats are indexed by id; fill any gap with an empty beat so ids and positions agree.
        var lined: [Beat] = []
        var lengths: [Double] = []
        for id in 0...last.id {
            if let beat = beats[id] { lined.append(beat); lengths.append(duration(id, beat)) }
            else { lined.append(Beat(say: "", marks: [])); lengths.append(0) }
        }
        let scene = InkScene(width: Int(canvas.width), height: Int(canvas.height), beats: lined, lineDurations: lengths)
        do {
            try window.setScene(scene)
            penPath = PenPath(scene: scene)
            lastError = nil
            if !shown { shown = true; window.show(clock: { [weak self] in self?.tick() ?? 0 }) }
        } catch {
            lastError = "\(error)"
        }
    }

    /// One display-link frame: the scene time, with the pen cursor moved to where the pen is at that time. The cursor shows
    /// once the first sentence has started and hides with the overlay.
    private func tick() -> Double {
        let time = sceneTime()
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
