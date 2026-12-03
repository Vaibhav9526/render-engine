import AppKit
import SwiftUI

@MainActor
public enum AppShellPreview {
    public static var hasReferenceArtwork: Bool {
        ReferenceStyle.menuIcon != nil && ReferenceStyle.mascotOpen != nil && ReferenceStyle.mascotBlink != nil
    }

    public static func write(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for activity in [NotchActivity.listening, .thinking, .speaking] {
            try export(NotchView(activity: activity, level: activity == .listening ? 0.9 : 0.58),
                       name: "notch-\(activity.rawValue.lowercased())", to: directory)
        }
        try export(CaptionView(text: "The lever pivots around the fulcrum.", word: 2), name: "caption", to: directory)
        let permissions = PermissionState(microphone: true, screenRecording: false, inputMonitoring: false)
        try export(OnboardingView(permissions: permissions, request: { _ in }, openSettings: { _ in },
                                  refresh: {}, proceed: {}), name: "onboarding", to: directory)
        let model = SettingsModel(cache: CredentialCache(read: { nil }, write: { _ in }, remove: {}))
        try export(SettingsView(model: model, preview: true), name: "settings", to: directory)
        model.voice = .rachel
        try export(SettingsView(model: model, preview: true), name: "settings-rachel", to: directory)
        model.voice = .custom
        model.customID = "voice_example_01"
        try export(SettingsView(model: model, preview: true), name: "settings-custom", to: directory)
        if let icon = ReferenceStyle.menuIcon {
            try export(Image(nsImage: icon).resizable().scaledToFit().frame(width: 20, height: 20).padding(8)
                .background(ReferenceStyle.matte), name: "menu-icon", to: directory)
        }
    }

    private static func export(_ content: some View, name: String, to directory: URL) throws {
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try png.write(to: directory.appendingPathComponent(name + ".png"), options: .atomic)
    }
}
