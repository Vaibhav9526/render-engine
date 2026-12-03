import Foundation
import ORECursor
import QuartzCore
import simd

/// Shared monotonic clock. Audio start events, the display link and the timeline all read this one clock.
public protocol MediaClock: AnyObject {
    func now() -> Double
}

public final class SystemClock: MediaClock {
    public init() {}
    public func now() -> Double { CACurrentMediaTime() }
}

public final class ManualClock: MediaClock {
    public var time: Double = 0
    public init() {}
    public func now() -> Double { time }
}

/// Tunables for fitting strokes into a spoken phrase.
public struct PacingConfig {
    /// Strokes may not start before this long after the phrase starts.
    public var lead = 0.08
    /// Strokes should be finished this long before the phrase ends.
    public var tail = 0.12
    /// Pause between strokes at natural pace.
    public var gap = 0.12
    /// Never slow strokes down by more than this.
    public var maxSlowdown = 1.4
    /// The pause between marks may stretch less than the marks themselves.
    public var maxAdvanceSlowdown = 1.25
    /// Never squeeze strokes by more than this.
    public var minScale = 0.10
    /// Words per second assumed until real timing has been observed.
    public var defaultWordsPerSecond = 2.6
    /// The cursor lingers this long on the very first mark before ink starts.
    public var firstFlightHold = 0.45
    /// Moves shorter than this (canvas units) add no flight hold.
    public var shortMove: Float = 110
    /// Longer moves wait `flightBase + distance * flightPerUnit`, capped at `flightCap`.
    public var flightBase = 0.2
    public var flightPerUnit = 1.0 / 2400.0
    public var flightCap = 0.55

    public init() {}

    public func flightHold(distance: Float?) -> Double {
        GuideFlight.inkHold(distance: distance.map(Double.init), first: firstFlightHold, threshold: Double(shortMove),
                            base: flightBase, perPoint: flightPerUnit, cap: flightCap)
    }
}

/// One cursor trip: it leaves `from` at `depart`, and ink may start once it lands at `arrive`.
public struct CursorLeg {
    public var from: Point
    public var to: Point
    public var depart: Double
    public var arrive: Double
}

public enum CursorPhase {
    case flying(Double)   // 0...1 along the arc
    case drawing(Double)  // pen progress 0...1 of the mark being inked
    case resting
}

public struct CursorState {
    public var beat: Int
    public var mark: Int
    public var phase: CursorPhase
    public var leg: CursorLeg
    public var alpha: Float
}

public struct PlannedMark {
    public var start: Double
    public var duration: Double
    public var natural: Double
    /// How long after this mark starts the next one may start (the reference gives each kind its own, e.g. dots 0.06 s).
    public var advance: Double
    /// The advance at natural pace, set once. The planned `advance` is always derived from this, never from itself,
    /// so refitting on every spoken word cannot compound the scale.
    public var naturalAdvance: Double
    public var started: Bool { start.isFinite }
}

/// Natural pen time for a stroke of the given length (points), before it is fitted to speech.
public func naturalPenDuration(length: Float) -> Double {
    min(max(0.25 + Double(length) / 1400, 0.30), 1.40)
}

