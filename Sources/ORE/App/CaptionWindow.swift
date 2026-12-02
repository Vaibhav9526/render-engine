import AppKit

/// A click-through subtitle pill near the bottom of the screen. Words turn white as they are spoken.
public final class CaptionWindow {
    private let panel: NSPanel
    private let label = NSTextField(labelWithString: "")
    private let screen: NSScreen
    private var lastUpdate = 0.0
    /// Minimum seconds between repaints (the reference app updates subtitles every 120 ms).
    public var interval = 0.12
    private let maxWidth: CGFloat = 760

    public init(screen: NSScreen, level: NSWindow.Level = .screenSaver) {
        self.screen = screen
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = level
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let blur = NSVisualEffectView()
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 16
        blur.layer?.masksToBounds = true
        label.maximumNumberOfLines = 3
        label.lineBreakMode = .byWordWrapping
        label.alignment = .center
        label.preferredMaxLayoutWidth = maxWidth - 40
        blur.addSubview(label)
        panel.contentView = blur
    }

    /// Show `text` with the first `spokenWords + 1` words highlighted.
    public func update(text: String, spokenWords: Int, force: Bool = false) {
        let now = CACurrentMediaTime()
        guard force || now - lastUpdate >= interval else { return }
        lastUpdate = now
        let (spoken, rest) = CaptionText.split(text, spokenWords: spokenWords)
        let font = NSFont.systemFont(ofSize: 20, weight: .medium)
        let attr = NSMutableAttributedString(string: spoken, attributes: [.font: font, .foregroundColor: NSColor.white])
        attr.append(NSAttributedString(string: rest, attributes: [.font: font, .foregroundColor: NSColor.white.withAlphaComponent(0.45)]))
        label.attributedStringValue = attr

        let bounds = attr.boundingRect(with: NSSize(width: maxWidth - 40, height: 200), options: [.usesLineFragmentOrigin])
        let size = NSSize(width: ceil(bounds.width) + 40, height: ceil(bounds.height) + 24)
        label.frame = NSRect(x: 20, y: 12, width: size.width - 40, height: size.height - 24)
        let f = screen.frame
        panel.setFrame(NSRect(x: f.midX - size.width / 2, y: f.minY + 90, width: size.width, height: size.height), display: true)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    public func hide() { panel.orderOut(nil) }
}
