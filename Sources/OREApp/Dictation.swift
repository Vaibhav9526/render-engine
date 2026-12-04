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
    public static func prepare(_ raw: String, replacing learned: [DictionaryEntry] = []) -> String? {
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
        // No em dashes in typed text (they read as machine-written): a dash used as punctuation becomes a comma.
        text = text.replacingOccurrences(of: " — ", with: ", ").replacingOccurrences(of: " – ", with: ", ").replacingOccurrences(of: "—", with: ", ")
        var collapsed = text.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Words the person corrected before come out right now (whole words only).
        if !learned.isEmpty { collapsed = DictationDictionary.apply(learned, to: collapsed) }
        return collapsed.isEmpty ? nil : collapsed
    }
}

/// Where dictated text is going: the field that had the focus when the keys went down.
public struct DictationTarget {
    let pid: pid_t
    public let bundleID: String?
    public let appName: String?
    let element: AXUIElement?
    public let role: String?
    public let isSecure: Bool
    public let isSingleLine: Bool
    let frame: CGRect?
    let valueBefore: String?

    static let terminals: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
                                         "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm"]
    /// Apps whose fields cannot be read back, so text is pasted without verifying it landed.
    static let blindPaste: Set<String> = terminals.union(["com.tencent.xinWeChat", "com.tencent.WeWorkMac", "com.microsoft.teams2",
                                                          "com.openai.chat", "com.sublimetext.4"])

    public var isTerminal: Bool { bundleID.map { Self.terminals.contains($0) } ?? false }
    public var needsBlindPaste: Bool { bundleID.map { Self.blindPaste.contains($0) } ?? false }
}

/// Types text into whatever field has the focus.
@MainActor
public enum TextInserter {
    public enum Outcome: Equatable {
        /// Typed or pasted. `verified` is true when the field was read back and the text was there, false when it was read and
        /// was not, nil when the field cannot be read.
        case typed(verified: Bool?)
        /// Not typed; the text is on the clipboard for the person to paste, with the reason.
        case copied(reason: String)
        /// Refused on purpose (a password field).
        case refusedSecureField
    }

    public static var canType: Bool { AXIsProcessTrusted() }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func focusedElement() -> AXUIElement? {
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let element = focused else { return nil }
        return (element as! AXUIElement)
    }