/// Cubic Bezier easing with fixed endpoints, solved for y at a given x (CSS-style).
public func cubicBezierEase(_ x: Double, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Double {
    if x <= 0 { return 0 }
    if x >= 1 { return 1 }
    func bez(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let u = 1 - t
        return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
    }
    var lo = 0.0, hi = 1.0, t = x
    for _ in 0..<24 {
        let v = bez(t, x1, x2)
        if abs(v - x) < 1e-5 { break }
        if v < x { lo = t } else { hi = t }
        t = (lo + hi) / 2
    }
    return bez(t, y1, y2)
}

/// Owns when every mark starts and how long it takes. Pure data: no GPU, no audio, so it is unit-testable.
public final class Timeline {
    public private(set) var scene: Scene
    public var pacing: PacingConfig
    public private(set) var plans: [[PlannedMark]]
    private var beatStart: [Double]
    private var beatEnd: [Double]
    private var wordTimes: [[Double]]
    public private(set) var observedWordsPerSecond: Double

    private var centers: [[Point?]]
    public private(set) var legs: [[CursorLeg?]]
    /// Bumped whenever any plan changes, so a renderer can tell a cached frame is stale.
    public private(set) var version = 0

    public init(scene: Scene, naturalDurations: [[Double]], advances: [[Double]] = [], centers: [[Point?]] = [], pacing: PacingConfig = PacingConfig()) {
        self.scene = scene
        self.pacing = pacing
        self.centers = centers
        self.legs = naturalDurations.map { Array(repeating: nil, count: $0.count) }
        self.observedWordsPerSecond = pacing.defaultWordsPerSecond
        self.plans = naturalDurations.enumerated().map { i, row in
            row.enumerated().map { k, d in
                PlannedMark(start: .infinity, duration: d, natural: d, advance: (i < advances.count && k < advances[i].count) ? advances[i][k] : d * 0.7,
                            naturalAdvance: (i < advances.count && k < advances[i].count) ? advances[i][k] : d * 0.7)
            }
        }
        self.beatStart = Array(repeating: .infinity, count: scene.beats.count)
        self.beatEnd = Array(repeating: .infinity, count: scene.beats.count)
        self.wordTimes = Array(repeating: [], count: scene.beats.count)
    }

    /// Add a beat while the scene is already playing (streamed from the model). Returns its index.
    @discardableResult
    public func appendBeat(_ beat: Beat, naturals: [Double], advances: [Double]? = nil, centers newCenters: [Point?]) -> Int {
        scene.beats.append(beat)
        plans.append(naturals.enumerated().map { k, d in
            PlannedMark(start: .infinity, duration: d, natural: d, advance: advances.flatMap { k < $0.count ? $0[k] : nil } ?? d * 0.7,
                        naturalAdvance: advances.flatMap { k < $0.count ? $0[k] : nil } ?? d * 0.7)
        })
        legs.append(Array(repeating: nil, count: naturals.count))
        centers.append(newCenters)
        beatStart.append(.infinity)
        beatEnd.append(.infinity)
        wordTimes.append([])
        version += 1
        return scene.beats.count - 1
    }

    public func estimatedDuration(ofBeat i: Int) -> Double {
        max(0.8, Double(scene.beats[i].words.count) / observedWordsPerSecond)
    }

    /// The phrase has started playing: its strokes may now be scheduled.
    public func beginBeat(_ i: Int, at t: Double) {
        beatStart[i] = t
        beatEnd[i] = t + estimatedDuration(ofBeat: i)
        wordTimes[i] = []
        refit(i, now: t)
    }

    /// The speaker reached word `index`. Re-fits the strokes that have not started yet.
    public func wordSpoken(beat i: Int, index: Int, at t: Double) {
        guard beatStart[i].isFinite else { return }
        if wordTimes[i].count <= index {
            wordTimes[i].append(contentsOf: Array(repeating: t, count: index + 1 - wordTimes[i].count))
        }
        let elapsed = t - beatStart[i]
        if index >= 3, elapsed > 0.2 {
            let observed = Double(index) / elapsed
            observedWordsPerSecond = observedWordsPerSecond * 0.5 + observed * 0.5
            beatEnd[i] = beatStart[i] + Double(scene.beats[i].words.count) / observedWordsPerSecond
        }
        refit(i, now: t)
    }

    /// The phrase finished: pin its end to the real time so late strokes are squeezed in.
    public func endBeat(_ i: Int, at t: Double) {
        guard beatStart[i].isFinite else { return }
        let words = Double(scene.beats[i].words.count)
        let elapsed = t - beatStart[i]
        if elapsed > 0.3, words >= 3 {
            observedWordsPerSecond = observedWordsPerSecond * 0.5 + (words / elapsed) * 0.5
        }
        beatEnd[i] = max(t, beatStart[i] + 0.3)
        refit(i, now: t)
    }

    /// Plan every beat back to back, as if speech ran at the estimated pace. Used offline and by tests.
    @discardableResult
    public func planOffline(startingAt t0: Double = 0, beatGap: Double = 0.35) -> Double {
        var t = t0
        for i in scene.beats.indices {
            beginBeat(i, at: t)
            endBeat(i, at: beatEnd[i])
            t = beatEnd[i] + beatGap
        }
        return t
    }

    public func window(ofBeat i: Int) -> (start: Double, end: Double)? {
        beatStart[i].isFinite ? (beatStart[i], beatEnd[i]) : nil
    }

    private func predictedWordTime(beat i: Int, word k: Int) -> Double {
        if k < wordTimes[i].count { return wordTimes[i][k] }
        let known = wordTimes[i].last ?? beatStart[i]
        let knownIndex = max(wordTimes[i].count - 1, 0)
        return known + Double(k - knownIndex) / observedWordsPerSecond
    }

    /// Fit every mark that has not started yet into the time left in the phrase.
    private func refit(_ i: Int, now: Double) {
        version += 1
        let marks = scene.beats[i].marks
        var cursor = max(now, beatStart[i] + pacing.lead)
        var pending: [Int] = []
        for k in marks.indices {
            if plans[i][k].started, plans[i][k].start <= now {
                cursor = max(cursor, plans[i][k].start + plans[i][k].advance)
            } else {
                pending.append(k)
            }
        }
        guard !pending.isEmpty else { return }

        let end = beatEnd[i] - pacing.tail
        // Time the pending marks need at natural pace: every advance but the last, plus the last mark's own duration.
        let need = pending.dropLast().reduce(0.0) { $0 + plans[i][$1].naturalAdvance } + (pending.last.map { plans[i][$0].natural } ?? 0)

        // The guiding cursor must land on a mark before its ink starts; those holds come out of the phrase's time.
        var pos = chainOrigin(beat: i, before: pending[0])
        var holds: [Double] = []
        for k in pending {
            guard let c = center(i, k) else { holds.append(0); continue }
            holds.append(pacing.flightHold(distance: pos.map { simd_distance($0, c) }))
            pos = c
        }
        let available = max(end - cursor - holds.reduce(0, +), 0.05)
        let ratio = available / max(need, 0.001)
        // Marks may slow down by up to 1.4x but the pauses between them by only 1.25x; both may be squeezed down to minScale.
        let scale = min(max(ratio, pacing.minScale), pacing.maxSlowdown)
        let advanceScale = min(max(ratio, pacing.minScale), pacing.maxAdvanceSlowdown)

        pos = chainOrigin(beat: i, before: pending[0])
        for (n, k) in pending.enumerated() {
            let hold = holds[n]
            if let word = marks[k].atWord {
                cursor = max(cursor, predictedWordTime(beat: i, word: word) - pacing.lead - hold)
            }
            let departAt = cursor
            let start = cursor + hold
            plans[i][k].start = start
            plans[i][k].duration = max(plans[i][k].natural * scale, 0.04)
            if let c = center(i, k) {
                legs[i][k] = CursorLeg(from: pos ?? c + Point(-160, 120), to: c, depart: departAt, arrive: start)
                pos = c
            }
            plans[i][k].advance = plans[i][k].naturalAdvance * advanceScale
            cursor = start + plans[i][k].advance
        }
    }

    private func center(_ i: Int, _ k: Int) -> Point? {
        guard i < centers.count, k < centers[i].count else { return nil }
        return centers[i][k]
    }

    struct GuideStop {
        let id: SIMD2<Int>
        let destination: Point
        let label: String?
    }

    /// Include already-due stops if a word retimed them across a display refresh.
    func guideStops(through time: Double, excluding submitted: Set<SIMD2<Int>>) -> [GuideStop] {
        var stops: [GuideStop] = []
        for beat in plans.indices {
            for mark in plans[beat].indices {
                let id = SIMD2(beat, mark)
                let source = scene.beats[beat].marks[mark]
                guard source.do == "point", !submitted.contains(id),
                      (legs[beat][mark]?.depart ?? plans[beat][mark].start) <= time,
                      let destination = center(beat, mark) else { continue }
                let label = source.text?.trimmingCharacters(in: .whitespacesAndNewlines)
                stops.append(GuideStop(id: id, destination: destination, label: label))
            }
        }
        return stops
    }

    /// Where the cursor stands just before mark `k` of beat `i`: the last earlier mark that has a centre.
    private func chainOrigin(beat i: Int, before k: Int) -> Point? {
        var b = i, m = k - 1
        while b >= 0 {
            while m >= 0 {
                if let c = center(b, m), plans[b][m].started { return c }
                m -= 1
            }
            b -= 1
            if b >= 0 { m = scene.beats[b].marks.count - 1 }
        }
        return nil
    }

    /// True while anything on screen can still change at time `t`: a stroke being inked, a 3D stage (it never
    /// stops turning), or the cursor flying, inking, fading in or fading out. When false the last frame is still correct.
    public func isAnimating(at t: Double, isStage: (Int, Int) -> Bool) -> Bool {
        var lastEnd = 0.0, firstDepart = Double.infinity
        for i in plans.indices {
            for k in plans[i].indices where plans[i][k].started {
                let p = plans[i][k]
                if t >= p.start && isStage(i, k) { return true }
                if t >= p.start && t < p.start + p.duration { return true }
                lastEnd = max(lastEnd, p.start + p.duration)
                if let leg = legs[i][k] {
                    if t >= leg.depart && t < leg.arrive { return true }
                    firstDepart = min(firstDepart, leg.depart)
                }
            }
        }
        guard firstDepart.isFinite else { return false }
        if t >= firstDepart && t < firstDepart + 0.15 { return true }      // cursor fading in
        return t > lastEnd + 1.0 && t < lastEnd + 1.6 + 0.05                // cursor fading out
    }

    /// Draw everything that never got to start (an audio event was lost, or the voice failed). Pending marks start one
    /// after another from `t`, at half their natural pace, so no mark is ever left invisible.
    public func flushPending(at t: Double) {
        var cursor = t
        for i in plans.indices {
            for k in plans[i].indices where !plans[i][k].started {
                plans[i][k].start = cursor
                plans[i][k].duration = max(plans[i][k].natural * 0.5, 0.04)
                if let destination = center(i, k) {
                    legs[i][k] = CursorLeg(from: destination, to: destination, depart: cursor, arrive: cursor)
                }
                cursor += plans[i][k].duration + 0.05
            }
        }
        version += 1
    }

    /// Cursor flights that begin in `(from, to]` and last at least `minimum` seconds. Drives the whoosh.
    public func flightsDeparting(after from: Double, through to: Double, minimum: Double = 0.2) -> [Double] {
        var out: [Double] = []
        for row in legs { for leg in row.compactMap({ $0 }) where leg.depart > from && leg.depart <= to && leg.arrive - leg.depart >= minimum {
            out.append(leg.arrive - leg.depart)
        } }
        return out
    }

    /// Marks whose ink starts in `(from, to]`, with their planned duration. Drives pen sounds.
    public func marksStarting(after from: Double, through to: Double) -> [(beat: Int, mark: Int, duration: Double)] {
        var out: [(Int, Int, Double)] = []
        for i in plans.indices {
            for k in plans[i].indices where plans[i][k].started && plans[i][k].start > from && plans[i][k].start <= to {
                out.append((i, k, plans[i][k].duration))
            }
        }
        return out
    }

    /// The cursor's state at session time `t`, or nil before it first appears.
    public func cursorState(at t: Double) -> CursorState? {
        var found: (Int, Int, CursorLeg)?
        var lastEnd = 0.0
        for i in legs.indices {
            for k in legs[i].indices {
                guard let leg = legs[i][k], plans[i][k].started else { continue }
                lastEnd = max(lastEnd, plans[i][k].start + plans[i][k].duration)
                if leg.depart <= t { found = (i, k, leg) }
            }
        }
        guard let (i, k, leg) = found else { return nil }
        let p = plans[i][k]
        let phase: CursorPhase
        if t < leg.arrive {
            phase = .flying(min(max((t - leg.depart) / max(leg.arrive - leg.depart, 1e-6), 0), 1))
        } else if t < p.start + p.duration {
            phase = .drawing(progress(beat: i, mark: k, at: t) ?? 0)
        } else {
            phase = .resting
        }
        var alpha: Float = 1
        let firstDepart = legs.lazy.flatMap { $0 }.compactMap { $0 }.first?.depart ?? 0
        alpha = Float(min(max((t - firstDepart) / 0.15, 0), 1))
        if t > lastEnd + 1.0 { alpha *= Float(max(1 - (t - lastEnd - 1.0) / 0.6, 0)) }
        return CursorState(beat: i, mark: k, phase: phase, leg: leg, alpha: alpha)
    }

    /// 0...1 pen progress of a mark at session time `t`, or nil if it has not started.
    public func progress(beat i: Int, mark k: Int, at t: Double) -> Double? {
        let p = plans[i][k]
        guard p.started, t >= p.start else { return nil }
        let raw = min((t - p.start) / p.duration, 1)
        return cubicBezierEase(raw, 0.35, 0.2, 0.55, 0.95)
    }
}
