import AppKit

/// A view that paints a rounded fill and an optional border. Colours are resolved for the current appearance,
/// so the window follows light and dark mode without hard-coded colours.
class SurfaceView: NSView {
    var fill: NSColor = .clear { didSet { needsDisplay = true } }
    var border: NSColor? { didSet { needsDisplay = true } }
    var radius: CGFloat { didSet { needsDisplay = true } }

    init(radius: CGFloat) {
        self.radius = radius
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("SurfaceView is built in code") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.cornerRadius = radius
            layer?.cornerCurve = .continuous
            layer?.backgroundColor = fill.cgColor
            layer?.borderColor = border?.cgColor
            layer?.borderWidth = border == nil ? 0 : 1
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// A filled, rounded button in the accent colour. It draws its own background so it looks the same in every window state.
final class AccentButton: NSButton {
    private let small: Bool
    private let fillColor: NSColor

    init(title: String, target: AnyObject?, action: Selector?, small: Bool,
         fill: NSColor = .controlAccentColor, text: NSColor = .white) {
        self.small = small
        self.fillColor = fill
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        isBordered = false
        wantsLayer = true
        contentTintColor = text
        font = .systemFont(ofSize: small ? 12 : 13, weight: .medium)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("AccentButton is built in code") }

    /// Room around the title, so the rounded background is never tight against the text.
    override var intrinsicContentSize: NSSize {
        let text = super.intrinsicContentSize
        return NSSize(width: text.width + (small ? 24 : 32), height: small ? 22 : 28)
    }

    override var wantsUpdateLayer: Bool { true }

    /// A disabled button is dimmed as a whole (title and fill), so it reads as unavailable.
    override var isEnabled: Bool {
        didSet { alphaValue = isEnabled ? 1 : 0.4 }
    }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = fillColor.cgColor
        }
        layer?.cornerRadius = small ? 6 : 8
        layer?.cornerCurve = .continuous
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// The Pen Buddy mascot at 72 by 72 points, with a smile and open eyes.
final class MascotView: NSView {
    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 72).isActive = true
        heightAnchor.constraint(equalToConstant: 72).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("MascotView is built in code") }

    override func draw(_ dirtyRect: NSRect) {
        UIAssets.drawMascot(in: bounds, mouth: .smile, blinking: false)
    }
}

/// A small rounded label such as "Allowed" with a coloured dot.
final class StatusPill: SurfaceView {
    private let dot = SurfaceView(radius: 3)
    private let text = WindowStyle.label("", size: 12, weight: .medium)

    /// A pill of a fixed width, so pills in a column share their left and right edges.
    init(width: CGFloat = 120) {
        super.init(radius: 11)
        let row = NSStackView(views: [dot, text])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: centerXAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            widthAnchor.constraint(equalToConstant: width),
            heightAnchor.constraint(equalToConstant: 22),
        ])
        dot.widthAnchor.constraint(equalToConstant: 6).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 6).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("StatusPill is built in code") }

    func set(_ title: String, color: NSColor) {
        text.stringValue = title
        text.textColor = color
        dot.fill = color
        fill = color.withAlphaComponent(0.14)
    }
}

/// Shared look for ORE's small windows: a translucent background, a transparent titlebar, a mascot header
/// and rounded cards. Both the onboarding and the settings window use these pieces.
enum WindowStyle {
    /// Space between the window edge and its content.
    static let inset: CGFloat = 24
    /// The spacing unit for stacks and gaps (an 8-point grid).
    static let grid: CGFloat = 8

    /// Makes `window` a full-size window with a transparent titlebar over a translucent background.
    /// Returns the root view; lay out the page inside its safe area so it clears the titlebar.
    static func install(in window: NSWindow) -> NSView {
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        let root = NSView()
        let background = NSVisualEffectView()
        background.material = .underWindowBackground
        background.blendingMode = .behindWindow
        background.state = .active
        pin(background, into: root)
        window.contentView = root
        return root
    }

