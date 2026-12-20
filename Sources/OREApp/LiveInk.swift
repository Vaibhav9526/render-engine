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
    var reviewSubject: String?
    private var review: Task<Void, Never>?
    private var displayFeed: ReviewDisplay?

    private var startingFeed: Task<Void, Never>?

    // Start alongside transcription so the first request and the model reviews share one stream.
    func startDisplayFeed() {
        guard SarvamPrivacy.sendScreenshots(), displayFeed == nil, !stopped, !spokenDone else { return }
        let feed = ReviewDisplay()
        displayFeed = feed
        startingFeed = Task { [screen] in
            do { try await feed.start(screen) }
            catch { feed.stop() }
        }
    }

    func currentDisplay() async -> CapturedDisplay? {
        let frame = screen.frame
        return await displayFeed?.frame { try? CapturedDisplay.write($0, frame: frame) }
    }

    func stopDisplayFeed() {
        startingFeed?.cancel()
        startingFeed = nil
        displayFeed?.stop()
        displayFeed = nil
    }

    private func stopReview() {
        review?.cancel()
        stopDisplayFeed()
    }
    private var latestStage: StageScene?
    private var fixes: [(index: Int, position: SIMD3<Float>?, original: [StagePart])] = []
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
    private var queuedParts: [Int] = []
    private var visitingPart: Int?
    private var partVisitStarted: Double?
    private var guideStageOrigin: Double?
    private var guideLastGrowth = 0.0
    private var guideLabelCues: [GuideLabelCue] = []
    private var guideWriting = false
    private enum GuideCue {
        static let label = 100_000
        static let part = 1_000_000
    }

    private struct GuideLabelCue {
        let index: Int
        let requested: Double
        let part: Int?
        let text: String
        let glyphEdges: [Float]?
    }
    private var partAppearedAt: Double?
    private var retracted = false
    private var finishedID = -1
    private var landedAt: Double?
    private var renderedTime = -0.001
    private var spokenDone = false
    private var finalFrameAt: Double?
    private var beats: [Int: Beat] = [:]
    private var durations: [Int: Double] = [:]
    private var skippedSpeech: Set<Int> = []
    private var positions: [Int: Double] = [:]
    private var completed: Set<Int> = []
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
    /// A beat's drawing has landed on screen (or it has nothing to draw): its sentence may be spoken now. Picture first, then voice.
    var onBeatVisible: ((Int) -> Void)?
    private var announced: Set<Int> = []
    private func announce(_ id: Int) {
        guard announced.insert(id).inserted else { return }
        FileHandle.standardError.write(Data(String(format: "ink: beat %d drawing visible %.2f\n", id, CACurrentMediaTime()).utf8))
        onBeatVisible?(id)
    }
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
        ordered = beats.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        lastAdded = id
        if beat.marks.isEmpty { announce(id) }
        // After the first frame a spoken beat waits for audio anyway. Build once when both halves arrive.
        if !shown || beat.say.isEmpty || durations[id] != nil || starts[id] != nil { scheduleRebuild() }
    }

    func lineSkipped(_ id: Int) {
        skippedSpeech.insert(id)
        durations[id] = 0.6
        scheduleRebuild()
    }

    func playback(_ id: Int, position: Double, finished: Bool) {
        positions[id] = max(positions[id] ?? 0, position)
        if finished { completed.insert(id) }
    }

    func lineStarted(_ id: Int, at time: Double) {
        guard !stopped else { return }
        starts[id] = time
        if !lines.indices.contains(id) { scheduleRebuild() }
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
        stopReview()
        spokenDone = true
    }

    /// Clear the drawing with an animation (peel for Escape, rub for a new question).
    func dismiss(_ style: InkOverlayWindow.DismissStyle) {
        guard !stopped, let target = window else { stop(); return }
        stopReview()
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
        stopReview()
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

    private var ordered: [(id: Int, beat: Beat)] = []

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
                target.backdropLuminance = StageBuilder.backdropLuminance.map { Float($0) }
                target.backdropImage = StageBuilder.backdropTiles?.image
                let built = CACurrentMediaTime()
                try target.setScene(scene)
                FileHandle.standardError.write(Data(String(format: "ink: scene rebuilt in %.0f ms (%d beats) at %.2f\n", (CACurrentMediaTime() - built) * 1000, scene.beats.count, CACurrentMediaTime()).utf8))
                lines = makeDrawingLines(scene)
                makeGuideLabelCues(scene)
                sketch = SketchActivity(scene: scene)
                onScene?(scene)
                if reviewSubject != nil {
                    latestStage = scene.stage.map(reviewGeometry)
                    if review == nil, scene.stage != nil, !spokenDone {
                        review = Task { [weak self] in await self?.reviewBuild() }
                    }
                }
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
        if var stage = scene.stage, !fixes.isEmpty {
            for fix in fixes where reviewGeometry(stage).parts.starts(with: fix.original) {
                stage.parts[fix.index].pos = fix.position
            }
            scene.stage = stage
        }
        scene.busyRects = screenText.filter(\.isLine).map(\.rect)
        scene.guideAccent = companion.colorChoice.accentHex
        scene.guidePaperTint = companion.colorChoice.paperHex
        return scene
    }

    // Narration can revise reveal times without changing the geometry under review.
    private func reviewGeometry(_ stage: StageScene) -> StageScene {
        var result = stage
        for i in result.parts.indices where (result.parts[i].appearAt ?? 0) < 1e6 {
            result.parts[i].appearAt = 0
        }
        return result
    }

    // Sample the newest build, never queue obsolete frames behind an in-flight request.
    private func reviewBuild() async {
        guard let subject = reviewSubject else { return }
        defer { stopDisplayFeed() }
        let start = ContinuousClock.now
        var next = start + .milliseconds(750)
        while !Task.isCancelled {
            do {
                try await Task.sleep(until: next, clock: .continuous)
                let now = ContinuousClock.now
                next = now + .seconds(2)
                guard !stopped, !spokenDone else { return }
                guard let stage = latestStage else { continue }
                let elapsed = start.duration(to: now).components.seconds
                guard stage.parts.count >= 2 else { continue }
                let png = try await Task.detached(priority: .utility) {
                    var preview = stage
                    preview.width = 512
                    preview.height = 512
                    preview.rect = nil
                    preview.emitters = nil
                    return try StageSchedule.$preview.withValue(preview.parts.map(\.appearAt)) {
                        try StageRenderer(scene: preview).png(at: 3 + Double(elapsed), background: "#eceff3")
                    }
                }.value
                try Task.checkCancellation()
                let display = await displayFeed?.frame { GeminiImage.prepare(frame: $0) }
                try Task.checkCancellation()
                guard latestStage?.parts == stage.parts,
                      let joint = try await SarvamProvider.inspectModel(stage, png: png, question: subject, display: display)
                else { continue }
                try Task.checkCancellation()
                let corrected = await Task.detached(priority: .utility) { () -> StageScene? in
                    var current = stage
                    return StageSeating.closeGap(joint, in: &current) ? current : nil
                }.value
                try Task.checkCancellation()
                guard let corrected, latestStage?.parts == stage.parts else { continue }
                let index = joint.move - 1
                fixes.append((index, corrected.parts[index].pos, stage.parts))
                scheduleRebuild()
            } catch is CancellationError { return }
            catch SarvamError.network, SarvamError.server, SarvamError.timeout, is URLError {
                // Resume with a fresh frame after a transient outage.
                next = .now + .seconds(5)
            } catch {
                FileHandle.standardError.write(Data("ink: model check unavailable, keeping current geometry\n".utf8))
                return
            }
        }
    }

    private struct DrawingLine {
        let start: Double
        let duration: Double
        let path: PenPath
        let namePills: [Int: NamePillCue]
    }

    private func makeDrawingLines(_ scene: InkScene) -> [DrawingLine] {
        var start = 0.0
        var firstMark = 0
        let routes = window?.penRoutes ?? [:]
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
            }
            let local = InkScene(width: scene.width, height: scene.height, beats: [beat], lineDurations: [length])
            defer { start += length; firstMark += beat.marks.count }
            let namePills = LiveInkNamePills.layout(beat: beat, id: id, canvas: canvas, source: screen.frame,
                                                   displays: displays, busy: scene.busyRects ?? [], otherMarks: previousMarks)
            previousMarks.append(contentsOf: beat.marks.compactMap(LiveInkNamePills.bounds))
            return DrawingLine(start: start, duration: length,
                               path: PenPath(scene: local, renderedRoutes: routes, firstMark: firstMark), namePills: namePills)
        }
    }

    private func makeGuideLabelCues(_ scene: InkScene) {
        guideStageOrigin = scene.stage == nil ? nil : scene.stageStart
        guideLastGrowth = scene.stage.map { stage in
            stage.parts.indices.filter { (stage.parts[$0].appearAt ?? 0) < 1e6 }.map(StageEntry.partGrown).max() ?? 0
        } ?? 0
        guideLabelCues = ((try? InkTimeline.plan(scene)) ?? []).compactMap { entry in
            let mark = entry.mark
            guard mark.kind == "label3d", mark.style != "chip", let title = mark.text, !title.isEmpty else { return nil }
            let text = String(title.prefix(60))
            let size = min(max(mark.size ?? 20, 8), 48)
            return GuideLabelCue(index: entry.placement.index, requested: entry.placement.start, part: mark.partID, text: text,
                                 glyphEdges: LabelWriteOn.glyphEdges(text: text, fontName: LabelWriteOn.labelFontName, size: size))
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
        guideWriting = false
        let kind = advanceDrawing(now: now) && !spokenDone ? sketch.kind(at: renderedTime) : nil
        if kind != currentKind { currentKind = kind; onActivity?(kind) }
        let hasUnfinishedCue = ordered.contains { id, beat in
            id > finishedID && (starts[id] != nil || beat.say.isEmpty)
        }
        if spokenDone, !hasUnfinishedCue, finalFrameAt == nil { finalFrameAt = now }
        let time = renderedTime + max(0, now - (finalFrameAt ?? now))
        followRevealedParts(now: now, time: time)
        if !retracted, guideAt != nil, let finalFrameAt, now - finalFrameAt > 0.45,
           !guideWriting, queuedParts.isEmpty, visitingPart == nil,
           now - (partAppearedAt ?? 0) > 0.72, time >= guideRevealEnd {
            retracted = true
            companion.setTarget(nil)
        }
        return time
    }

    private func advanceDrawing(now: Double) -> Bool {
        if releasePen {
            releasePen = false
            holdGuide()
            return false
        }
        // The next spoken beat is drawn once its audio is ready (its length is known or it already plays); its voice then waits for
        // the drawing to land (`announce`), so the picture comes first.
        // The first guide flight can overlap synthesis. Ink still follows the playback clock.
        let nextSpoken = ordered.first { $0.id > finishedID && !$0.beat.say.isEmpty }
            .flatMap { finishedID == -1 || starts[$0.id] != nil || durations[$0.id] != nil ? $0.id : nil }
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
            landedAt = nil
        }
        let entry = blanked.contains(id) ? nil : line.path.entry.map(screenPoint)
        if landedAt == nil {
            if let point = entry {
                guideWriting = true
                guide(.init(beat: id, entry: point, tip: point, precise: true))
                guard !companion.isTracking || companion.hasLanded(on: id) else { return false }
            }
            landedAt = now
            announce(id)
        }

        // Keep the current beat through its last audible sample, including rests and buffer stalls.
        let voiced = !beat.say.isEmpty && !skippedSpeech.contains(id)
        if voiced && starts[id] == nil && !spokenDone { guideWriting = entry != nil; return false }
        let elapsed: Double
        if voiced && (completed.contains(id) || spokenDone) {
            elapsed = line.duration
        } else if voiced, let position = positions[id] {
            elapsed = min(position, max(0, line.duration - 0.001))
        } else {
            // Silent marks and live providers without per-line PCM timestamps use their cue clock.
            elapsed = max(0, now - (starts[id] ?? landedAt ?? now))
        }
        let localTime = min(elapsed, max(0, line.duration - 0.001))
        renderedTime = max(renderedTime, line.start + localTime)
        if let point = entry, let tip = line.path.position(at: localTime) {
            guideWriting = true
            let pill = line.path.stationaryMarkIndex(at: localTime).flatMap { line.namePills[$0] }
            guide(.init(beat: id, entry: point, tip: screenPoint(tip), precise: true), namePill: pill)
        }
        if elapsed >= line.duration {
            finishedID = id
            drawingID = nil
            releasePen = entry != nil
        }
        return true
    }

    private func labelStart(_ cue: GuideLabelCue) -> Double {
        guard let start = guideStageOrigin else { return cue.requested }
        return StageEntry.labelStart(requested: cue.requested, stageOrigin: start, partID: cue.part)
    }

    private var guideRevealEnd: Double {
        let labels = guideLabelCues.map { labelStart($0) + LabelWriteOn.duration(characters: $0.text.count) }
        let lastPart = guideStageOrigin.map { $0 + guideLastGrowth } ?? 0
        return max(lastPart, labels.max() ?? 0)
    }

    /// Use the renderer's plan and current layout, so moving anchors and proportional glyph widths stay in sync.
    private func labelTip(at time: Double) -> CompanionMotion.Target? {
        let active = guideLabelCues.filter { cue in
            let elapsed = time - labelStart(cue)
            return elapsed >= 0 && elapsed <= max(LabelWriteOn.leaderDuration, LabelWriteOn.duration(characters: cue.text.count))
        }
        guard !active.isEmpty, let labels = window?.labelDebug(at: time) else { return nil }
        for cue in active.reversed() {
            guard let label = labels.first(where: { $0.text == cue.text && $0.part == (cue.part ?? -1) && $0.alpha > 0 }) else { continue }
            let write = LabelWriteOn.state(elapsed: time - labelStart(cue), characters: cue.text.count)
            let tip = GuideInkTip.position(anchor: label.anchor, attach: label.attach, rect: label.rect,
                                           leaderProgress: Double(write.leaderProgress), visibleCharacters: write.visibleCharacters,
                                           characterCount: cue.text.count, glyphEdges: cue.glyphEdges)
            let point = screenPoint(tip)
            return .init(beat: GuideCue.label + cue.index, entry: point, tip: point, precise: true)
        }
        return nil
    }

    private func guide(_ target: CompanionMotion.Target, namePill: NamePillCue? = nil) {
        guard !retracted else { return }
        guideAt = target.tip
        guideBeat = target.beat
        companion.setTarget(target, namePill: namePill)
    }

    private func holdGuide() {
        guard let at = guideAt, !retracted else { return }
        companion.setTarget(.init(beat: guideBeat, entry: at, tip: at, precise: true))
    }

    /// Queue simultaneous reveals individually. Ink takes precedence over a visit, and a visit resumes afterwards.
    private func followRevealedParts(now: Double, time: Double) {
        guard !retracted else { return }
        let points: [Int: CGPoint]
        if let origin = guideStageOrigin, time > origin {
            points = window?.partPoints(at: time) ?? [:]
        } else {
            points = [:]
        }
        let fresh = points.keys.filter { !seenParts.contains($0) }.sorted()
        if !fresh.isEmpty {
            seenParts.formUnion(fresh)
            queuedParts += fresh
            partAppearedAt = now
        }
        if let label = labelTip(at: time) {
            guideWriting = true
            guide(label)
            partVisitStarted = nil
            return
        }
        if guideWriting {
            partVisitStarted = nil
            return
        }
        if let cue = guideLabelCues.first(where: { cue in
            let wait = labelStart(cue) - time
            return wait > 0 && wait <= 0.32 && cue.part.flatMap { points[$0] } != nil
        }), let anchor = cue.part.flatMap({ points[$0] }) {
            let point = screenPoint(anchor)
            guide(.init(beat: GuideCue.label + cue.index, entry: point, tip: point, precise: true))
            partVisitStarted = nil
            return
        }
        if let part = visitingPart, companion.hasLanded(on: GuideCue.part + part) || !companion.isTracking {
            if partVisitStarted == nil { partVisitStarted = now }
            if now - (partVisitStarted ?? now) >= 0.14 {
                visitingPart = nil
                partVisitStarted = nil
            }
        }
        while visitingPart == nil, !queuedParts.isEmpty {
            let part = queuedParts.removeFirst()
            if points[part] != nil { visitingPart = part }
        }
        guard let part = visitingPart else { return }
        guard let anchor = points[part] else {
            visitingPart = nil
            partVisitStarted = nil
            return
        }
        let point = screenPoint(anchor)
        guide(.init(beat: GuideCue.part + part, entry: point, tip: point, precise: true))
    }

    private func screenPoint(_ point: CGPoint) -> CGPoint {
        let offset = PenCursor.displayPoint(point, canvas: canvas, display: screen.frame.size)
        return CGPoint(x: screen.frame.minX + offset.x, y: screen.frame.maxY - offset.y)
    }
}
