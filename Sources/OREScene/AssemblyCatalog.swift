import Foundation

/// What the model reads about one ready-made assembly: its name, one factual sentence, its tuning numbers and the part names a
/// `label3d` can point at.
public struct AssemblyInfo: Equatable {
    public let name: String
    public let summary: String
    /// Strings like "blades (20): number of fan blades" (name, default in brackets, what it does).
    public let parameters: [String]
    public let partNames: [String]

    public init(name: String, summary: String, parameters: [String], partNames: [String]) {
        self.name = name; self.summary = summary; self.parameters = parameters; self.partNames = partNames
    }
}

/// A library of carefully authored real-world assemblies. A model picks one by name (`{"do":"stage3d","assembly":"turbofan",
/// "params":{"blades":24}}`) instead of writing crude raw parts; `StageBuilder` expands it into parts.
public enum AssemblyCatalog {
    /// One catalogue entry: the description the model sees and the builder that makes the parts from tuning numbers.
    struct Entry {
        let info: AssemblyInfo
        let build: ([String: Double]) -> [StagePartMotion]
    }

    public static var all: [AssemblyInfo] { entries.map(\.info) }

    /// The parts of the named assembly, or nil for an unknown name. Names ignore case, spaces and hyphens. Unknown or
    /// out-of-range parameters fall back to the defaults, so this never fails once the name is known.
    public static func parts(name: String, params: [String: Double]) -> [StagePartMotion]? {
        let key = normalised(name)
        guard let entry = entries.first(where: { normalised($0.info.name) == key }) else { return nil }
        var clean: [String: Double] = [:]
        for (k, v) in params where v.isFinite { clean[k.lowercased()] = v }
        return entry.build(clean)
    }

    static func normalised(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_")
    }

    private static let entries = mechanical + scienceEntries + extraEntries + batch3Entries + batch4Entries

    /// The mechanical half of the library. The builders live in AssemblyMechanical*.swift.
    static let mechanical: [Entry] = [
        Entry(info: turbofanInfo, build: buildTurbofan),
        Entry(info: pistonEngineInfo, build: buildPistonEngine),
        Entry(info: gearTrainInfo, build: buildGearTrain),
        Entry(info: leverInfo, build: buildLever),
        Entry(info: pulleyInfo, build: buildPulley),
        Entry(info: windTurbineInfo, build: buildWindTurbine),
        Entry(info: electricMotorInfo, build: buildElectricMotor),
        Entry(info: hydraulicJackInfo, build: buildHydraulicJack)
    ]
}

/// Authoring helpers for assembly builders: a short way to write parts at their real size.
struct AssemblyBuilder {
    var parts: [StagePartMotion] = []
    let params: [String: Double]
    /// Moves every part, so an assembly can be authored around a natural origin and still sit centred.
    var shift: [Double] = [0, 0, 0]

    init(_ params: [String: Double]) { self.params = params }

    /// A whole-number parameter within a range, or its default.
    func int(_ name: String, _ fallback: Int, _ range: ClosedRange<Int>) -> Int {
        guard let v = params[name] else { return fallback }
        return Int(min(max(v.rounded(), Double(range.lowerBound)), Double(range.upperBound)))
    }

    func number(_ name: String, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
        guard let v = params[name] else { return fallback }
        return min(max(v, range.lowerBound), range.upperBound)
    }

    /// Adds one part. `shape` fills the physical parameters (r, h, size, profile, around ...).
    mutating func add(_ kind: String, _ name: String, _ mat: String, at pos: [Double]? = nil, rot: [Double]? = nil,
                      color: String? = nil, _ shape: (inout StageShape) -> Void) {
        var s = StageShape()
        shape(&s)
        var at = pos ?? [0, 0, 0]
        if shift != [0, 0, 0] {
            at = zip(at, shift).map { $0 + $1 }
            let move = SIMD3<Float>(Float(shift[0]), Float(shift[1]), Float(shift[2]))
            if let f = s.from, f.count >= 3 { s.from = [f[0] + move.x, f[1] + move.y, f[2] + move.z] }
            if let t = s.to, t.count >= 3 { s.to = [t[0] + move.x, t[1] + move.y, t[2] + move.z] }
        }
        parts.append(StagePartMotion(kind: kind, name: name, pos: at == [0, 0, 0] ? nil : at, rot: rot, mat: mat, color: color, shape: s))
    }
}

extension StagePartMotion {
    /// A part written in code (the decoder-based init is for the model's JSON).
    public init(kind: String, name: String?, pos: [Double]? = nil, rot: [Double]? = nil, mat: String? = nil, color: String? = nil, shape: StageShape? = nil) {
        self.kind = kind
        self.name = name
        self.pos = pos
        self.rot = rot
        self.mat = mat
        self.color = color
        self.shape = shape
    }
}
