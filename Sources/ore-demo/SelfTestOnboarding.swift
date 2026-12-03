import AppKit
import ORE

/// Onboarding checks that need no permissions or user input. The window is constructed but never shown.
func runOnboardingTests() -> Bool {
    var failures = 0
    func check(_ name: String, _ ok: Bool) {
        print(ok ? "PASS" : "FAIL", name)
        if !ok { failures += 1 }
    }
    /// A state where the first `granted` permissions (microphone, then screen, then input) are granted and the rest denied.
    func state(granted: Int) -> PermissionState {
        let statuses: [PermissionState.Status] = (0..<3).map { $0 < granted ? .granted : .denied }
        return PermissionState(microphone: statuses[0], screenRecording: statuses[1], inputMonitoring: statuses[2])
    }

    check("summary reads 0 of 3 when nothing is granted",
          PermissionState.summary(state(granted: 0)) == "0 of 3 permissions granted")
    check("summary reads 1 of 3 when one permission is granted",
          PermissionState.summary(state(granted: 1)) == "1 of 3 permissions granted")
    check("summary reads 3 of 3 when everything is granted",
          PermissionState.summary(state(granted: 3)) == "3 of 3 permissions granted")
    check("summary counts only granted permissions, not notDetermined",
          PermissionState.summary(PermissionState(microphone: .notDetermined, screenRecording: .granted,
                                                  inputMonitoring: .granted)) == "2 of 3 permissions granted")
    check("allGranted is false with 0 or 1 grants and with one notDetermined",
          !state(granted: 0).allGranted && !state(granted: 1).allGranted
          && !PermissionState(microphone: .notDetermined, screenRecording: .granted, inputMonitoring: .granted).allGranted)
    check("allGranted is true only when all three are granted",
          state(granted: 3).allGranted && !state(granted: 2).allGranted)

    _ = NSApplication.shared
    let onboarding = OnboardingWindow()
    check("constructing OnboardingWindow does not crash", onboarding.onFinished == nil)

    let hearing = PermissionState(microphone: .granted, screenRecording: .granted, inputMonitoring: .denied)
    check("microphone and screen recording are enough to continue without the hotkey", hearing.canUseWithoutHotkey && !hearing.allGranted)
    check("a missing microphone blocks continuing", !PermissionState(microphone: .denied, screenRecording: .granted, inputMonitoring: .granted).canUseWithoutHotkey)
    print(failures == 0 ? "all passed" : "\(failures) failed")
    return failures == 0
}
