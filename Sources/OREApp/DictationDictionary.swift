import AppKit
import ApplicationServices
import Foundation

/// One learned or typed-in word. `original` is what the recogniser heard (nil for a plain vocabulary word with no replacement).
public struct DictionaryEntry: Codable, Equatable, Identifiable {
    public var original: String?
    public var replacement: String
    public var id: String { (original ?? "").lowercased() + "→" + replacement }
    public init(original: String?, replacement: String) { self.original = original; self.replacement = replacement }
}

/// Splits text into words on whitespace and the punctuation set the real product trims: . , ; : ! ? " ' ( ) [ ] { }
public enum DictationTokens {
    static let separators: CharacterSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:!?\"'()[]{}"))

    public static func tokenize(_ text: String) -> [String] {
        text.components(separatedBy: separators).filter { !$0.isEmpty }
    }

    /// Single-word replacements the person made. `before` is the field as it was once the text had landed and `after` is the
    /// field now: only the edited stretch matters, so the rest of the field never counts. Kept: one dictated word replaced
    /// by one different word. Ignored: additions, deletions, multi-word rewrites, case-only and punctuation-only changes,
    /// and replacing a word that was not dictated.
    public static func corrections(dictated: String, before: String, after: String) -> [DictionaryEntry] {
        let old = tokenize(before), new = tokenize(after)
        var start = 0
        while start < old.count, start < new.count, old[start] == new[start] { start += 1 }
        var oldEnd = old.count, newEnd = new.count
        while oldEnd > start, newEnd > start, old[oldEnd - 1] == new[newEnd - 1] { oldEnd -= 1; newEnd -= 1 }
        guard oldEnd - start == 1, newEnd - start == 1 else { return [] }
        let original = old[start], replacement = new[start]
        guard original.lowercased() != replacement.lowercased() else { return [] }
        let spoken = Set(tokenize(dictated).map { $0.lowercased() })
        guard spoken.contains(original.lowercased()) else { return [] }
        return [DictionaryEntry(original: original, replacement: replacement)]
    }
}

/// The learned words: a small JSON file, most recent first, at most 200 entries, readable only by the user.
public final class DictationDictionary {
    public static let maxEntries = 200
    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ORE/dictionary.json")
    }
    public static let shared = DictationDictionary(url: defaultURL)

    private let url: URL
    public private(set) var entries: [DictionaryEntry] = []

    public init(url: URL) {
        self.url = url
        reload()
    }

    public func reload() {
        guard let data = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode([DictionaryEntry].self, from: data) else { entries = []; return }
        entries = Array(decoded.prefix(Self.maxEntries))
    }

    public func list() -> [DictionaryEntry] { entries }

    /// Adds (or moves to the front) an entry. Returns false for an empty word or a replacement identical to what was heard.
    @discardableResult
    public func add(original: String?, replacement: String) -> Bool {
        let word = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        var heard = original?.trimmingCharacters(in: .whitespacesAndNewlines)
        if heard?.isEmpty == true { heard = nil }
        guard !word.isEmpty, heard?.lowercased() != word.lowercased() else { return false }
        let entry = DictionaryEntry(original: heard, replacement: word)
        entries.removeAll { $0.original?.lowercased() == heard?.lowercased() && (heard != nil || $0.replacement.lowercased() == word.lowercased()) }
        entries.insert(entry, at: 0)
        if entries.count > Self.maxEntries { entries.removeLast(entries.count - Self.maxEntries) }
        save()
        return true
    }

    public func remove(_ entry: DictionaryEntry) {
        entries.removeAll { $0.id == entry.id }
        save()
    }

    /// Words worth telling the speech model about (the replacements).
    public var keyTerms: [String] { entries.map(\.replacement) }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(entries).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {}
    }

    /// Replaces each heard word that has a learned replacement: whole words only, the heard word's capitalisation kept.
    public static func apply(_ entries: [DictionaryEntry], to text: String) -> String {
        var result = text
        for entry in entries {
            guard let heard = entry.original, !heard.isEmpty else { continue }
            let pattern = "(?<![\\p{L}\\p{N}_])" + NSRegularExpression.escapedPattern(for: heard) + "(?![\\p{L}\\p{N}_])"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            for match in regex.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed() {
                guard let range = Range(match.range, in: result) else { continue }
                result.replaceSubrange(range, with: matchCase(of: String(result[range]), for: entry.replacement))
            }
        }
        return result
    }

    static func matchCase(of heard: String, for replacement: String) -> String {
        if heard.count > 1, heard == heard.uppercased(), heard != heard.lowercased() { return replacement.uppercased() }
        if let first = heard.first, first.isUppercase, replacement.first?.isLowercase == true {
            return replacement.prefix(1).uppercased() + replacement.dropFirst()
        }
        return replacement
    }
}

/// Follows one dictation's field value over time and reports corrections. Pure: feed it each polled value.
public struct DictationCorrectionTracker {
    public let dictated: String
    private var baseline: String?
    private let tail: String

    public init(dictated: String) {
        self.dictated = dictated
        tail = DictationTokens.tokenize(dictated).suffix(3).joined(separator: " ")
    }

    /// The baseline is the first value that contains the dictated text (typing can land a moment late); every later change is
    /// compared with the previous value, so each separate edit is seen on its own.
    public mutating func observe(_ value: String) -> [DictionaryEntry] {
        guard let previous = baseline else {
            if DictationTokens.tokenize(value).joined(separator: " ").contains(tail) { baseline = value }
            return []
        }
        guard value != previous else { return [] }
        baseline = value
        return DictationTokens.corrections(dictated: dictated, before: previous, after: value)
    }
}

/// Watches the field the text was typed into for about 20 seconds (a poll every 0.5 s) and learns single-word corrections.
@MainActor
public final class DictationCorrectionLearner {
    public static let watchSeconds: TimeInterval = 20
    public static let pollSeconds: TimeInterval = 0.5

    private var timer: Timer?
    private var tracker: DictationCorrectionTracker
    private let target: DictationTarget
    private let dictionary: DictationDictionary
    private let onLearned: (String) -> Void
    private var deadline = Date()

    /// nil when the field cannot be read (terminals, password fields, no Accessibility).
    public init?(dictated: String, target: DictationTarget, dictionary: DictationDictionary = .shared, onLearned: @escaping (String) -> Void) {
        guard AXIsProcessTrusted(), target.element != nil, !target.isSecure, !target.needsBlindPaste else { return nil }
        self.tracker = DictationCorrectionTracker(dictated: dictated)
        self.target = target
        self.dictionary = dictionary
        self.onLearned = onLearned
    }

    public func start() {
        deadline = Date().addingTimeInterval(Self.watchSeconds)
        timer = Timer.scheduledTimer(withTimeInterval: Self.pollSeconds, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    public func stop() { timer?.invalidate(); timer = nil }

    private func poll() {
        guard Date() < deadline, TextInserter.focusIsStill(on: target), let element = target.element else { stop(); return }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success, let text = value as? String else { return }
        for correction in tracker.observe(text) {
            if dictionary.add(original: correction.original, replacement: correction.replacement) { onLearned(correction.replacement) }
        }
    }
}
