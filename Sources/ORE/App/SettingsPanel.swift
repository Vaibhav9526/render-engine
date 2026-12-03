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
    /// How the status line is coloured: neutral (grey), accepted (green) or rejected (red).
    private enum Tone {
        case neutral, accepted, rejected

        var color: NSColor {
            switch self {
            case .neutral: return .secondaryLabelColor
            case .accepted: return .systemGreen
            case .rejected: return .systemRed
            }
        }
    }

    private let window: NSWindow
    private let keyField = EditableSecureField(frame: .zero)
    private let voiceField = EditableField(frame: .zero)
    /// Where the Paste button reads from (injectable for tests, so they never touch the user's clipboard).
    public var pasteboard: NSPasteboard = .general
    private let status = WindowStyle.label("", size: 12, color: .secondaryLabelColor)
    private let statusDot = SurfaceView(radius: 4)
    public var onChange: (() -> Void)?

    public override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 440),
                          styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.title = "ORE Settings"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.delegate = self
        Self.installEditMenu()
        build()
        refreshStatus()
    }

    /// A rounded card holding one text control, with the control inset from the card's edges.
    private func fieldCard(_ field: NSTextField, trailing: NSView? = nil) -> NSView {
        let card = WindowStyle.card()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 14)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let views: [NSView] = trailing.map { [field, $0] } ?? [field]
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = WindowStyle.grid
        WindowStyle.pin(row, into: card, insets: NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 8))
        return card
    }

    /// A caption above a control, grouped as one vertical section.
    private func section(_ title: String, _ content: NSView) -> NSView {
        WindowStyle.column([WindowStyle.label(title, size: 13, weight: .medium), content], spacing: WindowStyle.grid)
    }

    private func build() {
        let root = WindowStyle.install(in: window)
        let header = WindowStyle.header(title: "ElevenLabs voice",
                                        subtitle: "Your API key is stored in the macOS Keychain, and checked with ElevenLabs when you save it.")

        keyField.placeholderString = KeyStore.read(ElevenLabsConfig.keyAccount).map { "\(KeyStore.masked($0))  (saved, paste a new key to replace)" } ?? "sk_…"
        let paste = NSButton(title: "Paste", target: self, action: #selector(pasteClipboard))
        paste.bezelStyle = .rounded
        let keySection = section("API key", fieldCard(keyField, trailing: paste))

        voiceField.placeholderString = "21m00Tcm4TlvDq8ikWAM (Rachel)"
        voiceField.stringValue = KeyStore.read(ElevenLabsConfig.voiceAccount) ?? ""
        let voiceSection = section("Voice ID (optional)", fieldCard(voiceField))

        statusDot.widthAnchor.constraint(equalToConstant: 8).isActive = true
        statusDot.heightAnchor.constraint(equalToConstant: 8).isActive = true
        status.maximumNumberOfLines = 2
        let statusRow = NSView()
        statusRow.translatesAutoresizingMaskIntoConstraints = false
        statusRow.addSubview(statusDot)
        statusRow.addSubview(status)
        status.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            statusDot.leadingAnchor.constraint(equalTo: statusRow.leadingAnchor),
            statusDot.topAnchor.constraint(equalTo: statusRow.topAnchor, constant: 4),
            status.leadingAnchor.constraint(equalTo: statusDot.trailingAnchor, constant: WindowStyle.grid),
            status.trailingAnchor.constraint(equalTo: statusRow.trailingAnchor),
            status.topAnchor.constraint(equalTo: statusRow.topAnchor),
            status.bottomAnchor.constraint(equalTo: statusRow.bottomAnchor),
        ])

        let remove = WindowStyle.secondaryButton("Remove key", textColor: .systemRed, target: self, action: #selector(remove))
        let save = WindowStyle.primaryButton("Save", target: self, action: #selector(save))
        save.keyEquivalent = "\r"
        // Remove key on the left and Save on the right, both 28 points tall and on one centre line.
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let buttons = NSStackView(views: [remove, spacer, save])
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = WindowStyle.grid

        let page = WindowStyle.column([header, keySection, voiceSection, statusRow, buttons], spacing: WindowStyle.grid * 2)
        page.setCustomSpacing(WindowStyle.inset, after: header)
        WindowStyle.fit(page, in: window, root: root, width: 480)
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
            setStatus("The clipboard has no text to paste.", .neutral)
            return
        }
        keyField.stringValue = text
        setStatus("Pasted \(text.count) characters. Press Save.", .neutral)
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

    private func setStatus(_ text: String, _ tone: Tone) {
        status.stringValue = text
        status.textColor = tone == .neutral ? .secondaryLabelColor : .labelColor
        statusDot.fill = tone.color
    }

    private func refreshStatus() {
        if ProcessInfo.processInfo.environment["ELEVENLABS_API_KEY"] != nil {
            setStatus("Using ELEVENLABS_API_KEY from the environment (it overrides the saved key).", .neutral)
        } else if let k = KeyStore.read(ElevenLabsConfig.keyAccount) {
            setStatus("Saved in Keychain: \(KeyStore.masked(k))", .accepted)
        } else {
            setStatus("No key saved yet. Paste one above and press Save.", .neutral)
        }
    }

    /// A PNG of the window's content as it looks now, rendered offscreen at 2x, for checking the design without opening it.
    public func previewPNG() -> Data? {
        guard let content = window.contentView else { return nil }
        return WindowStyle.pngSnapshot(of: content)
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
            setStatus("Could not save: \(error)", .rejected)
            return
        }
        keyField.stringValue = ""
        guard let saved = KeyStore.read(ElevenLabsConfig.keyAccount) else { refreshStatus(); return }
        setStatus("Saved \(KeyStore.masked(saved)). Checking with ElevenLabs…", .neutral)
        onChange?()
        Task { @MainActor in
            switch await ElevenLabsConfig.validate(key: saved) {
            case true?: setStatus("Saved \(KeyStore.masked(saved)). ElevenLabs accepted the key.", .accepted)
            case false?: setStatus("Saved \(KeyStore.masked(saved)), but ElevenLabs rejected it (check the key and its permissions).", .rejected)
            case nil: setStatus("Saved \(KeyStore.masked(saved)). Could not reach ElevenLabs to check it.", .neutral)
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