    /// Reads the focused field now (call when the keys go down). Chromium and Electron only expose their text fields when asked.
    public static func captureTarget() -> DictationTarget {
        let app = NSWorkspace.shared.frontmostApplication
        let pid = app?.processIdentifier ?? 0
        if AXIsProcessTrusted(), pid != 0 {
            let application = AXUIElementCreateApplication(pid)
            AXUIElementSetAttributeValue(application, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(application, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
        var element: AXUIElement?
        var role: String?
        var secure = false
        var frame: CGRect?
        var value: String?
        if AXIsProcessTrusted(), let focused = focusedElement() {
            element = focused
            role = string(focused, kAXRoleAttribute as String)
            let subrole = string(focused, kAXSubroleAttribute as String)
            secure = role == "AXSecureTextField" || subrole == (kAXSecureTextFieldSubrole as String)
            value = secure ? nil : string(focused, kAXValueAttribute as String)
            var position: CFTypeRef?, size: CFTypeRef?
            if AXUIElementCopyAttributeValue(focused, kAXPositionAttribute as CFString, &position) == .success,
               AXUIElementCopyAttributeValue(focused, kAXSizeAttribute as CFString, &size) == .success {
                var p = CGPoint.zero, z = CGSize.zero
                AXValueGetValue(position as! AXValue, .cgPoint, &p); AXValueGetValue(size as! AXValue, .cgSize, &z)
                frame = CGRect(origin: p, size: z)
            }
        }
        // Single-line: a text field, combo box or search field, or a short field of any kind.
        let singleLine = role == "AXTextField" || role == "AXComboBox" || (frame.map { $0.height < 40 } ?? false)
        return DictationTarget(pid: pid, bundleID: app?.bundleIdentifier, appName: app?.localizedName, element: element, role: role,
                               isSecure: secure, isSingleLine: singleLine && role != "AXTextArea", frame: frame, valueBefore: value)
    }

    /// True if the focus is still on the field captured at the start (the same element, or one with the same role and frame).
    public static func stillFocused(_ target: DictationTarget) -> Bool {
        guard AXIsProcessTrusted() else { return true }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid else { return false }
        guard let now = focusedElement(), let before = target.element else { return target.element == nil }
        if CFEqual(now, before) { return true }
        // Some apps hand out a new element object for the same field: accept it if role and frame match.
        let role = string(now, kAXRoleAttribute as String)
        return role == target.role && role != nil
    }

    /// True while the focus is still on the target's field (the correction watcher stops when it moves).
    public static func focusIsStill(on target: DictationTarget) -> Bool { stillFocused(target) }

    /// Types `text` into the target. Order: refuse password fields and secure input; refuse if the focus moved; type into
    /// single-line fields; paste (hidden from clipboard managers, clipboard restored) into multi-line fields, terminals and
    /// apps that cannot be read; fall back to the clipboard.
    @discardableResult
    public static func insert(_ text: String, into target: DictationTarget) -> Outcome {
        guard AXIsProcessTrusted() else { copy(text); return .copied(reason: "Accessibility is not allowed") }
        if target.isSecure { return .refusedSecureField }
        if IsSecureEventInputEnabled() { copy(text); return .copied(reason: "secure input is on") }
        guard stillFocused(target) else { copy(text); return .copied(reason: "the focus moved to another field") }
        let singleLineText = text.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
        let typed: Bool
        if target.isTerminal || target.isSingleLine {
            typed = target.isTerminal ? paste(singleLineText) : type(singleLineText)
        } else {
            typed = paste(text)
        }
        guard typed else { copy(text); return .copied(reason: "typing was not possible") }
        if target.needsBlindPaste { return .typed(verified: nil) }
        return .typed(verified: verify(text, target: target))
    }

    /// Reads the field back shortly after to see whether the text arrived. nil when it cannot be read.
    private static func verify(_ text: String, target: DictationTarget) -> Bool? {
        guard let element = target.element, target.valueBefore != nil else { return nil }
        Thread.sleep(forTimeInterval: 0.12)
        guard let after = string(element, kAXValueAttribute as String) else { return nil }
        let tail = String(text.suffix(min(12, text.count)))
        return after.contains(tail)
    }

    private static func copy(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }

    /// Types the text as key events with a unicode payload (no clipboard, layout independent), a few characters at a time.
    private static func type(_ text: String) -> Bool {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return false }
        let units = Array(text.utf16)
        var index = 0
        while index < units.count {
            let end = min(index + 16, units.count)
            var chunk = Array(units[index..<end])
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else { return false }
            down.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
            up.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
            down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap)
            index = end
            Thread.sleep(forTimeInterval: 0.004)
        }
        return true
    }

    /// Cmd+V with the text marked transient and concealed (clipboard managers skip it) and the previous clipboard put back
    /// once the paste has had time to land.
    private static func paste(_ text: String) -> Bool {
        let board = NSPasteboard.general
        let saved = board.pasteboardItems?.map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        } ?? []
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        for marker in ["org.nspasteboard.TransientType", "org.nspasteboard.ConcealedType", "org.nspasteboard.source"] {
            item.setData(Data(), forType: NSPasteboard.PasteboardType(marker))
        }
        board.writeObjects([item])
        let mine = board.changeCount
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else { return false }
        down.flags = .maskCommand; up.flags = .maskCommand
        down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap)
        // Slow apps read the clipboard late: wait before putting the person's clipboard back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            guard board.changeCount == mine else { return }
            board.clearContents()
            for saved in saved {
                let restored = NSPasteboardItem()
                for (type, data) in saved { restored.setData(data, forType: type) }
                board.writeObjects([restored])
            }
        }
        return true
    }
}
