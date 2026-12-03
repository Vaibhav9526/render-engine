import AVFoundation
import CoreGraphics

/// Which of the permissions ORE needs are granted right now.
/// Screen recording and input monitoring only report granted or denied, so they never show notDetermined.
public struct PermissionState: Equatable {
    public enum Status: Equatable { case granted, denied, notDetermined }

    public let microphone: Status
    public let screenRecording: Status
    public let inputMonitoring: Status

    public init(microphone: Status, screenRecording: Status, inputMonitoring: Status) {
        self.microphone = microphone
        self.screenRecording = screenRecording
        self.inputMonitoring = inputMonitoring
    }

    /// Reads the live status of each permission from the system.
    public static func current() -> PermissionState {
        PermissionState(microphone: microphoneStatus(),
                        screenRecording: CGPreflightScreenCaptureAccess() ? .granted : .denied,
                        inputMonitoring: CGPreflightListenEventAccess() ? .granted : .denied)
    }

    /// True only when every permission is granted.
    /// Enough to use the assistant from the menu bar: it can hear and see. The hotkey additionally needs Input Monitoring.
    public var canUseWithoutHotkey: Bool { microphone == .granted && screenRecording == .granted }

    public var allGranted: Bool {
        microphone == .granted && screenRecording == .granted && inputMonitoring == .granted
    }

    /// One line for the onboarding window, such as "2 of 3 permissions granted".
    public static func summary(_ s: PermissionState) -> String {
        let granted = [s.microphone, s.screenRecording, s.inputMonitoring].filter { $0 == .granted }.count
        return "\(granted) of 3 permissions granted"
    }

    private static func microphoneStatus() -> Status {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .granted
        case .notDetermined: return .notDetermined
        case .denied, .restricted: return .denied
        @unknown default: return .denied
        }
    }
}
