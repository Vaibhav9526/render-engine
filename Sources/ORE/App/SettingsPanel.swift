import AppKit

/// Menu-bar-only apps have no Edit menu, so the system never routes Command-V/C/X/A to a text field.
/// These fields handle those shortcuts themselves.
private func handleEditShortcut(_ event: NSEvent, for field: NSTextField) -> Bool {
    guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
          let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
    let action: Selector
    switch key {
    case "v": action = #selector(NSText.paste(_:))
    case "c": action = #selector(NSText.copy(_:))
    case "x": action = #selector(NSText.cut(_:))
    case "a": action = #selector(NSText.selectAll(_:))
    default: return false
    }
    if field.currentEditor() == nil { field.window?.makeFirstResponder(field) }
    return NSApp.sendAction(action, to: field.currentEditor(), from: field)
}

private final class EditableField: NSTextField {
    override func performKeyEquivalent(with event: NSEvent) -> Bool { handleEditShortcut(event, for: self) || super.performKeyEquivalent(with: event) }
}

private final class EditableSecureField: NSSecureTextField {
    override func performKeyEquivalent(with event: NSEvent) -> Bool { handleEditShortcut(event, for: self) || super.performKeyEquivalent(with: event) }
}

/// A small window to paste an ElevenLabs key. It is saved to the Keychain and checked against the API.
public final class SettingsPanel: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let keyField = EditableSecureField(frame: .zero)
    private let voiceField = EditableField(frame: .zero)
    /// Where the Paste button reads from (injectable for tests, so they never touch the user's clipboard).
    public var pasteboard: NSPasteboard = .general
    private let status = NSTextField(labelWithString: "")
    public var onChange: (() -> Void)?

    public override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 232), styleMask: [.titled, .closable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = "ORE Settings"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.delegate = self
        Self.installEditMenu()
        build()
        refreshStatus()
    }

    private func label(_ text: String, _ y: CGFloat) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: 12, weight: .medium)
        l.frame = NSRect(x: 20, y: y, width: 420, height: 16)
        return l
    }

    private func build() {
        let content = window.contentView!
        content.addSubview(label("ElevenLabs API key (development key)", 196))
        keyField.frame = NSRect(x: 20, y: 166, width: 420, height: 24)
        keyField.placeholderString = "sk_…"
        content.addSubview(keyField)

        content.addSubview(label("Voice ID (optional)", 138))
        voiceField.frame = NSRect(x: 20, y: 108, width: 420, height: 24)
        voiceField.placeholderString = "21m00Tcm4TlvDq8ikWAM (Rachel)"
        voiceField.stringValue = KeyStore.read(ElevenLabsConfig.voiceAccount) ?? ""
        content.addSubview(voiceField)

        status.frame = NSRect(x: 20, y: 66, width: 420, height: 32)
        status.font = .systemFont(ofSize: 12)
        status.maximumNumberOfLines = 2
        status.lineBreakMode = .byWordWrapping
        content.addSubview(status)

        let paste = NSButton(title: "Paste", target: self, action: #selector(pasteClipboard))
        paste.frame = NSRect(x: 366, y: 196, width: 74, height: 22)
        paste.bezelStyle = .rounded
        paste.controlSize = .small
        content.addSubview(paste)

        let save = NSButton(title: "Save", target: self, action: #selector(save))
        save.keyEquivalent = "\r"
        save.frame = NSRect(x: 360, y: 20, width: 80, height: 30)
        let remove = NSButton(title: "Remove key", target: self, action: #selector(remove))
        remove.frame = NSRect(x: 20, y: 20, width: 110, height: 30)
        content.addSubview(save)
        content.addSubview(remove)
    }

    /// An Edit menu so the standard text shortcuts exist for this accessory app.
    private static func installEditMenu() {
        guard NSApp.mainMenu?.item(withTitle: "Edit") == nil else { return }
        let main = NSApp.mainMenu ?? NSMenu()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let item = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        item.submenu = edit
        main.addItem(item)
        NSApp.mainMenu = main
    }

    /// Put the clipboard's text into the key field, trimmed. Works even if keyboard shortcuts do not.
    @objc public func pasteClipboard() {
        guard let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            status.stringValue = "The clipboard has no text to paste."
            return
        }
        keyField.stringValue = text
        status.stringValue = "Pasted \(text.count) characters. Press Save."
        window.makeFirstResponder(keyField)
    }

    /// For tests: deliver Command+<key> to the key field the way a real key press would. Returns whether it was handled.
    public func simulateCommandKey(_ key: String) -> Bool {
        window.orderFront(nil)
        window.makeFirstResponder(keyField)
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                           windowNumber: window.windowNumber, context: nil, characters: key,
                                           charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0) else { return false }
        return keyField.performKeyEquivalent(with: event)
    }

    /// For tests: the current contents of the key field.
    public var enteredKey: String { keyField.stringValue }

    private func refreshStatus() {
        if ProcessInfo.processInfo.environment["ELEVENLABS_API_KEY"] != nil {
            status.stringValue = "Using ELEVENLABS_API_KEY from the environment (it overrides the saved key)."
        } else if let k = KeyStore.read(ElevenLabsConfig.keyAccount) {
            status.stringValue = "Saved in Keychain: \(KeyStore.masked(k))"
        } else {
            status.stringValue = "No key saved yet. Paste one above and press Save."
        }
    }

    public func show() {
        refreshStatus()
        NSApp.activate(ignoringOtherApps: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func save() {
        let key = keyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let voice = voiceField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if !key.isEmpty { try KeyStore.write(key, account: ElevenLabsConfig.keyAccount) }
            if voice.isEmpty { KeyStore.delete(ElevenLabsConfig.voiceAccount) } else { try KeyStore.write(voice, account: ElevenLabsConfig.voiceAccount) }
        } catch {
            status.stringValue = "Could not save: \(error)"
            return
        }
        keyField.stringValue = ""
        guard let saved = KeyStore.read(ElevenLabsConfig.keyAccount) else { refreshStatus(); return }
        status.stringValue = "Saved \(KeyStore.masked(saved)). Checking with ElevenLabs…"
        onChange?()
        Task { @MainActor in
            switch await ElevenLabsConfig.validate(key: saved) {
            case true?: status.stringValue = "Saved \(KeyStore.masked(saved)). ElevenLabs accepted the key."
            case false?: status.stringValue = "Saved \(KeyStore.masked(saved)), but ElevenLabs rejected it (check the key and its permissions)."
            case nil: status.stringValue = "Saved \(KeyStore.masked(saved)). Could not reach ElevenLabs to check it."
            }
        }
    }

    @objc private func remove() {
        KeyStore.delete(ElevenLabsConfig.keyAccount)
        keyField.stringValue = ""
        refreshStatus()
        onChange?()
    }
}
