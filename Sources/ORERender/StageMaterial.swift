import OREScene

struct StageMaterial {
    let color: SIMD4<Float>
    // Packed to keep the Swift and Metal uniform layouts identical.
    let surface: SIMD4<Float> // roughness, metalness, clearcoat, coat roughness
    let effects: SIMD4<Float> // sheen, glass, emission, wood grain

    private struct Preset {
        let hex: UInt32
        let roughness: Float
        let metalness: Float
        let coat: Float
        let coatRoughness: Float
        var sheen: Float = 0
        var glass: Float = 0
        var glow: Float = 0
        var opacity: Float = 1
    }

    private static let presets: [String: Preset] = [
        "steel": .init(hex: 0xb9bec4, roughness: 0.30, metalness: 0.94, coat: 0.12, coatRoughness: 0.24),
        "chrome": .init(hex: 0xd3d5d6, roughness: 0.13, metalness: 1, coat: 0.15, coatRoughness: 0.10),
        "brass": .init(hex: 0xd2a64c, roughness: 0.34, metalness: 0.92, coat: 0.10, coatRoughness: 0.25),
        "gold": .init(hex: 0xf2c14e, roughness: 0.24, metalness: 1, coat: 0.12, coatRoughness: 0.20),
        "rubber": .init(hex: 0x34383d, roughness: 0.81, metalness: 0, coat: 0, coatRoughness: 0.5, sheen: 0.55),
        "glass": .init(hex: 0x9ebfcb, roughness: 0.09, metalness: 0, coat: 0.55, coatRoughness: 0.12, glass: 1, opacity: 0.24),
        "wood": .init(hex: 0xc99a68, roughness: 0.63, metalness: 0, coat: 0.17, coatRoughness: 0.40),
        "ceramic": .init(hex: 0xfaf7f0, roughness: 0.33, metalness: 0, coat: 0.65, coatRoughness: 0.18),
        "glow": .init(hex: 0xff9a3c, roughness: 0.32, metalness: 0, coat: 0.12, coatRoughness: 0.28, glow: 0.9),
        "paint": .init(hex: 0x8b8e93, roughness: 0.40, metalness: 0, coat: 0.38, coatRoughness: 0.28),
        "plastic": .init(hex: 0x8b8e93, roughness: 0.48, metalness: 0, coat: 0.14, coatRoughness: 0.35)
    ]

    private static let realTones: [String: UInt32] = [
        "ink": 0x2c2e33, "black": 0x2c2e33, "white": 0xe8e6e1, "grey": 0x8b8e93, "gray": 0x8b8e93,
        "butter": 0xe0c477, "sun": 0xd6a83c, "yellow": 0xd6a83c, "orange": 0xc9692e,
        "coral": 0xc1604f, "red": 0xa8352d, "sky": 0x8aafcc, "blue": 0x2f5689,
        "mint": 0x94bca2, "leaf": 0x53794a, "green": 0x53794a,
        "brown": 0x6d4a2f, "tan": 0xb9946f, "cream": 0xe4d9c2, "purple": 0x6e577f, "pink": 0xb77382
    ]
    private static let glowTones: [String: UInt32] = [
        "red": 0xff4338, "orange": 0xff9a3c, "yellow": 0xffd84d, "sun": 0xffb930,
        "blue": 0x5aa8f5, "sky": 0x73c8ff, "green": 0x64ee86, "mint": 0x7ed6a0,
        "purple": 0xb073ff, "pink": 0xff80b7
    ]

    static func parseHex(_ hex: String) -> UInt32? {
        guard hex.count == 7, hex.first == "#",
              hex.dropFirst().utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) || (65...70).contains($0) })
        else { return nil }
        return UInt32(hex.dropFirst(), radix: 16)
    }

    static func rgb(_ hex: UInt32) -> SIMD3<Float> {
        SIMD3(Float((hex >> 16) & 255), Float((hex >> 8) & 255), Float(hex & 255)) / 255
    }

    init(part: StagePart) throws {
        let material = (part.mat ?? "paint").lowercased()
        let fields = material.split(separator: ":", omittingEmptySubsequences: false)
        let name = fields.first.map(String.init) ?? ""
        let tint: String?
        let preset: Preset
        if let known = Self.presets[name], fields.count <= 2 {
            preset = known
            tint = fields.count == 2 ? String(fields[1]) : nil
        } else if fields.count == 1, Self.realTones[name] != nil || Self.parseHex(name) != nil {
            preset = Self.presets["paint"]!
            tint = name
        } else {
            throw StageError("Unknown 3D material '\(material)'")
        }
        let hex: UInt32
        if let named = (part.color ?? tint)?.lowercased() {
            let glow = preset.glow > 0 ? Self.glowTones[named] : nil
            guard let color = Self.parseHex(named) ?? glow ?? Self.realTones[named] else {
                throw StageError("Unknown 3D colour '\(named)'")
            }
            hex = color
        } else {
            hex = preset.hex
        }
        for value in [part.roughness, part.metalness, part.clearcoat, part.opacity].compactMap({ $0 }) {
            guard (0...1).contains(value) else { throw StageError("3D material overrides must be within 0...1") }
        }
        color = SIMD4(Self.rgb(hex), part.opacity ?? preset.opacity)
        surface = SIMD4(max(0.045, part.roughness ?? preset.roughness), part.metalness ?? preset.metalness,
                         part.clearcoat ?? preset.coat, preset.coatRoughness)
        effects = SIMD4(preset.sheen, preset.glass, preset.glow, name == "wood" ? 1 : 0)
    }
}
