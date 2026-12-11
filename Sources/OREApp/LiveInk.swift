import AppKit
import OREAgent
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
    private let companion: CompanionCursor
    private var lines: [DrawingLine] = []
    private var drawingID: Int?
    private var releasePen = false
    /// The guide stays at the work until the whole answer is drawn: the last place it worked, the parts already visited and when
    /// the last part appeared. It retracts once, after the final reveal has settled.
    private var guideAt: CGPoint?
    private var guideBeat = -1
    private var seenParts: Set<Int> = []
    private var partAppearedAt: Double?
    private var retracted = false
    private var flightRequestedAt: Double?
    private var finishedID = -1
    private var landedAt: Double?
    private var renderedTime = -0.001
    private var spokenDone = false
    private var finalFrameAt: Double?
    private var beats: [Int: Beat] = [:]
    private var durations: [Int: Double] = [:]
    private var starts: [Int: Double] = [:]
    private var pace = PaceEstimator()
    private var shown = false
    private var sketch = SketchActivity(scene: InkScene(width: 1, height: 1, beats: []))
    private var currentKind: SketchKind?
    /// Called when the writing sound should change: .pen while a 2D mark is drawn, .marker while the 3D model is sketched in.
    var onActivity: ((SketchKind?) -> Void)?
    /// Called once, when the first drawing is put on the screen.
    var onFirstInk: (() -> Void)?
    /// Called with every rebuilt scene (for the sound plan) and with the audio-driven scene clock on every frame.
    var onScene: ((InkScene) -> Void)?
    var onClock: ((Double) -> Void)?
    var isVisible: Bool { shown && !stopped && window != nil }
    private var stopped = false
    private(set) var lastError: String?

    init(screen: NSScreen, companion: CompanionCursor) {
        canvas = Self.fit(screen.frame.size)
        self.screen = screen
        self.companion = companion
    }

    func cursorColorChanged() { scheduleRebuild() }

    static func fit(_ size: CGSize, limit: Double = 2048) -> CGSize {
        let scale = min(1, limit / max(size.width, size.height))
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    /// Real text found on the screenshot (OCR). Marks snap onto it and tags keep off it; the drawing is rebuilt when it arrives.
    private var screenText: [ScreenTextBox] = []
    func setScreenText(_ boxes: [ScreenTextBox]) {
        guard !stopped, !boxes.isEmpty else { return }
        screenText = boxes
        scheduleRebuild()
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

    /// Already-started drawings can finish if travel pushed them past the end of speech.
    func speechEnded() {
        spokenDone = true
    }

    /// Clear the drawing with an animation (peel for Escape, rub for a new question).
    func dismiss(_ style: InkOverlayWindow.DismissStyle) {
        guard !stopped, let target = window else { stop(); return }
        stopped = true
        onClock?(.greatestFiniteMagnitude)
        companion.setTarget(nil)
        if currentKind != nil { currentKind = nil; onActivity?(nil) }
        target.dismiss(style) { [self] in
            // `self` is held until the animation ends so the window is not released mid-peel.
            window = nil
        }
    }

    func stop() {
        stopped = true
        onClock?(.greatestFiniteMagnitude)   // past every sound segment: the effects end with the drawing
        if currentKind != nil { currentKind = nil; onActivity?(nil) }
        window?.hide()
        window = nil
        companion.setTarget(nil)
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

    private func duration(_ id: Int, _ beat: Beat) -> Double {
        durations[id] ?? (beat.say.isEmpty && !beat.marks.isEmpty ? 0.6 : pace.estimate(beat.say))
    }

    private func rebuild() {
        // A reply that draws nothing (a spoken answer) never creates the overlay window.
        guard beats.values.contains(where: { !$0.marks.isEmpty }), let last = ordered.last else { return }
        for attempt in 0..<2 {
            do {
                let scene = makeScene(through: last.id)
                let target: InkOverlayWindow
                if let window { target = window } else { target = InkOverlayWindow(screen: screen); window = target }
                target.stageClock = { [weak self] raw in self?.wallStageElapsed(raw) ?? raw }
                target.backdropLuminance = StageBuilder.backdropLuminance.map { Float($0) }
                target.backdropImage = StageBuilder.backdropTiles?.image
                let built = CACurrentMediaTime()
                try target.setScene(scene)
                FileHandle.standardError.write(Data(String(format: "ink: scene rebuilt in %.0f ms (%d beats)\n", (CACurrentMediaTime() - built) * 1000, scene.beats.count).utf8))
                lines = makeDrawingLines(scene)
                sketch = SketchActivity(scene: scene)
                onScene?(scene)
                lastError = nil
                if !shown { shown = true; target.show(clock: { [weak self] in self?.tick() ?? 0 }); onFirstInk?(); onFirstInk = nil }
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
                let marks = blanked.contains(id) ? [] : ScreenSnap.apply(to: beat.marks, boxes: screenText, display: screen.frame, canvas: canvas)
                lined.append(Beat(say: beat.say, marks: marks))
                lengths.append(duration(id, beat))
            } else {
                lined.append(Beat(say: "", marks: []))
                lengths.append(0)
            }
        }
        // Fix label references (near-miss part names, labels for nothing) without touching any geometry.
        lined = AgentRepair.repair(lined, strictness: ProviderProfile.current.repair).beats
        // A beat with a stage3d mark also sets the 3D stage and the white sheet sized from the model.
        var scene = StageBuilder.inkScene(width: Int(canvas.width), height: Int(canvas.height), beats: lined, lineDurations: lengths)
        scene.busyRects = screenText.filter(\.isLine).map(\.rect)
        scene.guideAccent = companion.colorChoice.accentHex
        scene.guidePaperTint = companion.colorChoice.paperHex
        return scene
    }

    private struct DrawingLine {
        let start: Double
        let duration: Double
        let endOfInk: Double
        let path: PenPath
        let namePills: [Int: NamePillCue]
    }

    private func makeDrawingLines(_ scene: InkScene) -> [DrawingLine] {
        var start = 0.0
        var previousMarks: [CGRect] = []
        let displays = NSScreen.screens.map(\.frame)
        return scene.beats.enumerated().map { id, beat in
            let length = scene.lineDurations?[id] ?? 0
            var beat = beat
            // A screenshot point is already mapped to AppKit global points. Convert it into the
            // pen path's canvas space, including points on another display.
            for index in beat.marks.indices {
                if let point = beat.marks[index].screenLocation {
                    beat.marks[index].at = CGPoint(x: (point.x - screen.frame.minX) * canvas.width / screen.frame.width,
                                                   y: (screen.frame.maxY - point.y) * canvas.height / screen.frame.height)
                }
                if beat.marks[index].kind == "stage3d", scene.stageStart == start, let sheet = scene.stageRect {
                    beat.marks[index].kind = "card"
                    beat.marks[index].rect = sheet
                }
            }
            let local = InkScene(width: scene.width, height: scene.height, beats: [beat], lineDurations: [length])
            let plan = LinePlanner.plan(beat.marks, lineDuration: length)
            var end = plan.marks.map { $0.start + $0.duration }.max() ?? 0
            if scene.stageStart == start, let count = scene.stage?.parts.count, count > 0 {
                end = max(end, 1 + 0.12 * Double(count - 1))
            }
            defer { start += length }
            let namePills = LiveInkNamePills.layout(beat: beat, id: id, canvas: canvas, source: screen.frame,
                                                   displays: displays, busy: scene.busyRects ?? [], otherMarks: previousMarks)
            previousMarks.append(contentsOf: beat.marks.compactMap(LiveInkNamePills.bounds))
            return DrawingLine(start: start, duration: length, endOfInk: min(length, end),
                               path: PenPath(scene: local), namePills: namePills)
        }
    }

    /// Gate the ink clock at a beat's entry while the companion flies. Each rendered beat stays
    /// in order, including when a short spoken line ends before the companion lands.
    private func tick() -> Double {
        let time = clock()
        if !stopped { onClock?(time) }
        return time
    }

    private func clock() -> Double {
        guard !stopped else { return renderedTime }
        let now = CACurrentMediaTime()
        let kind = advanceDrawing(now: now) && !spokenDone ? sketch.kind(at: renderedTime) : nil
        if kind != currentKind { currentKind = kind; onActivity?(kind) }
        // A completed 3D stage keeps moving while the answer card remains on screen.
        let hasUnfinishedCue = ordered.contains { id, beat in
            id > finishedID && (starts[id] != nil || beat.say.isEmpty)
        }
        followRevealedParts(now: now)
        if spokenDone, !hasUnfinishedCue {
            if finalFrameAt == nil { finalFrameAt = now }
            // Retract once, after the last beat, the last part and its grow-in (1.2 s) are all done.
            if !retracted, now - (finalFrameAt ?? now) > 1.2, now - (partAppearedAt ?? 0) > 1.2 {
                retracted = true
                companion.setTarget(nil)
            }
            return renderedTime + max(0, now - (finalFrameAt ?? now))
        }
        return renderedTime
    }

    private func advanceDrawing(now: Double) -> Bool {
        if releasePen {
            releasePen = false
            holdGuide()
            return false
        }
        let nextSpoken = starts.keys.filter { $0 > finishedID }.min()
        let nextSilentCue = ordered.first { id, beat in
            id > finishedID && beat.say.isEmpty && (nextSpoken.map { id < $0 } ?? spokenDone)
        }?.id
        guard let id = nextSilentCue ?? nextSpoken, let beat = beats[id], lines.indices.contains(id) else {
            holdGuide()
            return false
        }
        let line = lines[id]
        if drawingID != id {
            drawingID = id
            flightRequestedAt = now
            landedAt = nil
        }
        // A beat that only labels parts of the 3D model has no stroke to follow. It is paced like a drawn beat, over its sentence, so
        // each label writes in while it is spoken (it used to flash up at once), and the guide follows the pen along the label.
        let labelTexts = beat.marks.filter { $0.kind == "label3d" }.compactMap(\.text)
        if line.path.entry == nil, !labelTexts.isEmpty, !blanked.contains(id) {
            if landedAt == nil { landedAt = now }
            let startedAt = starts[id] ?? landedAt ?? now
            let elapsed = min(line.duration, max(0, now - startedAt))
            renderedTime = max(renderedTime, line.start + min(elapsed, max(0, line.duration - 0.001)))
            if let tip = labelTip(texts: labelTexts, progress: min(1, elapsed / 1.1)) {
                guide(.init(beat: id, entry: tip, tip: tip))
            }
            if elapsed >= min(line.duration, 2.6) {
                finishedID = id
                drawingID = nil
                releasePen = true
                renderedTime = max(renderedTime, line.start + max(0, line.duration - 0.001))
            }
            return true
        }
        guard let entry = line.path.entry, !blanked.contains(id), !beat.marks.isEmpty else {
            renderedTime = max(renderedTime, line.start + max(0, line.duration - 0.001))
            finishedID = id
            drawingID = nil
            holdGuide()
            return false
        }
        let point = screenPoint(entry)
        if landedAt == nil {
            guide(.init(beat: id, entry: point, tip: point))
            guard !companion.isTracking || companion.hasLanded(on: id) else {
                renderedTime = max(renderedTime, line.start - 0.001)
                return false
            }
            landedAt = now
        }
        guard let landedAt else { return false }
        let lineStartedAt = starts[id] ?? flightRequestedAt ?? landedAt
        let remaining = max(0.30, line.duration - (landedAt - lineStartedAt))
        let elapsed = min(line.duration, max(0, (now - landedAt) * line.duration / remaining))
        let localTime = min(elapsed, max(0, line.duration - 0.001))
        renderedTime = max(renderedTime, line.start + localTime)
        if let tip = line.path.position(at: localTime) {
            let pill = line.path.stationaryMarkIndex(at: localTime).flatMap { line.namePills[$0] }
            guide(.init(beat: id, entry: point, tip: screenPoint(tip)), namePill: pill)
        }
        if elapsed >= line.endOfInk {
            finishedID = id
            drawingID = nil
            releasePen = true
            // Preserve the final pose, without allowing a later beat to appear before its own flight.
            renderedTime = max(renderedTime, line.start + max(0, line.duration - 0.001))
        }
        return true
    }


    private var stageWall: CFTimeInterval?
    private var stageRawAtWall = 0.0

    /// Stage seconds for the 3D model. The ink clock is held while the pen flies to the next beat and while a beat waits for its
    /// voice, which froze the model and then made it jump. Once the stage has started it runs on the wall clock.
    private func wallStageElapsed(_ raw: Double) -> Double {
        guard raw > 0 else { stageWall = nil; return raw }
        let now = CACurrentMediaTime()
        if stageWall == nil { stageWall = now; stageRawAtWall = raw }
        return stageRawAtWall + (now - (stageWall ?? now))
    }


    /// Where the pen is placing the first of these labels: first along its leader, from the dot on the part to the label, then
    /// along the text at its baseline. Screen points.
    private func labelTip(texts: [String], progress: Double) -> CGPoint? {
        guard let labels = window?.labelDebug(at: renderedTime + 0.4),
              let label = labels.first(where: { texts.contains($0.text) && $0.alpha > 0.05 }) else { return nil }
        if progress < 0.4 {
            let t = CGFloat(progress / 0.4)
            return screenPoint(CGPoint(x: label.anchor.x + (label.attach.x - label.anchor.x) * t,
                                       y: label.anchor.y + (label.attach.y - label.anchor.y) * t))
        }
        let along = CGFloat((progress - 0.4) / 0.6)
        let x = label.isLeft ? label.rect.maxX - label.rect.width * along : label.rect.minX + label.rect.width * along
        return screenPoint(CGPoint(x: x, y: label.rect.maxY - label.rect.height * 0.15))
    }

    /// Every guide target goes through here, so the guide remembers where it is working.
    private func guide(_ target: CompanionMotion.Target, namePill: NamePillCue? = nil) {
        guideAt = target.tip
        guideBeat = target.beat
        retracted = false
        companion.setTarget(target, namePill: namePill)
    }

    /// Between beats and while the next one is still coming: stay where the work is (same beat, so no new flight).
    private func holdGuide() {
        guard let at = guideAt, !retracted else { return }
        companion.setTarget(.init(beat: guideBeat, entry: at, tip: at))
    }

    /// A 3D part that has just grown in: the guide goes to it and stays with it while it is new.
    private func followRevealedParts(now: Double) {
        guard let points = window?.partPoints(at: renderedTime), !points.isEmpty else { return }
        let fresh = points.keys.filter { !seenParts.contains($0) }.sorted()
        if let newest = fresh.last {
            seenParts.formUnion(fresh)
            partAppearedAt = now
            if let point = points[newest] { guide(.init(beat: 1_000_000 + newest, entry: screenPoint(point), tip: screenPoint(point))) }
        } else if let at = partAppearedAt, now - at < 0.9, guideBeat >= 1_000_000, let point = points[guideBeat - 1_000_000] {
            guide(.init(beat: guideBeat, entry: screenPoint(point), tip: screenPoint(point)))   // ride along while it grows and turns
        }
    }

    private func screenPoint(_ point: CGPoint) -> CGPoint {
        let offset = PenCursor.displayPoint(point, canvas: canvas, display: screen.frame.size)
        return CGPoint(x: screen.frame.minX + offset.x, y: screen.frame.maxY - offset.y)
    }
}
