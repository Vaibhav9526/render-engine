import AppKit

/// A small window to paste an ElevenLabs key. It is saved to the Keychain and checked against the API.
public final class SettingsPanel: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let keyField = NSSecureTextField(frame: .zero)
    private let voiceField = NSTextField(frame: .zero)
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

        let save = NSButton(title: "Save", target: self, action: #selector(save))
        save.keyEquivalent = "\r"
        save.frame = NSRect(x: 360, y: 20, width: 80, height: 30)
        let remove = NSButton(title: "Remove key", target: self, action: #selector(remove))
        remove.frame = NSRect(x: 20, y: 20, width: 110, height: 30)
        content.addSubview(save)
        content.addSubview(remove)
    }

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
