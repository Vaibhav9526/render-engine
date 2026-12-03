import Foundation
import simd

public enum LabelSide3D: String, Codable {
    case left, right
}

/// New motion mark angles are in degrees. Legacy Part3D rotations and spin retain their original units.
public struct Motion3D: Codable {
    public var position: [Double]?
    public var rotation: [Double]?
    public var scale: Double?
    public var visible: Bool?
    public var glow: Double?
    public var color: String?
    public var duration: Double?
    public var period: Double?
    public var axis: [Double]?
    public var center: [Double]?
    public var amplitude: Double?
    public var points: [[Double]]?
    public var loop: Bool?
    public var turn: Double?
    public var tilt: Double?
    public var fov: Double?
    public var zoom: Double?
    public var spin: Double?
    public var target: [Double]?

    public init() {}
}

enum StageAction: String {
    case label3d, pose, move, spin, bob, orbit, path, pulse, camera, tick3d

    func duration(_ mark: Mark) -> Float {
        let defaultTime: Float = self == .move ? 0.8 : 0.35
        return max(0.05, stageScalar(mark.motion?.duration) ?? defaultTime)
    }

    func naturalDuration(_ mark: Mark) -> Double {
        switch self {
        case .label3d:
            return 0.4 + 0.015 * Double(min(mark.text?.count ?? 0, 120))
        case .pose, .move, .camera:
            return Double(duration(mark))
        default:
            return 0.12
        }
    }
}

struct StageMarkIndex: Hashable {
    let beat: Int
    let mark: Int
}

struct StageMark {
    let index: StageMarkIndex
    let action: StageAction
    let mark: Mark
    let ticks: [TickPose]

    static func tracks(in scene: Scene) -> [StageMarkIndex: [StageMark]] {
        var named: [String: StageMarkIndex] = [:]
        for (i, beat) in scene.beats.enumerated() {
            for (j, mark) in beat.marks.enumerated() where mark.do == "stage3d" {
                if let id = mark.stageID, named[id] == nil {
                    named[id] = StageMarkIndex(beat: i, mark: j)
                }
            }
        }

        var tracks: [StageMarkIndex: [StageMark]] = [:]
        var current: StageMarkIndex?
        for (i, beat) in scene.beats.enumerated() {
            for (j, mark) in beat.marks.enumerated() {
                let index = StageMarkIndex(beat: i, mark: j)
                if mark.do == "stage3d" {
                    current = index
                } else if let action = StageAction(rawValue: mark.do) {
                    // A stage name that matches nothing falls back to the stage most recently drawn, instead of dropping the mark.
                    let stage = mark.stageID.flatMap { named[$0] } ?? current
                    if let stage {
                        let ticks = action == .tick3d ? TickPose.unpack(mark.tick ?? []) : []
                        tracks[stage, default: []].append(StageMark(index: index, action: action, mark: mark, ticks: ticks))
                    }
                }
            }
        }
        return tracks
    }
}

typealias StageVector = SIMD3<Float>

func stageScalar(_ value: Double?) -> Float? {
    guard let value, Float(value).isFinite else { return nil }
    return Float(value)
}

func stageVector(_ values: [Double]?) -> StageVector? {
    guard let values, values.count >= 3,
          let x = stageScalar(values[0]), let y = stageScalar(values[1]), let z = stageScalar(values[2]) else { return nil }
    return StageVector(x, y, z)
}

let stageDegrees: Float = .pi / 180

func stageFraction(_ elapsed: Float, _ duration: Float) -> Float {
    let t = min(1, max(0, elapsed / duration))
    return t * t * (3 - 2 * t)
}

func stageColor(_ value: String?) -> RGBA? {
    guard let value else { return nil }
    let color = value.hasPrefix("#") ? value : "#" + value
    let digits = color.dropFirst()
    guard (digits.count == 6 || digits.count == 8), digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
    return RGBA(hex: color)
}

/// Read-only views of the stage motion model, for tools and tests.
public enum StageDiagnostics {
    /// How many 3D labels in `scene` are attached to a stage (labels pointing at nothing are dropped).
    public static func attachedLabelCount(in scene: Scene) -> Int {
        StageMark.tracks(in: scene).values.reduce(0) { $0 + $1.filter { $0.action == .label3d }.count }
    }
}
