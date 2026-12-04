import Foundation

/// The dictation key logic as a pure state machine (so it can be tested without a keyboard):
/// - hold the keys, speak, let go: the speech is finished and typed;
/// - a quick tap does nothing (and arms a double-tap);
/// - a double tap starts hands-free dictation, which keeps listening until the keys are pressed again;
/// - Escape throws the recording away.
public struct DictationSession {
    public enum State: Equatable { case idle, holding, handsFree }
    public enum Event: Equatable { case press, release, escape }
    public enum Action: Equatable {
        /// Start capturing audio (and open the stream).
        case start
        /// Stop and transcribe what was said.
        case finish
        /// Stop and throw the recording away.
        case discard
    }

    public private(set) var state = State.idle
    public private(set) var isHandsFree = false
    /// A press shorter than this is a tap, not a hold.
    public var tapLimit = 0.25
    /// A second press within this long after a tap makes it a double tap.
    public var doubleTapWindow = 0.45
    /// Presses closer together than this are switch bounce.
    public var debounce = 0.03

    private var pressedAt: Double?
    private var lastTapEndedAt: Double?
    private var lastEventAt = -1.0

    public init() {}

    public mutating func handle(_ event: Event, at time: Double) -> [Action] {
        defer { lastEventAt = time }
        if event != .escape, time - lastEventAt < debounce, lastEventAt >= 0 { return [] }
        switch (state, event) {
        case (.idle, .press):
            pressedAt = time
            state = .holding
            if let ended = lastTapEndedAt, time - ended <= doubleTapWindow {
                // The second press of a double tap: stay on after it is released.
                isHandsFree = true
                lastTapEndedAt = nil
            }
            return [.start]
        case (.holding, .release):
            let held = time - (pressedAt ?? time)
            pressedAt = nil
            if isHandsFree {
                state = .handsFree
                return []
            }
            if held < tapLimit {
                state = .idle
                lastTapEndedAt = time
                return [.discard]
            }
            state = .idle
            return [.finish]
        case (.handsFree, .press):
            // Pressing again ends hands-free dictation.
            state = .idle
            isHandsFree = false
            return [.finish]
        case (_, .escape):
            guard state != .idle else { return [] }
            state = .idle
            isHandsFree = false
            pressedAt = nil
            lastTapEndedAt = nil
            return [.discard]
        default:
            return []
        }
    }
}
