import AppKit
import ORECursor
import OREAgent
import OREVoice
import SwiftUI

@MainActor
final class SettingsModel: ObservableObject {
    let cache: CredentialCache
    var pasteboard: NSPasteboard = .general
    @Published var draft = ""
    @Published var voice: VoiceChoice = .remi
    @Published var customID = ""
    private var savedVoiceID = ElevenLabsConfig.defaultVoiceID
    @Published private(set) var hasSaved = false
    @Published private(set) var message = ""
    @Published private(set) var cursorColor: CursorColorChoice
    var onCursorColorChange: ((CursorColorChoice) -> Void)?
    private let cursorDefaults: UserDefaults

    let dictionary: DictationDictionary
    @Published private(set) var words: [DictionaryEntry] = []
    @Published var heardDraft = ""
    @Published var wordDraft = ""

    init(cache: CredentialCache, dictionary: DictationDictionary = .shared, cursorDefaults: UserDefaults = .standard) {
        self.cache = cache
        self.dictionary = dictionary
        self.cursorDefaults = cursorDefaults
        cursorColor = CursorColorChoice.load(from: cursorDefaults)
        provider = AgentProviders.kind([:], defaults: cursorDefaults)
        sendScreenshotsSarvam = cursorDefaults.bool(forKey: SarvamPrivacy.defaultsKey)
        useGeminiLive = cursorDefaults.bool(forKey: Self.geminiLiveDefaultsKey)
        soundEffects = Self.soundEffectsOn(cursorDefaults)
        words = dictionary.list()
    }

    // MARK: Model provider

    /// Which model answers: Codex (default, streams), opencode with DeepSeek (slower, no streaming) or Gemini.
    /// ORE_PROVIDER in the environment overrides this choice.
    @Published var provider: AgentProviders.Kind = AgentProviders.defaultKind {
        didSet { if provider != oldValue { cursorDefaults.set(provider.rawValue, forKey: AgentProviders.defaultsKey) } }
    }
    /// 'Send screenshots to Sarvam'. Default OFF: a screenshot can show anything on the desktop.
    var onScreenSharingStopped: (() -> Void)?
    @Published var sendScreenshotsSarvam = false {
        didSet {
            guard sendScreenshotsSarvam != oldValue else { return }
            cursorDefaults.set(sendScreenshotsSarvam, forKey: SarvamPrivacy.defaultsKey)
            if !sendScreenshotsSarvam { onScreenSharingStopped?() }
        }
    }
    var providerOverridden: Bool { !(ProcessInfo.processInfo.environment["ORE_PROVIDER"] ?? "").isEmpty }

    // MARK: Gemini

    private static let geminiLiveDefaultsKey = "ore.voice.geminiLive"
    @Published var useGeminiLive: Bool {
        didSet { cursorDefaults.set(useGeminiLive, forKey: Self.geminiLiveDefaultsKey) }
    }
    var geminiLiveOverride: Bool? {
        switch ProcessInfo.processInfo.environment["ORE_VOICE"] {
        case "gemini-live": return true
        case "elevenlabs": return false
        default: return nil
        }
    }
    var geminiLiveEnabled: Bool { geminiLiveOverride ?? useGeminiLive }

