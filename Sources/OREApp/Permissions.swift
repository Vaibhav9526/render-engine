import AppKit
import AVFoundation
import CoreGraphics

public struct PermissionState: Equatable {
    public var microphone: Bool
    public var screenRecording: Bool
    public var inputMonitoring: Bool

    public init(microphone: Bool, screenRecording: Bool, inputMonitoring: Bool) {
        self.microphone = microphone
        self.screenRecording = screenRecording
        self.inputMonitoring = inputMonitoring
    }

    public var canContinue: Bool { microphone && screenRecording }

    static func current() -> Self {
        Self(microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
             screenRecording: CGPreflightScreenCaptureAccess(), inputMonitoring: CGPreflightListenEventAccess())
    }
}

enum AppPermission: CaseIterable, Identifiable {
    case screenRecording, microphone, inputMonitoring
    var id: Self { self }

    var title: String {
        switch self {
        case .screenRecording: return "Screen Recording"
        case .microphone: return "Microphone"
        case .inputMonitoring: return "Input Monitoring"
        }
    }

    var summary: String {
        switch self {
        case .screenRecording: return "Use the screen as context for your questions."
        case .microphone: return "Record your voice while you hold to talk."
        case .inputMonitoring: return "Optional. Talk from the menu bar anytime."
        }
    }

    var symbol: String {
        switch self {
        case .screenRecording: return "display"
        case .microphone: return "mic"
        case .inputMonitoring: return "keyboard"
        }
    }

    func granted(_ state: PermissionState) -> Bool {
        switch self {
        case .screenRecording: return state.screenRecording
        case .microphone: return state.microphone
        case .inputMonitoring: return state.inputMonitoring
        }
    }

    @MainActor
    func request() async {
        switch self {
        case .screenRecording: _ = CGRequestScreenCaptureAccess()
        case .microphone: _ = await AVCaptureDevice.requestAccess(for: .audio)
        case .inputMonitoring: _ = CGRequestListenEventAccess()
        }
    }

    @MainActor
    func openSettings() {
        let pane: String
        switch self {
        case .screenRecording: pane = "Privacy_ScreenCapture"
        case .microphone: pane = "Privacy_Microphone"
        case .inputMonitoring: pane = "Privacy_ListenEvent"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
