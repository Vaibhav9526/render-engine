import AppKit
import SwiftUI

@MainActor
final class SettingsModel: ObservableObject {
    let cache: CredentialCache
    var pasteboard: NSPasteboard = .general
    @Published var draft = ""
    @Published private(set) var hasSaved = false
    @Published private(set) var message = ""

    init(cache: CredentialCache) {
        self.cache = cache
    }

    func open() {
        draft = ""
        hasSaved = cache.savedKey != nil
        if ProcessInfo.processInfo.environment["ELEVENLABS_API_KEY"]?.isEmpty == false {
            message = "Using the key from your environment."
        } else {
            message = hasSaved ? "Key saved in the macOS Keychain." : "Enter or paste an API key."
        }
    }

    func paste() {
        guard let value = CredentialCache.entry(pasteboard.string(forType: .string)) else {
            message = "The pasteboard has no text."
            return
        }
        draft = value
        message = "Key pasted. Choose Save to store it."
    }

    func save() {
        do {
            try cache.save(draft)
            open()
        } catch { message = error.localizedDescription }
    }

    func remove() {
        do {
            try cache.clear()
            open()
        } catch { message = error.localizedDescription }
    }

    static func installMenus() {
        let menu = NSApp.mainMenu ?? NSMenu()
        if menu.items.isEmpty {
            let app = NSMenuItem(title: "ORE", action: nil, keyEquivalent: "")
            let appMenu = NSMenu(title: "ORE")
            appMenu.addItem(withTitle: "Quit ORE", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            app.submenu = appMenu
            menu.addItem(app)
        }
        if menu.item(withTitle: "Edit") == nil {
            let item = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
            let edit = NSMenu(title: "Edit")
            edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
            edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
            edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
            item.submenu = edit
            menu.addItem(item)
        }
        NSApp.mainMenu = menu
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    var preview = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("ElevenLabs voice").font(.system(size: 26, weight: .medium)).tracking(-0.78)
            Text("Store your API key in the macOS Keychain.").font(.system(size: 14)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                Text("API key").font(.system(size: 13, weight: .medium))
                HStack(spacing: 10) {
                    let label = model.hasSaved ? "Paste a new key to replace the saved key" : "Paste or enter your API key"
                    if preview {
                        Text(label).font(.system(size: 13)).foregroundStyle(.secondary)
                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        KeyField(text: $model.draft, placeholder: label, paste: model.paste).frame(height: 26)
                            .accessibilityLabel("ElevenLabs API key")
                    }
                    Button("Paste", action: model.paste)
                }
            }
            .padding(12)
            .background(.white, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ReferenceStyle.divider))
            Text(model.message.isEmpty ? "The key is used for voice requests." : model.message)
                .font(.system(size: 12)).foregroundStyle(.secondary)
            HStack {
                Button("Remove key", action: model.remove).disabled(!model.hasSaved)
                Spacer()
                Button("Save", action: model.save)
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(CredentialCache.entry(model.draft) == nil)
            }
        }
        .padding(22)
        .frame(width: 466)
        .background(ReferenceStyle.matte)
        .environment(\.colorScheme, .light)
    }
}

/// The explicit responder fallback handles command keys in the accessory window as well as the Edit menu.
struct KeyField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let paste: () -> Void

    final class Field: NSSecureTextField {
        var onPaste: (() -> Void)?

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else {
                return super.performKeyEquivalent(with: event)
            }
            let action: Selector
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "v":
                if let onPaste { onPaste(); return true }
                action = #selector(NSText.paste(_:))
            case "c": action = #selector(NSText.copy(_:))
            case "x": action = #selector(NSText.cut(_:))
            case "a": action = #selector(NSText.selectAll(_:))
            default: return super.performKeyEquivalent(with: event)
            }
            guard let editor = currentEditor() else { return super.performKeyEquivalent(with: event) }
            return NSApp.sendAction(action, to: editor, from: self)
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        init(_ text: Binding<String>) { self.text = text }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { text.wrappedValue = field.stringValue }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($text) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator
        field.onPaste = paste
        field.font = .systemFont(ofSize: 13)
        field.setAccessibilityLabel("ElevenLabs API key")
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.text = $text
        field.placeholderString = placeholder
        if field.stringValue != text {
            field.stringValue = text
            field.currentEditor()?.string = text
        }
    }
}
