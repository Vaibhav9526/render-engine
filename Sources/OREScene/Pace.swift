import Foundation

/// Predicts how long a sentence takes to speak from characters per second measured on earlier sentences.
public struct PaceEstimator {
    public private(set) var charsPerSecond: Double
    private let smoothing: Double
    public init(initialCharsPerSecond: Double = 14, smoothing: Double = 0.5) {
        self.charsPerSecond = initialCharsPerSecond; self.smoothing = smoothing
    }
    public func estimate(_ text: String) -> Double { Double(text.count) / charsPerSecond }
    /// Call when a sentence has finished playing with its measured duration.
    public mutating func observe(_ text: String, duration: Double) {
        guard duration > 0.2, !text.isEmpty else { return }
        let measured = Double(text.count) / duration
        charsPerSecond = charsPerSecond * (1 - smoothing) + measured * smoothing
    }
}
