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

/// A first-run window that asks for the permissions ORE needs. It re-reads them once a second and closes with Done.
public final class OnboardingWindow: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let summary = NSTextField(labelWithString: "")
    private let done = NSButton(title: "Done", target: nil, action: nil)
    private var marks: [NSTextField] = []
    private var timer: Timer?
    /// Called after the user presses Done, which is only possible once every permission is granted.
    public var onFinished: (() -> Void)?

    public override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 360), styleMask: [.titled, .closable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = "Welcome"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.delegate = self
        build()
        refresh()
    }

    deinit { timer?.invalidate() }

    private func label(_ text: String, _ frame: NSRect, size: CGFloat, weight: NSFont.Weight = .regular,
                       color: NSColor = .labelColor) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: size, weight: weight)
        l.textColor = color
        l.maximumNumberOfLines = 0
        l.lineBreakMode = .byWordWrapping
        l.frame = frame
        return l
    }

    private func build() {
        let content = window.contentView!
        content.addSubview(label("Welcome to ORE", NSRect(x: 20, y: 312, width: 480, height: 28), size: 22, weight: .semibold))
        content.addSubview(label("ORE needs three permissions to hear you, see your screen and notice your shortcut.",
                                 NSRect(x: 20, y: 262, width: 480, height: 40), size: 13, color: .secondaryLabelColor))

        for kind in Kind.allCases {
            let base = 200 - CGFloat(kind.rawValue) * 64
            let mark = label("", NSRect(x: 20, y: base + 30, width: 20, height: 18), size: 14, weight: .semibold)
            marks.append(mark)
            content.addSubview(mark)
            content.addSubview(label(kind.name, NSRect(x: 46, y: base + 30, width: 260, height: 18), size: 13, weight: .medium))
            content.addSubview(label(kind.reason, NSRect(x: 46, y: base, width: 260, height: 28), size: 11,
                                     color: .secondaryLabelColor))

            let allow = NSButton(title: "Allow", target: self, action: #selector(allow(_:)))
            allow.frame = NSRect(x: 318, y: base + 14, width: 64, height: 24)
            allow.bezelStyle = .rounded
            allow.controlSize = .small
            allow.tag = kind.rawValue
            content.addSubview(allow)

            let settings = NSButton(title: "Open Settings", target: self, action: #selector(openSettings(_:)))
            settings.frame = NSRect(x: 390, y: base + 14, width: 110, height: 24)
            settings.bezelStyle = .rounded
            settings.controlSize = .small
            settings.tag = kind.rawValue
            content.addSubview(settings)
        }

        summary.frame = NSRect(x: 20, y: 22, width: 360, height: 18)
        summary.font = .systemFont(ofSize: 12)
        summary.textColor = .secondaryLabelColor
        content.addSubview(summary)

        done.frame = NSRect(x: 400, y: 14, width: 100, height: 30)
        done.bezelStyle = .rounded
        done.keyEquivalent = "\r"
        done.target = self
        done.action = #selector(finish)
        content.addSubview(done)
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

    /// Re-reads the permissions and updates the marks, the summary line and the Done button.
    private func refresh() {
        let state = PermissionState.current()
        for kind in Kind.allCases {
            let granted = kind.status(in: state) == .granted
            marks[kind.rawValue].stringValue = granted ? "\u{2713}" : "\u{2013}"
            marks[kind.rawValue].textColor = granted ? .systemGreen : .tertiaryLabelColor
        }
        summary.stringValue = PermissionState.summary(state)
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
