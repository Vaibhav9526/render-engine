import AppKit
import QuartzCore

/// Where a question comes from: the microphone (transcribed first) or text that is already known (a tapped next-step pill).
/// Both feed the same answer flow; only the first step differs.
public enum QuestionSource<Audio> {
    case voice(Audio)
    case text(String)

    public func resolve(transcribe: (Audio) async throws -> String) async throws -> String {
        switch self {
        case .voice(let audio): return try await transcribe(audio)
        case .text(let question): return question.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

/// Pure layout of the pill row, in AppKit screen coordinates (origin bottom-left).
enum PillLayout {
    static let height: CGFloat = 26
    static let padding: CGFloat = 12
    static let gap: CGFloat = 8
    static let margin: CGFloat = 12
    static let font = NSFont.systemFont(ofSize: 12, weight: .medium)

    static func width(of text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width) + 2 * padding
    }

    /// One frame per label. The row starts to the right of the notch pill, just below the menu bar band, and wraps to a
    /// second row (same left edge) when the next pill would pass the screen edge. A pill wider than the room is narrowed.
    static func frames(labels: [String], screen: CGRect, notch: CGRect) -> [CGRect] {
        let top = notch.minY - 8
        var startX = notch.midX + 90   // just past the camera housing
        let right = screen.maxX - margin
        // Not even the widest pill fits to the right of the notch (a narrow screen): use the full width instead.
        let widest = labels.map(width(of:)).max() ?? 0
        if startX + widest > right { startX = screen.minX + margin }
        var x = startX, row = 0
        var frames: [CGRect] = []
        for label in labels {
            let w = min(width(of: label), right - (screen.minX + margin))
            if x + w > right, x > startX { x = startX; row += 1 }
            frames.append(CGRect(x: x, y: top - height - CGFloat(row) * (height + gap), width: w, height: height))
            x += w + gap
        }
        return frames
    }
}

/// One tappable pill: white fill, thin blue outline, 12 pt text. The Clear pill is quieter (grey outline).
final class PillView: NSView {
    let label: String
    let isClear: Bool
    var onTap: (() -> Void)?
    private var pressed = false

    init(label: String, isClear: Bool, frame: CGRect) {
        self.label = label
        self.isClear = isClear
        super.init(frame: frame)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
        (pressed ? NSColor(srgbRed: 0.90, green: 0.94, blue: 1, alpha: 1) : .white).setFill()
        path.fill()
        (isClear ? NSColor(white: 0.62, alpha: 1) : NSColor(srgbRed: 0.20, green: 0.45, blue: 0.95, alpha: 1)).setStroke()
        path.lineWidth = 1
        path.stroke()
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: PillLayout.font, .paragraphStyle: style,
            .foregroundColor: isClear ? NSColor(white: 0.35, alpha: 1) : NSColor(srgbRed: 0.10, green: 0.14, blue: 0.24, alpha: 1)]
        let textHeight = (label as NSString).size(withAttributes: attributes).height
        (label as NSString).draw(in: CGRect(x: PillLayout.padding / 2, y: (bounds.height - textHeight) / 2,
                                            width: bounds.width - PillLayout.padding, height: textHeight), withAttributes: attributes)
    }

    override func mouseDown(with event: NSEvent) { pressed = true; needsDisplay = true }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        needsDisplay = true
        if inside { onTap?() }
    }
}

/// How the pills move. One place, so a nicer spring can replace this later without touching the panel.
enum PillMotion {
    static let stagger = 0.08

    /// Springs in from slightly small and transparent, with a little overshoot.
    static func appear(_ view: NSView, index: Int) {
        guard let layer = view.layer else { return }
        let delay = Double(index) * stagger
        // Anchor the scale at the pill's centre.
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.position = CGPoint(x: view.frame.midX, y: view.frame.midY)
        let spring = CASpringAnimation(keyPath: "transform.scale")
        spring.fromValue = 0.6
        spring.toValue = 1
        spring.mass = 1; spring.stiffness = 300; spring.damping = 15   // under-damped: a slight overshoot
        spring.duration = spring.settlingDuration
        spring.beginTime = CACurrentMediaTime() + delay
        spring.fillMode = .backwards
        layer.add(spring, forKey: "pill.spring")
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.18
        fade.beginTime = CACurrentMediaTime() + delay
        fade.fillMode = .backwards
        layer.add(fade, forKey: "pill.fade")
    }

    static func disappear(_ view: NSView, completion: @escaping () -> Void) {
        guard let layer = view.layer else { completion(); return }
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.15
        layer.opacity = 0
        layer.add(fade, forKey: "pill.out")
        CATransaction.commit()
    }
}

/// The panel that holds the pills: borderless, always on top, takes clicks but never activates the app.
@MainActor
final class NextStepPills {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let content = NSView()
    private var generation = 0
    var isVisible: Bool { panel.isVisible }

    init() {
        panel.contentView = content
        content.wantsLayer = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.level = .screenSaver
    }

    static func notchFrame(on screen: NSScreen) -> CGRect {
        NotchGeometry(screen: screen.frame, safeTop: screen.safeAreaInsets.top,
                      auxiliaryLeft: screen.auxiliaryTopLeftArea, auxiliaryRight: screen.auxiliaryTopRightArea).frame
    }

