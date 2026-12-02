import Foundation

/// Turns a stream of modifier-flag snapshots into press / release events for a hold-to-talk chord.
public struct HoldDetector {
    public enum Event { case pressed, released }
    public let mask: UInt
    public private(set) var isHeld = false

    /// Default chord: Control + Option (device-independent modifier bits 18 and 19).
    public static let controlOption: UInt = (1 << 18) | (1 << 19)

    public init(mask: UInt = HoldDetector.controlOption) { self.mask = mask }

    public mutating func update(flags: UInt) -> Event? {
        let down = (flags & mask) == mask
        if down && !isHeld { isHeld = true; return .pressed }
        if !down && isHeld { isHeld = false; return .released }
        return nil
    }
}
