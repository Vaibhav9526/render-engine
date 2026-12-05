import Foundation

public enum CursorColorChoice: String, CaseIterable {
    case auto = "Auto", blue = "Blue", red = "Red", yellow = "Yellow", green = "Green"

    private static let defaultsKey = "ore.cursor.color"

    public static func load(from defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? .auto
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }

    public var color: CompanionColor? {
        switch self {
        case .auto: return nil
        case .blue: return .electricBlue
        case .red: return .red
        case .yellow: return .yellow
        case .green: return .green
        }
    }

    public var accentHex: String? { color.map { String(format: "#%06X", $0.rawValue) } }
    public var paperHex: String? { color.map { String(format: "#%06X", $0.gel.paper) } }
}

extension CompanionColor {
    var gel: NamePill.Palette {
        switch self {
        case .blue, .electricBlue:
            return .init(top: 0xEDF4FF, mid: 0xA2C7FF, low: 0xA2D2F7, rim: 0x221898, paper: 0xEFF2F6)
        case .red:
            return .init(top: 0xFFF1EF, mid: 0xFFB8B0, low: 0xFFC8C0, rim: 0x7A1E1E, paper: 0xF9EFEA)
        case .amber, .yellow:
            return .init(top: 0xFFF8E2, mid: 0xFFDF8A, low: 0xFFE9A8, rim: 0x6E4E00, paper: 0xFAF5EA)
        case .green:
            return .init(top: 0xEFFBF2, mid: 0xC9F0CF, low: 0xB4E8C5, rim: 0x17603F, paper: 0xEFF4EB)
        }
    }
}
