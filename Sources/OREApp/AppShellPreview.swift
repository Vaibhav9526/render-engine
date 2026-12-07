import AppKit
import QuartzCore
import SwiftUI

@MainActor
public enum AppShellPreview {
    public static var hasReferenceArtwork: Bool {
        ReferenceStyle.menuIcon != nil
    }

    public static func write(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for activity in [NotchActivity.listening, .thinking, .speaking, .dictating] {
            try exportNotch(name: "notch-\(activity.rawValue.lowercased())", to: directory,
                            opening: 1, opacity: 1, from: activity, to: activity, mix: 1, level: 0.84, dotTime: 0.22)
        }
        try export(CaptionView(text: "The lever pivots around the fulcrum.", word: 2), name: "caption", to: directory)
        let permissions = PermissionState(microphone: true, screenRecording: false, inputMonitoring: false)
        try export(OnboardingView(permissions: permissions, request: { _ in }, openSettings: { _ in },
                                  refresh: {}, proceed: {}), name: "onboarding", to: directory)
        // Previews never read the person's real dictionary.
        let noWords = DictationDictionary(url: FileManager.default.temporaryDirectory.appendingPathComponent("ore-none-\(UUID().uuidString).json"))
        let suite = "ore.settings-preview.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { throw CocoaError(.fileWriteUnknown) }
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = SettingsModel(cache: CredentialCache(read: { nil }, write: { _ in }, remove: {}),
                                  dictionary: noWords, cursorDefaults: defaults)
        try export(SettingsView(model: model, preview: true), name: "settings", to: directory)
        let dropdown = NotchDropdownState()
        dropdown.isOpen = true
        try export(NotchDropdownView(state: dropdown, model: model, preview: true), name: "notch-dropdown", to: directory)
        model.selectCursorColor(.green)
        try export(SettingsView(model: model, preview: true), name: "settings-cursor-color", to: directory)
        model.selectCursorColor(.auto)
        model.voice = .rachel
        try export(SettingsView(model: model, preview: true), name: "settings-rachel", to: directory)
        model.voice = .custom
        model.customID = "voice_example_01"
        try export(SettingsView(model: model, preview: true), name: "settings-custom", to: directory)
        let sample = FileManager.default.temporaryDirectory.appendingPathComponent("ore-dictionary-preview-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: sample) }
        let words = DictationDictionary(url: sample)
        for (heard, word) in [("klaud", "Claude"), ("cooper nettys", "Kubernetes"), (nil, "Vaibhav"), ("or e", "ORE")] as [(String?, String)] {
            words.add(original: heard, replacement: word)
        }
        let dictionaryModel = SettingsModel(cache: CredentialCache(read: { nil }, write: { _ in }, remove: {}),
                                            dictionary: words, cursorDefaults: defaults)
        try export(SettingsView(model: dictionaryModel, preview: true), name: "settings-dictionary", to: directory)
        if let icon = ReferenceStyle.menuIcon {
            try export(Image(nsImage: icon).resizable().scaledToFit().frame(width: 20, height: 20).padding(8)
                .background(ReferenceStyle.matte), name: "menu-icon", to: directory)
        }
    }

    public static func writeNotchFrames(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let growTimes = [0.0, 0.025, 0.050, 0.081, 0.135, 0.25, NotchSpring.duration]
        for (index, time) in growTimes.enumerated() {
            try exportNotch(name: String(format: "notch-%02d", index + 1), to: directory,
                            opening: NotchSpring.progress(at: time), opacity: Float(min(1, time / NotchSpring.fadeDuration)),
                            from: .listening, to: .listening, mix: 1, level: 0.84)
        }
        for step in 1...5 {
            let time = Double(step) * NotchSpring.stateDuration / 5
            try exportNotch(name: String(format: "notch-%02d", growTimes.count + step), to: directory,
                            opening: 1, opacity: 1, from: .listening, to: .thinking,
                            mix: time / NotchSpring.stateDuration, level: 0.84, dotTime: time)
        }
    }

    public static func testNotchMotion() -> Bool {
        let geometry = fixture()
        let outline = geometry.outline()
        let height = geometry.frame.height
        let shoulderFlares = outline.contains(CGPoint(x: 8, y: height - 1))
            && !outline.contains(CGPoint(x: 8, y: height / 2))
        let bottomRounds = !outline.contains(CGPoint(x: 13, y: 1))
            && outline.contains(CGPoint(x: 25, y: 1))
        let peak = (0...54).map { NotchSpring.progress(at: Double($0) / 100) }.max() ?? 0
        let low = NotchArtwork.meterValues(activity: .speaking, level: 0)
        let high = NotchArtwork.meterValues(activity: .speaking, level: 1)
        let listening = NotchArtwork.meterValues(activity: .listening, level: 1)
        return shoulderFlares && bottomRounds && peak > 1.02 && peak < 1.09
            && NotchSpring.progress(at: 0) == 0 && NotchSpring.progress(at: NotchSpring.duration) == 1
            && low.count == 5 && zip(low, high).allSatisfy { $0 < $1 }
            && listening.count == 5 && listening[2] > listening[0]
    }

    private static func fixture() -> NotchGeometry {
        NotchGeometry(screen: CGRect(x: 0, y: 0, width: 302, height: 83), safeTop: 25,
                      auxiliaryLeft: CGRect(x: 0, y: 58, width: 77, height: 25),
                      auxiliaryRight: CGRect(x: 225, y: 58, width: 77, height: 25))
    }

    private static func exportNotch(name: String, to directory: URL, opening: CGFloat, opacity: Float,
                                    from: NotchActivity, to: NotchActivity, mix: Double,
                                    level: Float, dotTime: Double = 0) throws {
        let geometry = fixture()
        let board = CALayer()
        board.frame = CGRect(x: 0, y: 0, width: 302, height: 83)
        board.backgroundColor = NSColor(srgbRed: 0.88, green: 0.90, blue: 0.94, alpha: 1).cgColor
        let artwork = NotchArtwork(geometry: geometry, contentsScale: 2)
        artwork.root.frame = geometry.panelFrame
        board.addSublayer(artwork.root)
        artwork.preview(opening: opening, opacity: opacity, from: from, to: to, mix: mix, level: level, dotTime: dotTime)

        // Synthetic camera cutout on the preview only. No window or desktop pixels are involved.
        if let cutout = geometry.cutout {
            let hardware = CAShapeLayer()
            let extendsPastTop = CGRect(x: cutout.minX, y: cutout.minY, width: cutout.width, height: cutout.height + 7)
            hardware.path = CGPath(roundedRect: extendsPastTop, cornerWidth: 8, cornerHeight: 8, transform: nil)
            hardware.fillColor = CGColor(gray: 0, alpha: 1)
            board.addSublayer(hardware)
        }
        let scale = 2
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(board.bounds.width) * scale, height: Int(board.bounds.height) * scale,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        board.render(in: context)
        guard let image = context.makeImage(),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try png.write(to: directory.appendingPathComponent(name + ".png"), options: .atomic)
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
