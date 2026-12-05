import Foundation
import OREAgent
import OREScene
import OREVoice

/// Keeps received drawing and caption cues pending until the device reaches their PCM offset.
@MainActor
final class GeminiLiveReply {
    private struct Drawing {
        let callID: String
        let offset: Double
        let beat: Beat
    }

    private let ink: LiveInk
    private let memory: ConversationMemory
    private var drawings: [Drawing] = []
    private var captions: [(offset: Double, text: String)] = []
    private var input = ""
    private var output = ""
    private var caption = ""
    private var drawn: [Beat] = []
    private var position = 0.0
    private var lastPlaybackTime: Double?
    private var previousOffset = 0.0
    private var started = false
    private(set) var suggestions: [String] = []
    var onListeningCaption: ((String) -> Void)?
    var onSpeaking: (() -> Void)?
    var onCaption: ((String) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onFinish: (() -> Void)?
    var onInterruption: (() -> Void)?
    var onFailure: ((GeminiLiveError) -> Void)?

    init(ink: LiveInk, memory: ConversationMemory, typedQuestion: String?) {
        self.ink = ink
        self.memory = memory
        input = typedQuestion ?? ""
    }

    func accept(_ id: String, jsonl: String, at offset: Double) -> Bool {
        var parser = BeatStreamParser(canvas: ink.canvas)
        let beats = (parser.feed(jsonl) + parser.finish()).compactMap { event -> Beat? in
            if case let .beatDone(_, beat) = event, !beat.marks.isEmpty { return beat }
            return nil
        }.prefix(max(0, 12 - drawings.count - drawn.count))
        guard !beats.isEmpty else { return false }
        drawings.append(contentsOf: beats.map { Drawing(callID: id, offset: offset, beat: $0) })
        // If a late tool arrives during an underrun, release it at the last played sample.
        if let lastPlaybackTime { advance(to: position, at: lastPlaybackTime) }
        return true
    }

    func receive(_ event: GeminiLiveEvent) {
        switch event {
        case let .inputTranscript(text):
            input += text
            onListeningCaption?(String(input.suffix(240)))
        case let .interimInputTranscript(text):
            onListeningCaption?(String((input + text).suffix(240)))
        case let .outputTranscript(text, offset):
            output += text
            captions.append((offset, text))
            if let lastPlaybackTime { advance(to: position, at: lastPlaybackTime) }
        case let .playback(position, at):
            if !started, position > 0 { started = true; onSpeaking?() }
            if started { advance(to: position, at: at) }
        case let .cancelDraws(ids):
            drawings.removeAll { ids.contains($0.callID) }
        case let .level(level):
            onLevel?(level)
        case .finished:
            if !output.isEmpty { memory.record(asked: input, beats: [Beat(say: output, marks: drawn.flatMap(\.marks))]) }
            ink.speechEnded()
            onFinish?()
        case .interrupted:
            onInterruption?()
        case let .failed(error):
            onFailure?(error)
        case .audioChunk:
            break
        }
    }

    private func advance(to position: Double, at time: Double) {
        self.position = position
        lastPlaybackTime = time
        var captionChanged = false
        while let cue = captions.first, cue.offset <= position {
            caption += cue.text
            captions.removeFirst()
            captionChanged = true
        }
        if captionChanged { onCaption?(String(caption.suffix(240))) }
        while let cue = drawings.first, cue.offset <= position {
            drawings.removeFirst()
            let (beat, tips) = NextSteps.split(cue.beat)
            let id = drawn.count
            drawn.append(beat)
            suggestions = NextSteps.merged(suggestions, tips)
            ink.add(id, beat)
            ink.lineStarted(id, at: time)
            // As each new cue arrives, its sample offset bounds the preceding spoken beat.
            if id > 0, cue.offset > previousOffset {
                ink.lineDuration(id - 1, seconds: cue.offset - previousOffset)
            }
            previousOffset = cue.offset
        }
    }

    static func instructions(canvas: CGSize, history: String?) -> String {
        """
        \(AgentPrompt.instructionsWithCatalog(canvas: canvas))

        In this live-audio session, speak naturally in your own voice. The JSON Lines instructions above apply
        only to the draw tool argument. Never speak JSON, point markers, or tool details. For SHOW mode, call
        draw with one say-first JSON line just before you speak the corresponding sentence. Use the same
        sentence in its "say" field. Do not wait for the tool acknowledgment before speaking. For TALK,
        draw is optional and only needed for suggested follow-ups. You have no view of the user's screen,
        so ask for a description if a question requires seeing it. You can still draw explanatory cards.
        \(history.map { "Earlier conversation for context:\n" + $0 } ?? "")
        """
    }
}