    @Published var geminiDraft = ""
    @Published private(set) var geminiSaved = false
    @Published private(set) var geminiMessage = ""
    @Published private(set) var geminiTesting = false
    /// 'Send screenshots to Gemini'. Default OFF: the app cannot tell whether the key is on the free tier.
    @Published var sendScreenshots = false {
        didSet { if sendScreenshots != oldValue { cursorDefaults.set(sendScreenshots, forKey: GeminiPrivacy.defaultsKey) } }
    }
    /// 'Sound effects': slides, thuds, ticks and drips that go with a drawing (the pen and marker sounds are not affected). Default ON.
    static let soundEffectsKey = "ore.soundEffects"
    static func soundEffectsOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.object(forKey: soundEffectsKey) as? Bool ?? true }
    @Published var soundEffects = true {
        didSet { if soundEffects != oldValue { cursorDefaults.set(soundEffects, forKey: Self.soundEffectsKey) } }
    }
    var geminiTest: (String) async -> String = { await GeminiProvider.testKey($0) }

    @Published var sarvamDraft = ""
    @Published private(set) var sarvamSaved = false
    @Published private(set) var sarvamMessage = ""

    func openSarvam() {
        sarvamDraft = ""
        sarvamSaved = SarvamKeychain.read() != nil
        if SarvamKey.clean(ProcessInfo.processInfo.environment[SarvamKey.environmentName]) != nil {
            sarvamMessage = "Using SARVAM_API_KEY from your environment."
        } else {
            sarvamMessage = sarvamSaved ? "Sarvam key saved on this Mac (private file, no password prompts)." : "Paste your Sarvam API key to use the Sarvam provider."
        }
    }

    func pasteSarvam() {
        guard let value = SarvamKey.clean(pasteboard.string(forType: .string)) else { sarvamMessage = "The pasteboard has no text."; return }
        sarvamDraft = value
        sarvamMessage = "Key pasted. Choose Save Sarvam key to store it."
    }

    func saveSarvam() {
        guard let key = SarvamKey.clean(sarvamDraft) else { return }
        do { try SarvamKeychain.write(key); openSarvam() } catch { sarvamMessage = error.localizedDescription }
    }

    func removeSarvam() {
        do { try SarvamKeychain.remove(); openSarvam() } catch { sarvamMessage = error.localizedDescription }
    }

    func openGemini() {
        geminiDraft = ""
        geminiSaved = GeminiKeychain.read() != nil
        sendScreenshots = cursorDefaults.bool(forKey: GeminiPrivacy.defaultsKey)
        if GeminiKey.clean(ProcessInfo.processInfo.environment[GeminiKey.environmentName]) != nil {
            geminiMessage = "Using GEMINI_API_KEY from your environment."
        } else {
            geminiMessage = geminiSaved ? "Gemini key saved on this Mac (private file, no password prompts)." : "Paste a Gemini API key to use Gemini voice or the Gemini model provider."
        }
    }

    func pasteGemini() {
        guard let value = GeminiKey.clean(pasteboard.string(forType: .string)) else { geminiMessage = "The pasteboard has no text."; return }
        geminiDraft = value
        geminiMessage = "Key pasted. Choose Save Gemini key to store it."
    }

    func saveGemini() {
        guard let key = GeminiKey.clean(geminiDraft) else { return }
        do { try GeminiKeychain.write(key); openGemini() } catch { geminiMessage = error.localizedDescription }
    }

    func removeGemini() {
        do { try GeminiKeychain.remove(); openGemini() } catch { geminiMessage = error.localizedDescription }
    }

    /// Tests the typed key, else the environment key, else the saved key, against the models endpoint.
    func testGemini() {
        guard let key = GeminiKey.clean(geminiDraft) ?? GeminiKey.resolve() else { geminiMessage = "No Gemini key to test."; return }
        geminiTesting = true
        geminiMessage = "Testing..."
        Task { @MainActor in
            geminiMessage = await geminiTest(key)
            geminiTesting = false
        }
    }

    func selectCursorColor(_ choice: CursorColorChoice) {
        guard choice != cursorColor else { return }
        choice.save(to: cursorDefaults)
        cursorColor = choice
        onCursorColorChange?(choice)
    }

    var canAddWord: Bool { !wordDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func addWord() {
        guard dictionary.add(original: heardDraft, replacement: wordDraft) else { return }
        heardDraft = ""; wordDraft = ""
        words = dictionary.list()
    }

    func removeWord(_ entry: DictionaryEntry) {
        dictionary.remove(entry)
        words = dictionary.list()
    }

    func open() {
        dictionary.reload()
        words = dictionary.list()
        openGemini()
        openSarvam()
        draft = ""
        let stored = cache.saved
        hasSaved = stored.key != nil
        savedVoiceID = stored.voiceID
        voice = VoiceChoice(voiceID: stored.voiceID)
        customID = voice == .custom ? stored.voiceID : ""
        if ProcessInfo.processInfo.environment["ELEVENLABS_API_KEY"]?.isEmpty == false {
            message = "Using the key from your environment."
        } else {
            message = hasSaved ? "Settings saved on this Mac (private file, no password prompts)." : "Enter or paste an API key."
        }
    }

    var canSave: Bool {
        guard let id = voice.voiceID(custom: customID) else { return false }
        return id != savedVoiceID || CredentialCache.entry(draft) != nil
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
        guard let voiceID = voice.voiceID(custom: customID) else { return }
        let changingOnlyVoice = CredentialCache.entry(draft) == nil
        do {
            try cache.save(draft, voiceID: voiceID)
            open()
            if changingOnlyVoice { message = "Voice preference saved." }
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
    @Environment(\.colorScheme) private var scheme
    private var matte: Color { scheme == .dark ? Color(white: 0.085) : ReferenceStyle.matte }
    private var panel: Color { scheme == .dark ? Color(white: 0.145) : .white }
    @ObservedObject var model: SettingsModel
    var preview = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("ElevenLabs voice").font(.system(size: 26, weight: .medium)).tracking(-0.78)
            Text("Your keys are kept in a private file on this Mac.").font(.system(size: 14)).foregroundStyle(.secondary)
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
            .background(panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ReferenceStyle.divider))
            VStack(alignment: .leading, spacing: 8) {
                Text("Voice").font(.system(size: 13, weight: .medium))
                HStack(spacing: 8) {
                    ForEach(VoiceChoice.allCases) { choice in
                        voiceButton(choice)
                    }
                }
                if model.voice == .custom {
                    if preview {
                        Text(model.customID.isEmpty ? "Enter an ElevenLabs voice ID" : model.customID)
                            .font(.system(.body, design: .monospaced))
                            .padding(.horizontal, 8)
                            .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                            .background(panel, in: RoundedRectangle(cornerRadius: 5))
                    } else {
                        TextField("Custom voice ID", text: $model.customID)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                    }
                    if !model.customID.isEmpty && model.voice.voiceID(custom: model.customID) == nil {
                        Text("Use letters, numbers, dashes or underscores.").font(.caption).foregroundStyle(.red)
                    }
                }
            }
            .padding(12)
            .background(panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ReferenceStyle.divider))
            providerSection
            geminiSection
            Toggle("Sound effects", isOn: $model.soundEffects)
            CursorColorSettings(selection: model.cursorColor, select: model.selectCursorColor)
            dictionarySection
            Text(model.message.isEmpty ? "The key is used for voice requests." : model.message)
                .font(.system(size: 12)).foregroundStyle(.secondary)
            HStack {
                Button("Remove key", action: model.remove).disabled(!model.hasSaved)
                Spacer()
                Button("Save", action: model.save)
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(!model.canSave)
            }
        }
        .padding(22)
        .frame(width: 466)
        .background(matte)
    }

    private var dictionarySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Dictionary").font(.system(size: 13, weight: .medium))
            Text("Fix a word within 20 seconds of dictating it and it is learned. Or add one yourself.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            if model.words.isEmpty {
                Text("No words yet.").font(.system(size: 12)).foregroundStyle(.secondary)
            } else if preview {
                VStack(spacing: 4) { ForEach(model.words.prefix(6)) { wordRow($0) } }
            } else {
                ScrollView { VStack(spacing: 4) { ForEach(model.words) { wordRow($0) } } }.frame(maxHeight: 132)
            }
            HStack(spacing: 8) {
                if preview {
                    previewField(model.heardDraft.isEmpty ? "Heard as (optional)" : model.heardDraft)
                    previewField(model.wordDraft.isEmpty ? "Write as" : model.wordDraft)
                } else {
                    TextField("Heard as (optional)", text: $model.heardDraft).textFieldStyle(.roundedBorder)
                    TextField("Write as", text: $model.wordDraft).textFieldStyle(.roundedBorder)
                        .onSubmit(model.addWord)
                }
                Button("Add", action: model.addWord).disabled(!model.canAddWord)
            }
        }
        .padding(12)
        .background(panel, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ReferenceStyle.divider))
    }

    private func previewField(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
            .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
            .background(matte, in: RoundedRectangle(cornerRadius: 5))
    }

    private func wordRow(_ entry: DictionaryEntry) -> some View {
        HStack(spacing: 8) {
            if let heard = entry.original {
                Text(heard).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                Image(systemName: "arrow.right").font(.system(size: 9)).foregroundStyle(.secondary)
            }
            Text(entry.replacement).font(.system(size: 13, weight: .medium)).lineLimit(1)
            Spacer(minLength: 4)
            Button { model.removeWord(entry) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(.plain).accessibilityLabel("Remove \(entry.replacement)")
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(matte, in: RoundedRectangle(cornerRadius: 6))
    }

    private var providerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Model provider").font(.system(size: 13, weight: .medium))
            Picker("Model provider", selection: $model.provider) {
                Text("Codex").tag(AgentProviders.Kind.codex)
                Text("opencode · DeepSeek").tag(AgentProviders.Kind.opencode)
                Text("Gemini").tag(AgentProviders.Kind.gemini)
                Text("Sarvam · DeepSeek (main)").tag(AgentProviders.Kind.sarvam)
            }
            .labelsHidden().pickerStyle(.menu)
            .disabled(model.providerOverridden)
            Toggle("Send screenshots to Sarvam", isOn: $model.sendScreenshotsSarvam)
            Text("Share the display from Thinking until the answer ends. Sarvam receives a screen image with your question and fresh frames during 3D checks.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                let label = model.sarvamSaved ? "Paste a new key to replace the saved key" : "Paste your Sarvam API key"
                if preview {
                    Text(label).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    KeyField(text: $model.sarvamDraft, placeholder: label, paste: model.pasteSarvam).frame(height: 26)
                        .accessibilityLabel("Sarvam API key")
                }
                Button("Paste", action: model.pasteSarvam)
            }
            HStack(spacing: 8) {
                Button("Save Sarvam key", action: model.saveSarvam).disabled(SarvamKey.clean(model.sarvamDraft) == nil)
                Button("Remove", action: model.removeSarvam).disabled(!model.sarvamSaved)
            }
            Text(model.sarvamMessage).font(.system(size: 12)).foregroundStyle(.secondary)
            Text(model.providerOverridden
                 ? "ORE_PROVIDER is set in the environment, so it decides. Unset it to use this choice."
                 : "Applies from the next question. Sarvam runs DeepSeek V4.1 Flash with the key in SARVAM_API_KEY or the key you save here. Codex streams and answers fastest. opencode with DeepSeek replies only when the whole answer is ready and takes no screenshots. Gemini needs a key below and sends screenshots only if you allow it.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(panel, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ReferenceStyle.divider))
    }

    private var geminiSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Gemini key (optional)").font(.system(size: 13, weight: .medium))
            HStack(spacing: 10) {
                let label = model.geminiSaved ? "Paste a new key to replace the saved key" : "Paste your Gemini API key"
                if preview {
                    Text(label).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    KeyField(text: $model.geminiDraft, placeholder: label, paste: model.pasteGemini).frame(height: 26)
                        .accessibilityLabel("Gemini API key")
                }
                Button("Paste", action: model.pasteGemini)
            }
            HStack(spacing: 8) {
                Button("Save Gemini key", action: model.saveGemini).disabled(GeminiKey.clean(model.geminiDraft) == nil)
                Button("Test", action: model.testGemini).disabled(model.geminiTesting)
                Button("Remove", action: model.removeGemini).disabled(!model.geminiSaved)
            }
            Toggle("Send screenshots to Gemini", isOn: $model.sendScreenshots)
            Text("Off by default. ORE cannot tell if your key is on the free tier, and Google may use free-tier prompts, screenshots included, to improve its products. Turn this on only with a paid key.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("Use Gemini Live voice (experimental)",
                   isOn: Binding(get: { model.geminiLiveEnabled }, set: { model.useGeminiLive = $0 }))
                .disabled(model.geminiLiveOverride != nil)
            Text(model.geminiMessage).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(panel, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ReferenceStyle.divider))
    }

    private func voiceButton(_ choice: VoiceChoice) -> some View {
        let selected = model.voice == choice
        return Button {
            model.voice = choice
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Text(choice.rawValue).font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 2)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? ReferenceStyle.blue : .secondary)
                }
                Text(choice == .remi ? "Bright" : choice == .rachel ? "Classic" : "Voice ID")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .padding(9)
            .background(selected ? ReferenceStyle.blue.opacity(0.18) : matte,
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? ReferenceStyle.blue.opacity(0.5) : ReferenceStyle.divider))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// The explicit responder fallback handles command keys in the accessory window as well as the Edit menu.
struct KeyField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let paste: () -> Void

    final class Field: NSSecureTextField {
        var onPaste: (() -> Void)?
        /// Tests only: pretend this field is the one being edited (a field outside a window has no field editor).
        var treatAsEditing = false

        // In the notch panel (which never activates the app) the first click must still focus this field, so Command-V reaches it.
        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.makeKey()
            window?.makeFirstResponder(self)
            super.mouseDown(with: event)
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            // AppKit offers a key equivalent to EVERY view in the window until one takes it, so the first key field (ElevenLabs) took
            // every Command-V, whichever field had focus. Only the field being edited may act.
            guard currentEditor() != nil || treatAsEditing else { return super.performKeyEquivalent(with: event) }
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