    func show(_ suggestions: [String], on screen: NSScreen, pick: @escaping (String) -> Void, clear: @escaping () -> Void) {
        let labels = suggestions + ["Clear"]
        let frames = PillLayout.frames(labels: labels, screen: screen.frame, notch: Self.notchFrame(on: screen))
        guard let bounds = frames.reduce(nil, { (union: CGRect?, frame) in union.map { $0.union(frame) } ?? frame }) else { return }
        generation += 1
        content.subviews.forEach { $0.removeFromSuperview() }
        let pad: CGFloat = 8   // room for the overshoot
        let area = bounds.insetBy(dx: -pad, dy: -pad)
        panel.setFrame(area, display: false)
        for (index, frame) in frames.enumerated() {
            let isClear = index == labels.count - 1
            let pill = PillView(label: labels[index], isClear: isClear,
                                frame: frame.offsetBy(dx: -area.minX, dy: -area.minY))
            let text = labels[index]
            pill.onTap = isClear ? clear : { pick(text) }
            content.addSubview(pill)
            PillMotion.appear(pill, index: index)
        }
        panel.orderFrontRegardless()
    }

    func hide(animated: Bool = true) {
        guard panel.isVisible else { return }
        generation += 1
        let mine = generation
        let views = content.subviews
        guard animated, !views.isEmpty else { panel.orderOut(nil); return }
        for (index, view) in views.enumerated() {
            PillMotion.disappear(view) { [weak self] in
                guard index == views.count - 1, let self, self.generation == mine else { return }
                self.panel.orderOut(nil)
            }
        }
    }
}

// MARK: Preview and tests

@MainActor
public enum PillPreview {
    /// Renders the real pill views over a backdrop (light or dark) with a stand-in notch.
    static func render(labels: [String], screen: CGRect, notch: CGRect, dark: Bool) -> Data? {
        let frames = PillLayout.frames(labels: labels, screen: screen, notch: notch)
        let canvas = NSView(frame: CGRect(origin: .zero, size: screen.size))
        canvas.wantsLayer = true
        canvas.layer?.backgroundColor = (dark ? NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 1)
                                              : NSColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1)).cgColor
        let bar = CALayer()
        bar.frame = CGRect(x: 0, y: screen.height - notch.height, width: screen.width, height: notch.height)
        bar.backgroundColor = (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.82, alpha: 1)).cgColor
        canvas.layer?.addSublayer(bar)
        let hardware = CALayer()
        hardware.frame = notch.offsetBy(dx: -screen.minX, dy: -screen.minY)
        hardware.backgroundColor = NSColor.black.cgColor
        hardware.cornerRadius = 9
        canvas.layer?.addSublayer(hardware)
        for (index, frame) in frames.enumerated() {
            canvas.addSubview(PillView(label: labels[index], isClear: index == labels.count - 1,
                                       frame: frame.offsetBy(dx: -screen.minX, dy: -screen.minY)))
        }
        guard let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds) else { return nil }
        canvas.cacheDisplay(in: canvas.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    public static func write(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let labels = ["Show both airflow paths", "Show how the shafts connect", "Quiz me on the engine", "Clear"]
        let screen = CGRect(x: 0, y: 0, width: 900, height: 200)
        let notch = NotchGeometry(screen: screen, safeTop: 32).frame
        for (name, size, dark) in [("pills-light", screen, false), ("pills-dark", screen, true),
                                   ("pills-narrow", CGRect(x: 0, y: 0, width: 420, height: 200), false)] {
            let place = NotchGeometry(screen: size, safeTop: 32).frame
            guard let png = render(labels: labels, screen: size, notch: name == "pills-narrow" ? place : notch, dark: dark) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try png.write(to: directory.appendingPathComponent(name + ".png"), options: .atomic)
        }
    }

    public static func test() -> [(String, Bool)] {
        let labels = ["Show both airflow paths", "Show how the shafts connect", "Quiz me on the engine", "Clear"]
        var results: [(String, Bool)] = []
        let wide = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let notch = NotchGeometry(screen: wide, safeTop: 32).frame
        let frames = PillLayout.frames(labels: labels, screen: wide, notch: notch)
        results.append(("pills: one frame per label", frames.count == 4))
        results.append(("pills: all inside the screen", frames.allSatisfy { wide.contains($0) }))
        results.append(("pills: none overlaps the notch pill", frames.allSatisfy { !$0.intersects(notch) }))
        results.append(("pills: none overlaps another", frames.indices.allSatisfy { i in frames.indices.allSatisfy { j in i == j || !frames[i].intersects(frames[j]) } }))
        results.append(("pills: on a wide screen they share one row", Set(frames.map { $0.minY }).count == 1))
        results.append(("pills: the row is right of the notch", frames.allSatisfy { $0.minX >= notch.midX + 73 }))
        let narrow = CGRect(x: 0, y: 0, width: 520, height: 800)
        let narrowNotch = NotchGeometry(screen: narrow, safeTop: 32).frame
        let rows = PillLayout.frames(labels: labels, screen: narrow, notch: narrowNotch)
        results.append(("pills: a narrow screen wraps to a second row", Set(rows.map { $0.minY }).count >= 2))
        results.append(("pills: wrapped pills stay on screen and clear of the notch",
                        rows.allSatisfy { narrow.contains($0) && !$0.intersects(narrowNotch) }))
        let tiny = CGRect(x: 0, y: 0, width: 300, height: 600)
        let tinyRows = PillLayout.frames(labels: labels, screen: tiny, notch: NotchGeometry(screen: tiny, safeTop: 32).frame)
        results.append(("pills: even a very narrow screen keeps every pill inside it", tinyRows.allSatisfy { tiny.contains($0) }))
        return results
    }
}
