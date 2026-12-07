import Foundation
import OREScene

/// Pure timing for how a 3D answer enters: the window card, then the parts, then each part's label.
/// Part times are the ones the stage already uses (`StageTiming`): the stage fades in over `fade`, part i (0 based) starts to grow
/// `(i + 1) * advance` after the stage starts and takes `growth`.
public enum StageEntry {
    /// The card scales from `cardScaleFrom` to 1 and fades in over `cardDuration`, ease-out.
    public static let cardDuration = 0.45
    public static let cardScaleFrom = 0.94

    public static func cardProgress(elapsed: Double) -> Float {
        let t = min(1, max(0, elapsed / cardDuration))
        return Float(1 - pow(1 - t, 3))
    }

    public static func cardScale(progress: Float) -> Double { cardScaleFrom + (1 - cardScaleFrom) * Double(progress) }

    /// Stage seconds at which part `index` (0 based) has finished growing.
    public static func partGrown(index: Int) -> Double { StageSchedule.start(index: index) + Double(StageTiming.growth) }

    /// When a label for a part (1 based `partID`) may start: its requested time, but never before the part has grown.
    public static func labelStart(requested: Double, stageOrigin: Double, partID: Int?) -> Double {
        guard let partID, partID >= 1 else { return requested }
        return max(requested, stageOrigin + partGrown(index: partID - 1))
    }
}
