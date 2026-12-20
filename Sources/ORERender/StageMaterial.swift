import Foundation
import OREScene

struct StageMaterial {
    let color: SIMD4<Float>
    // Packed to keep the Swift and Metal uniform layouts identical.
    let surface: SIMD4<Float> // roughness, metalness, clearcoat, coat roughness (or interface reflectance)
    let effects: SIMD4<Float> // sheen, optical effect (glass > 0, halo < 0), emission, wood grain

    private struct Preset {
        let hex: UInt32
        let roughness: Float
        let metalness: Float
        let coat: Float
        let coatRoughness: Float
        var sheen: Float = 0
        var interfaceReflectance: Float = 0
        var glow: Float = 0
        var opacity: Float = 1
        var halo: Bool = false
    }

    private static let presets: [String: Preset] = [
        "steel": .init(hex: 0xb9bec4, roughness: 0.30, metalness: 0.94, coat: 0.12, coatRoughness: 0.24),
        "alu": .init(hex: 0xc9d1dc, roughness: 0.29, metalness: 0.92, coat: 0.09, coatRoughness: 0.24),
        "titanium": .init(hex: 0x8e99a8, roughness: 0.36, metalness: 0.96, coat: 0.11, coatRoughness: 0.25),
        "chrome": .init(hex: 0xd3d5d6, roughness: 0.13, metalness: 1, coat: 0.15, coatRoughness: 0.10),
        "brass": .init(hex: 0xd2a64c, roughness: 0.34, metalness: 0.92, coat: 0.10, coatRoughness: 0.25),
        "gold": .init(hex: 0xf2c14e, roughness: 0.24, metalness: 1, coat: 0.12, coatRoughness: 0.20),
        "copper": .init(hex: 0xb37f60, roughness: 0.31, metalness: 0.95, coat: 0.13, coatRoughness: 0.22),
        "iron": .init(hex: 0x585d65, roughness: 0.52, metalness: 0.90, coat: 0.05, coatRoughness: 0.33),
        "rubber": .init(hex: 0x34383d, roughness: 0.81, metalness: 0, coat: 0, coatRoughness: 0.5, sheen: 0.55),
        "flesh": .init(hex: 0xb95550, roughness: 0.81, metalness: 0, coat: 0, coatRoughness: 0.85),
        "fabric": .init(hex: 0x5a7192, roughness: 0.95, metalness: 0, coat: 0, coatRoughness: 0.92, sheen: 0.16),
        "skin": .init(hex: 0xc49172, roughness: 0.86, metalness: 0, coat: 0, coatRoughness: 0.85),
        "foam": .init(hex: 0xe3ddd0, roughness: 0.98, metalness: 0, coat: 0, coatRoughness: 0.95),
        // Normal-incidence reflectance for n = 1.50 (glass) and n = 1.33 (water).
        "glass": .init(hex: 0x9ebfcb, roughness: 0.11, metalness: 0, coat: 0.55, coatRoughness: 0.12, interfaceReflectance: 0.04, opacity: 0.24),
        "water": .init(hex: 0x3f7390, roughness: 0.17, metalness: 0, coat: 0.32, coatRoughness: 0.16, interfaceReflectance: 0.02, opacity: 0.35),
        "stone": .init(hex: 0xc4b39b, roughness: 0.91, metalness: 0, coat: 0, coatRoughness: 0.9),
        "clay": .init(hex: 0xb96c50, roughness: 0.84, metalness: 0, coat: 0, coatRoughness: 0.8),
        "wood": .init(hex: 0xc99a68, roughness: 0.63, metalness: 0, coat: 0.17, coatRoughness: 0.40),
        "ceramic": .init(hex: 0xfaf7f0, roughness: 0.33, metalness: 0, coat: 0.65, coatRoughness: 0.18),
        "paper": .init(hex: 0xe8e6e1, roughness: 0.93, metalness: 0, coat: 0, coatRoughness: 0.70),
        "gloss": .init(hex: 0xc2c8cf, roughness: 0.29, metalness: 0, coat: 0.58, coatRoughness: 0.17),
        "soft": .init(hex: 0xb9bec4, roughness: 0.76, metalness: 0, coat: 0, coatRoughness: 0.70, sheen: 0.60),
        "matte": .init(hex: 0x8b8e93, roughness: 0.83, metalness: 0, coat: 0, coatRoughness: 0.72),
        "metal": .init(hex: 0xc2c8cf, roughness: 0.42, metalness: 0.95, coat: 0.08, coatRoughness: 0.30),
        "black": .init(hex: 0x2c2e33, roughness: 0.48, metalness: 0, coat: 0.25, coatRoughness: 0.33),
        "glow": .init(hex: 0xff9a3c, roughness: 0.32, metalness: 0, coat: 0.12, coatRoughness: 0.28, glow: 0.9),
        "orbit_guide": .init(hex: 0xadb7c5, roughness: 1, metalness: 0, coat: 0, coatRoughness: 1, opacity: 0.21),
        "bulb_light": .init(hex: 0xffeaaa, roughness: 1, metalness: 0, coat: 0, coatRoughness: 1, opacity: 0.39, halo: true),
        "bulb_halo_middle": .init(hex: 0xffdb93, roughness: 1, metalness: 0, coat: 0, coatRoughness: 1, opacity: 0.25, halo: true),
        "bulb_halo_outer": .init(hex: 0xffd281, roughness: 1, metalness: 0, coat: 0, coatRoughness: 1, opacity: 0.13, halo: true),
        "paint": .init(hex: 0x8b8e93, roughness: 0.40, metalness: 0, coat: 0.38, coatRoughness: 0.28),
        "plastic": .init(hex: 0x8b8e93, roughness: 0.48, metalness: 0, coat: 0.14, coatRoughness: 0.35)
    ]

