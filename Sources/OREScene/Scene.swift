import Foundation

/// One thing the pen draws. Kept minimal on purpose; the renderer interprets `kind`.
public struct Mark: Equatable {
    public var kind: String
    public var text: String?
    /// Natural drawing time at pace 1.0, and the pause before the next mark starts, in seconds.
    public var duration: Double
    public var advance: Double
    public init(kind: String, text: String? = nil, duration: Double, advance: Double) {
        self.kind = kind; self.text = text; self.duration = duration; self.advance = advance
    }
}

/// One spoken sentence and the marks drawn while it is spoken. Marks are never pinned to words.
public struct Beat: Equatable {
    public var say: String
    public var marks: [Mark]
    public init(say: String, marks: [Mark]) { self.say = say; self.marks = marks }
}
