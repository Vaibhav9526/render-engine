import Foundation

/// Beats without narration have no audio, so beat ids skip numbers (0, 2, 3 ...). The gapless player needs consecutive
/// audio indices: a gap would stall every later sentence. This hands out the next audio index to each spoken beat and
/// translates both ways.
public struct DenseLineIndex {
    private var audioForBeat: [Int: Int] = [:]
    private var beatForAudio: [Int: Int] = [:]
    public private(set) var count = 0
    public init() {}

    /// The audio index for a spoken beat (assigned on first use).
    @discardableResult
    public mutating func assign(beat: Int) -> Int {
        if let existing = audioForBeat[beat] { return existing }
        let index = count
        count += 1
        audioForBeat[beat] = index
        beatForAudio[index] = beat
        return index
    }
    public func audio(forBeat beat: Int) -> Int? { audioForBeat[beat] }
    public func beat(forAudio index: Int) -> Int? { beatForAudio[index] }
}
