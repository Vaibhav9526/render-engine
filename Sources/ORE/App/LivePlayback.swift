import AppKit
import Metal

/// Plays a scene whose beats arrive over time: the overlay appears with the first beat and later beats are
/// compiled, prepared and queued behind it while it is already speaking and drawing.
public final class LivePlayback {
    private let device: MTLDevice
    private let clock: MediaClock
    private let sounds: SoundPlayer?
    private let speech: SpeechProvider
    private let compiled: CompiledScene
    private let timeline: Timeline
    private let renderer: Renderer
    private let overlay: OverlayWindow
    private let director: Director
    private let caption: CaptionWindow?
    private var started = false
    public private(set) var beatCount = 0
    /// Fires with each word as it is spoken (drives the mascot's mouth).
    public var onWord: ((String) -> Void)?
    /// Problems the playback had to work around (audio that never started, an output that died).
    public var onNotice: ((String) -> Void)? { didSet { director.onNotice = onNotice } }
    /// Fires once everything has been drawn and spoken (after a short linger).
    public var onFinish: (() -> Void)?

    public init(device: MTLDevice, screen: NSScreen, canvas: SIMD2<Float>, clock: MediaClock, speech: SpeechProvider,
                sounds: SoundPlayer?, captions: Bool = true) throws {
        self.device = device
        self.clock = clock
        self.speech = speech
        self.sounds = sounds
        compiled = CompiledScene(Scene(canvas: [Double(canvas.x), Double(canvas.y)], beats: []))
        timeline = compiled.makeTimeline()
        renderer = try Renderer(device: device, compiled: compiled, timeline: timeline)
        try renderer.prepare(scale: Float(screen.backingScaleFactor))
        overlay = OverlayWindow(screen: screen, renderer: renderer, clock: clock)
        overlay.sounds = sounds
        director = Director(timeline: timeline, clock: clock, speech: speech, streaming: true)
        caption = captions ? CaptionWindow(screen: screen) : nil
        director.onCaption = { [weak self, weak caption] text, word in
            caption?.update(text: text, spokenWords: word, force: word < 0)
            if word >= 0 {
                let words = text.split(whereSeparator: { $0.isWhitespace })
                if word < words.count { self?.onWord?(String(words[word])) }
            }
        }
        director.onBeatAppended = { [weak self] in try? self?.renderer.prepareNewBeats() }
        director.onFinish = { [weak self] in
            self?.sounds?.play(.done)
            self?.caption?.hide()
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { self?.onFinish?() }
        }
    }

    /// Queue one beat. The first call also puts the overlay on screen and starts speaking.
    public func append(_ beat: Beat) {
        let (naturals, advances, centers) = compiled.append(beat)
        director.appendBeat(beat, naturals: naturals, advances: advances, centers: centers)
        beatCount += 1
        if !started {
            started = true
            overlay.origin = 0
            overlay.show()
            director.start()
        }
    }

    /// Shift every scene coordinate (centre a fixed canvas on a bigger screen).
    public func setOffset(_ o: SIMD2<Float>) { renderer.offset = o }

    /// Let default ink adapt to what is on screen (call before the first beat).
    public func setBackdrop(_ b: Backdrop?) { renderer.backdrop = b }

    /// No more beats are coming.
    public func end() { director.endStream() }

    public func stop() {
        director.stop()
        caption?.hide()
        overlay.hide()
    }

    public func hideOverlay() {
        caption?.hide()
        overlay.hide()
    }
}