    /// Adds `view` to `container` and pins it to the container's edges, inset by `insets`.
    static func pin(_ view: NSView, into container: NSView, insets: NSEdgeInsets = NSEdgeInsets()) {
        container.addSubview(view)
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: insets.left),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -insets.right),
            view.topAnchor.constraint(equalTo: container.topAnchor, constant: insets.top),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -insets.bottom),
        ])
    }

    /// A vertical stack whose children are all as wide as the stack.
    static func column(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        for view in views {
            view.leadingAnchor.constraint(equalTo: stack.leadingAnchor).isActive = true
            view.trailingAnchor.constraint(equalTo: stack.trailingAnchor).isActive = true
        }
        return stack
    }

    /// Pins `page` to the top and sides of `root` and sizes the window to exactly fit its height.
    static func fit(_ page: NSView, in window: NSWindow, root: NSView, width: CGFloat) {
        page.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(page)
        let top = page.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: grid)
        NSLayoutConstraint.activate([
            page.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: inset),
            page.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -inset),
            top,
            page.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -inset),
        ])
        // Measure at a tall size first, then shrink the window to the page's natural height.
        window.setContentSize(NSSize(width: width, height: 1000))
        root.layoutSubtreeIfNeeded()
        let safeTop = root.safeAreaInsets.top
        let height = safeTop + grid + page.frame.height + inset
        window.setContentSize(NSSize(width: width, height: height.rounded(.up)))
        root.layoutSubtreeIfNeeded()
    }

    /// Renders `view` offscreen into PNG data at `scale` pixels per point. The view need not be on screen.
    static func pngSnapshot(of view: NSView, scale: CGFloat = 2) -> Data? {
        view.layoutSubtreeIfNeeded()
        let bounds = view.bounds
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int((bounds.width * scale).rounded()),
                                         pixelsHigh: Int((bounds.height * scale).rounded()),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = bounds.size
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.cacheDisplay(in: bounds, to: rep)
        }
        return rep.representation(using: .png, properties: [:])
    }

    /// A rounded card with a subtle fill and border, for grouping a row of controls.
    static func card(radius: CGFloat = 12) -> SurfaceView {
        let card = SurfaceView(radius: radius)
        card.fill = NSColor.labelColor.withAlphaComponent(0.04)
        card.border = NSColor.separatorColor
        return card
    }

    /// A wrapping text label. Pass a colour to make it secondary or tertiary.
    static func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular,
                      color: NSColor = .labelColor) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: text)
        l.font = .systemFont(ofSize: size, weight: weight)
        l.textColor = color
        l.maximumNumberOfLines = 0
        l.lineBreakMode = .byWordWrapping
        l.setContentCompressionResistancePriority(.defaultHigh, for: .vertical)
        l.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return l
    }

    /// The window header: the mascot beside a large title and a secondary subtitle.
    static func header(title: String, subtitle: String) -> NSView {
        let titleLabel = label(title, size: 26, weight: .semibold)
        let subtitleLabel = label(subtitle, size: 14, color: .secondaryLabelColor)
        let texts = NSStackView(views: [titleLabel, subtitleLabel])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 4
        let row = NSStackView(views: [MascotView(), texts])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 16
        return row
    }

    /// The main call to action: an accent-coloured rounded button, the default one for Return.
    /// A quiet filled button with a coloured title, for a secondary but still visible action such as "Remove key".
    /// It is the same size and shape as `primaryButton`, so the two sit well side by side.
    static func secondaryButton(_ title: String, textColor: NSColor, target: AnyObject?, action: Selector?) -> NSButton {
        AccentButton(title: title, target: target, action: action, small: false,
                     fill: NSColor.labelColor.withAlphaComponent(0.1), text: textColor)
    }

    static func primaryButton(_ title: String, target: AnyObject?, action: Selector?,
                              size: NSControl.ControlSize = .regular) -> NSButton {
        AccentButton(title: title, target: target, action: action, small: size == .small)
    }

    /// A text-only button in the accent colour, for secondary actions such as "Open Settings".
    static func linkButton(_ title: String, target: AnyObject?, action: Selector?) -> NSButton {
        let button = NSButton(title: title, target: target, action: action)
        button.isBordered = false
        button.contentTintColor = .controlAccentColor
        button.font = .systemFont(ofSize: 12)
        return button
    }

    /// A 36-point rounded square holding a tinted SF Symbol.
    static func iconTile(symbol: String, tint: NSColor) -> NSView {
        let tile = SurfaceView(radius: 9)
        tile.fill = tint.withAlphaComponent(0.15)
        let image = NSImageView()
        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .medium))
        image.contentTintColor = tint
        image.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(image)
        tile.widthAnchor.constraint(equalToConstant: 36).isActive = true
        tile.heightAnchor.constraint(equalToConstant: 36).isActive = true
        image.centerXAnchor.constraint(equalTo: tile.centerXAnchor).isActive = true
        image.centerYAnchor.constraint(equalTo: tile.centerYAnchor).isActive = true
        return tile
    }
}
