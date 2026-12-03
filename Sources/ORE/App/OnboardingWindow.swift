import AppKit
import AVFoundation
import CoreGraphics

/// The three permissions ORE asks for, in the order they appear in the window.
private enum Kind: Int, CaseIterable {
    case microphone, screenRecording, inputMonitoring

    var name: String {
        switch self {
        case .microphone: return "Microphone"
        case .screenRecording: return "Screen Recording"
        case .inputMonitoring: return "Input Monitoring"
        }
    }

    var reason: String {
        switch self {
        case .microphone: return "Hear your question"
        case .screenRecording: return "See what is on your screen so I can point at it"
        case .inputMonitoring: return "Notice when you hold Control+Option"
        }
    }

    /// An extra line for the permission that is not needed for the basic flow.
    var caption: String? {
        switch self {
        case .inputMonitoring: return "Optional: only for the Control+Option hotkey. You can also start listening from the menu bar."
        default: return nil
        }
    }

    /// SF Symbol and accent colour for the permission's icon tile.
    var symbol: String {
        switch self {
        case .microphone: return "mic.fill"
        case .screenRecording: return "display"
        case .inputMonitoring: return "keyboard"
        }
    }

    var tint: NSColor {
        switch self {
        case .microphone: return .systemPink
        case .screenRecording: return .systemBlue
        case .inputMonitoring: return .systemPurple
        }
    }

    /// The System Settings pane that lists this permission.
    var settingsURL: String {
        switch self {
        case .microphone: return "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .screenRecording: return "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case .inputMonitoring: return "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        }
    }

    func status(in state: PermissionState) -> PermissionState.Status {
        switch self {
        case .microphone: return state.microphone
        case .screenRecording: return state.screenRecording
        case .inputMonitoring: return state.inputMonitoring
        }
    }
}

/// One permission as a card: icon, name, reason, status pill and the actions for it.
private final class PermissionCard: SurfaceView {
    let allowButton: NSButton
    private let pill = StatusPill()

    init(kind: Kind, target: AnyObject, allow: Selector, openSettings: Selector) {
        allowButton = WindowStyle.primaryButton("Allow", target: target, action: allow, size: .small)
        allowButton.tag = kind.rawValue
        super.init(radius: 12)
        fill = NSColor.labelColor.withAlphaComponent(0.04)
        border = NSColor.separatorColor

        let settings = WindowStyle.linkButton("Open Settings", target: target, action: openSettings)
        settings.tag = kind.rawValue

        let texts = [WindowStyle.label(kind.name, size: 15, weight: .semibold),
                     WindowStyle.label(kind.reason, size: 13, color: .secondaryLabelColor)]
            + (kind.caption.map { [WindowStyle.label($0, size: 12, color: .tertiaryLabelColor)] } ?? [])
        let textStack = NSStackView(views: texts)
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.setCustomSpacing(4, after: texts[1])

        // One control column with a fixed right edge. Allow is never removed, only hidden, so every card
        // has the same pill and the same button positions.
        let actions = NSStackView(views: [allowButton, settings])
        actions.orientation = .horizontal
        actions.alignment = .centerY
        actions.spacing = WindowStyle.grid
        let controls = NSStackView(views: [pill, actions])
        controls.orientation = .vertical
        controls.alignment = .trailing
        controls.spacing = WindowStyle.grid

        // The spacer takes all spare width, so the controls stay on the fixed right edge in every card.
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let row = NSStackView(views: [WindowStyle.iconTile(symbol: kind.symbol, tint: kind.tint), textStack, spacer, controls])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 14
        WindowStyle.pin(row, into: self, insets: NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 24))
    }

    required init?(coder: NSCoder) { fatalError("PermissionCard is built in code") }

    func update(granted: Bool) {
        pill.set(granted ? "Allowed" : "Not allowed", color: granted ? .systemGreen : .systemOrange)
        // Enabled state first: the button's own dimming sets alphaValue, and hiding must win over it.
        allowButton.isEnabled = !granted
        allowButton.alphaValue = granted ? 0 : 1
    }
}

/// A first-run window that asks for the permissions ORE needs. It re-reads them once a second and closes with Done.
public final class OnboardingWindow: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private var cards: [PermissionCard] = []
    private let progress = WindowStyle.label("", size: 13, color: .secondaryLabelColor)
    private let done = WindowStyle.primaryButton("Done", target: nil, action: nil)
    private var timer: Timer?
    /// Called after the user presses Done, which is only possible once every permission is granted.
    public var onFinished: (() -> Void)?

    public override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 500),
                          styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.title = "Welcome"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.delegate = self
        build()
        refresh()
    }

    deinit { timer?.invalidate() }

    private func build() {
        let root = WindowStyle.install(in: window)
        let header = WindowStyle.header(title: "Welcome to ORE",
                                        subtitle: "ORE needs three permissions to hear you, see your screen and notice your shortcut.")

        for kind in Kind.allCases {
            cards.append(PermissionCard(kind: kind, target: self, allow: #selector(allow(_:)),
                                        openSettings: #selector(openSettings(_:))))
        }
        let cardStack = WindowStyle.column(cards, spacing: WindowStyle.grid)

        done.keyEquivalent = "\r"
        done.target = self
        done.action = #selector(finish)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let footer = NSStackView(views: [progress, spacer, done])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = WindowStyle.grid

        let page = WindowStyle.column([header, cardStack, footer], spacing: WindowStyle.inset)
        page.setCustomSpacing(WindowStyle.inset, after: header)
        WindowStyle.fit(page, in: window, root: root, width: 560)
    }

    /// A PNG of the window's content as it looks now, rendered offscreen at 2x, for checking the design without opening it.
    /// `assuming` fixes the permission state for the render (for checking the all-granted and none-granted looks).
    public func previewPNG(assuming state: PermissionState? = nil) -> Data? {
        refresh(state ?? PermissionState.current())
        guard let content = window.contentView else { return nil }
        return WindowStyle.pngSnapshot(of: content)
    }

    /// Shows the window, starts the one-second refresh and brings the app forward.
    public func show() {
        refresh()
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
        }
        NSApp.activate(ignoringOtherApps: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    public func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
    }

    /// Re-reads the permissions and updates the cards, the progress line and the Done button.
    private func refresh(_ state: PermissionState = PermissionState.current()) {
        var granted = 0
        for kind in Kind.allCases {
            let isGranted = kind.status(in: state) == .granted
            cards[kind.rawValue].update(granted: isGranted)
            if isGranted { granted += 1 }
        }
        progress.stringValue = "\(granted) of 3 allowed"
        // Input Monitoring only powers the global hotkey; the menu bar can start listening without it.
        done.isEnabled = state.canUseWithoutHotkey
        done.title = state.allGranted ? "Done" : "Continue without hotkey"
    }

    @objc private func allow(_ sender: NSButton) {
        switch Kind.allCases[sender.tag] {
        case .microphone: AVCaptureDevice.requestAccess(for: .audio) { _ in }
        case .screenRecording: _ = CGRequestScreenCaptureAccess()
        case .inputMonitoring: _ = CGRequestListenEventAccess()
        }
        refresh()
    }

    @objc private func openSettings(_ sender: NSButton) {
        guard let url = URL(string: Kind.allCases[sender.tag].settingsURL) else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func finish() {
        window.close()
        onFinished?()
    }
}
