import Foundation

/// What the model is told about one named assembly.
public struct AssemblyInfo: Equatable {
    public let name: String
    public let summary: String
    public let parameters: [String]
    public let partNames: [String]
    public init(name: String, summary: String, parameters: [String], partNames: [String]) {
        self.name = name; self.summary = summary; self.parameters = parameters; self.partNames = partNames
    }
}

/// A library of carefully authored real-world assemblies the model picks by name and tunes with a few numbers.
public enum AssemblyCatalog {
    struct Entry {
        let info: AssemblyInfo
        let build: ([String: Double]) -> [StagePartMotion]
    }

    static var entries: [Entry] { scienceEntries }

    public static var all: [AssemblyInfo] { entries.map(\.info) }

    /// The parts of the named assembly (case-insensitive, spaces and dashes read as underscores), or nil for an unknown name.
    public static func parts(name: String, params: [String: Double]) -> [StagePartMotion]? {
        let key = name.lowercased().trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "-", with: "_")
        return entries.first { $0.info.name == key }?.build(params)
    }
}
