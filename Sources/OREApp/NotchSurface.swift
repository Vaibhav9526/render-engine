import AppKit
import QuartzCore

@MainActor
final class NotchSurface {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
    private let view = NSView()
    private var geometry: NotchGeometry?
    private var artwork: NotchArtwork?
    private var screenScale: CGFloat = 0
    private var closing: UUID?
    private var visibleActivity: NotchActivity = .idle

    init() {
        view.wantsLayer = true
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.staticText)
        panel.contentView = view
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.level = .screenSaver
    }

    func show(_ state: NotchActivity, level: Float, on screen: NSScreen) {
        let geometry = NotchGeometry(screen: screen.frame, safeTop: screen.safeAreaInsets.top,
                                     auxiliaryLeft: screen.auxiliaryTopLeftArea, auxiliaryRight: screen.auxiliaryTopRightArea)
        let rebuild = self.geometry != geometry || screenScale != screen.backingScaleFactor
        if rebuild {
            artwork?.root.removeFromSuperlayer()
            self.geometry = geometry
            screenScale = screen.backingScaleFactor
            let artwork = NotchArtwork(geometry: geometry, contentsScale: screenScale)
            self.artwork = artwork
            panel.setFrame(geometry.panelFrame, display: false)
            view.layer?.addSublayer(artwork.root)
        }
        guard let artwork else { return }
        let reopening = rebuild || closing != nil || !panel.isVisible
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        closing = nil
        if visibleActivity != state {
            visibleActivity = state
            view.setAccessibilityLabel(state.rawValue)
        }
        artwork.show(state, animated: !reduceMotion)
        artwork.setLevel(level, animated: !reduceMotion)
        if !panel.isVisible { panel.orderFrontRegardless() }
        if reopening { artwork.open(reduceMotion: reduceMotion) }
    }

    func hide() {
        guard panel.isVisible, closing == nil, let artwork else { return }
        let id = UUID()
        closing = id
        artwork.close(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) { [weak self] in
            guard let self, self.closing == id else { return }
            self.closing = nil
            self.panel.orderOut(nil)
            self.visibleActivity = .idle
            self.artwork?.show(.idle, animated: false)
        }
    }
}