    private static let realTones: [String: UInt32] = [
        "ink": 0x2c2e33, "black": 0x2c2e33, "white": 0xe8e6e1, "grey": 0x8b8e93, "gray": 0x8b8e93,
        "butter": 0xe0c477, "sun": 0xd6a83c, "yellow": 0xd6a83c, "orange": 0xc9692e,
        "coral": 0xc1604f, "red": 0xa8352d, "sky": 0x8aafcc, "blue": 0x2f5689,
        "teal": 0x398d88, "ivory": 0xe8dfc8, "mint": 0x94bca2, "leaf": 0x53794a, "green": 0x53794a,
        "brown": 0x6d4a2f, "tan": 0xb9946f, "cream": 0xe4d9c2,
        "lilac": 0x9e92c0, "violet": 0x5d4d90, "peach": 0xd8a287,
        "purple": 0x5d4d90, "pink": 0xc7848f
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

    private init(color: SIMD4<Float>, surface: SIMD4<Float>, effects: SIMD4<Float>) {
        self.color = color; self.surface = surface; self.effects = effects
    }

    /// The same material with its alpha scaled (a fading ripple).
    func withOpacity(_ factor: Float) -> StageMaterial {
        StageMaterial(color: SIMD4(color.x, color.y, color.z, color.w * min(max(factor, 0), 1)), surface: surface, effects: effects)
    }

    init(part: StagePart) throws {
        let material = (part.mat ?? "gloss").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let fields = material.split(separator: ":", omittingEmptySubsequences: false)
        let raw = fields.first.map(String.init) ?? ""
        let name = ["aluminum", "aluminium", "al"].contains(raw) ? "alu" : raw
        let known = Self.presets[name]
        let preset = known ?? Self.presets["gloss"]!
        func resolve(_ value: String?) -> UInt32? {
            guard let color = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
            return Self.parseHex(color) ?? (preset.glow > 0 ? Self.glowTones[color] : nil) ?? Self.realTones[color]
        }
        let tint = fields.count == 2 ? String(fields[1]) : (known == nil ? raw : nil)
        let hex = resolve(part.color) ?? resolve(tint) ?? preset.hex
        for value in [part.roughness, part.metalness, part.clearcoat, part.opacity].compactMap({ $0 }) {
            guard (0...1).contains(value) else { throw StageError("3D material overrides must be within 0...1") }
        }
        color = SIMD4(Self.rgb(hex), part.opacity ?? preset.opacity)
        let optical = preset.interfaceReflectance > 0
        surface = SIMD4(max(0.045, part.roughness ?? preset.roughness), part.metalness ?? preset.metalness,
                         part.clearcoat ?? preset.coat, optical ? preset.interfaceReflectance : preset.coatRoughness)
        effects = SIMD4(preset.sheen, preset.halo ? -1 : (optical ? 1 : 0), preset.glow, name == "wood" ? 1 : 0)
    }
}
