import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Control + Fn (the globe key) held without Option: the dictation chord. Watching modifier keys needs Input Monitoring;
/// Control + Option + D (a Carbon hot key) does the same job with no permission.
public struct DictationChord {
    public enum Event: Equatable { case pressed, released }
    public private(set) var held = false
    public init() {}

    public mutating func update(_ flags: NSEvent.ModifierFlags) -> Event? {
        // Fn also shows up as a flag on arrow and function keys; with Control and no Option it is this chord.
        let nowHeld = flags.contains([.control, .function]) && !flags.contains(.option)
        guard nowHeld != held else { return nil }
        held = nowHeld
        return held ? .pressed : .released
    }
}

/// Cleans a transcript before it is typed.
public enum DictationText {
    /// nil when nothing is left to type. Removes sound-effect tags the recogniser may add ("(laughs)", "[music]"), collapses
    /// runs of spaces, and trims.
    public static func prepare(_ raw: String) -> String? {
        var text = raw
        for pattern in [#"\([^)]{1,30}\)"#, #"\[[^\]]{1,30}\]"#, #"\*[^*]{1,30}\*"#] {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let whole = NSRange(text.startIndex..., in: text)
                // Only drop tags that read like sounds, not parentheses that belong to the sentence.
                let matches = regex.matches(in: text, range: whole).reversed()
                for match in matches {
                    guard let range = Range(match.range, in: text) else { continue }
                    let inner = text[range].dropFirst().dropLast().lowercased()
                    let sounds = ["laugh", "music", "noise", "applause", "sigh", "cough", "silence", "pause", "breath", "clap", "static", "inaudible", "background"]
                    if sounds.contains(where: { inner.contains($0) }) { text.removeSubrange(range) }
                }
            }
        }
        let collapsed = text.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.isEmpty ? nil : collapsed
    }
}

/// Types text into whatever field has the focus.
@MainActor
public enum TextInserter {
    public enum Outcome: Equatable {
        case typed
        /// No Accessibility permission (or no way to type): the text is on the clipboard for the person to paste.
        case copied
        /// A password field has the focus; nothing is typed.
        case refusedSecureField
    }

    public static var canType: Bool { AXIsProcessTrusted() }

    /// True when the focused element is a password-style field.
    public static func focusedFieldIsSecure() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let element = focused else { return false }
        var role: CFTypeRef?
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(element as! AXUIElement, kAXRoleAttribute as CFString, &role)
        AXUIElementCopyAttributeValue(element as! AXUIElement, kAXSubroleAttribute as CFString, &subrole)
        return (role as? String) == "AXSecureTextField" || (subrole as? String) == (kAXSecureTextFieldSubrole as String)
    }

    /// Types `text` at the caret, replacing any selection. Tries the Accessibility API first (no clipboard involved), then a
    /// paste that puts the clipboard back afterwards.
    @discardableResult
    public static func insert(_ text: String) -> Outcome {
        guard AXIsProcessTrusted() else { copy(text); return .copied }
        if focusedFieldIsSecure() { return .refusedSecureField }
        if setSelectedText(text) { return .typed }
        return paste(text) ? .typed : { copy(text); return .copied }()
    }

    private static func setSelectedText(_ text: String) -> Bool {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let element = focused else { return false }
        let target = element as! AXUIElement
        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(target, kAXSelectedTextAttribute as CFString, &settable) == .success, settable.boolValue else { return false }
        return AXUIElementSetAttributeValue(target, kAXSelectedTextAttribute as CFString, text as CFString) == .success
    }

    private static func copy(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }

    /// Cmd+V with the previous clipboard restored shortly after.
    private static func paste(_ text: String) -> Bool {
        let board = NSPasteboard.general
        let saved = board.pasteboardItems?.map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        } ?? []
        board.clearContents()
        board.setString(text, forType: .string)
        let mine = board.changeCount
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else { return false }
        down.flags = .maskCommand; up.flags = .maskCommand
        down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            // Put the person's clipboard back, unless something else changed it in the meantime.
            guard board.changeCount == mine else { return }
            board.clearContents()
            for item in saved {
                let restored = NSPasteboardItem()
                for (type, data) in item { restored.setData(data, forType: type) }
                board.writeObjects([restored])
            }
        }
        return true
    }
}
