import Foundation
import OREScene

/// What was said and shown in one earlier question and answer.
public struct MemoryTurn: Codable, Equatable {
    public var asked: String
    public var said: [String]
    /// What was put on screen, in words ("a 3D model", "a drawing", "pointed at the screen"), or nil for a spoken answer.
    public var showed: String?
    public var date: Date
}

/// The assistant's memory of earlier calls: the last few questions with what it answered, kept on disk (readable only by
/// the user) so a follow-up like "explain that again" or "what about the other one" works, even after a restart.
public final class ConversationMemory {
    public private(set) var turns: [MemoryTurn]
    private let fileURL: URL?
    private let maxTurns: Int

    public static func defaultFileURL() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("ORE/conversation.json")
    }

    public init(fileURL: URL? = ConversationMemory.defaultFileURL(), maxTurns: Int = 10) {
        self.fileURL = fileURL
        self.maxTurns = maxTurns
        if let fileURL, let data = try? Data(contentsOf: fileURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            turns = (try? decoder.decode([MemoryTurn].self, from: data)) ?? []
        } else {
            turns = []
        }
    }

    /// Remember one answered question. Empty answers are not kept.
    public func record(asked: String, beats: [Beat], now: Date = Date()) {
        let said = beats.map(\.say).filter { !$0.isEmpty }
        let question = asked.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty, !question.isEmpty else { return }
        let marks = beats.flatMap(\.marks)
        var showed: String?
        if marks.contains(where: { $0.kind == "stage3d" }) { showed = "a 3D model" }
        else if marks.contains(where: { $0.kind == "point" || $0.kind == "ring" || $0.kind == "marquee" }) { showed = "pointed at things on the screen" }
        else if marks.contains(where: { $0.kind == "card" }) { showed = "a card with a drawing" }
        else if !marks.isEmpty { showed = "a drawing" }
        turns.append(MemoryTurn(asked: String(question.prefix(300)), said: said, showed: showed, date: now))
        if turns.count > maxTurns { turns.removeFirst(turns.count - maxTurns) }
        save()
    }

    /// The earlier calls as text for the model, oldest first, within `maxCharacters` (the oldest are dropped first).
    public func promptBlock(now: Date = Date(), maxCharacters: Int = 3000) -> String? {
        guard !turns.isEmpty else { return nil }
        func line(_ turn: MemoryTurn) -> String {
            let minutes = max(0, Int(now.timeIntervalSince(turn.date) / 60))
            let ago = minutes < 1 ? "just now" : minutes < 60 ? "\(minutes) min ago" : minutes < 1440 ? "\(minutes / 60) h ago" : "\(minutes / 1440) d ago"
            var text = "- (\(ago)) They asked: \(turn.asked) You answered: \(turn.said.joined(separator: " "))"
            if let showed = turn.showed { text += " [You also showed \(showed).]" }
            return String(text.prefix(700))
        }
        var lines = turns.map(line)
        while lines.joined(separator: "\n").count > maxCharacters, lines.count > 1 { lines.removeFirst() }
        return lines.joined(separator: "\n")
    }

    public func clear() {
        turns = []
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }

    private func save() {
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(turns).write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {}
    }
}
