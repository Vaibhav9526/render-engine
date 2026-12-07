import AppKit
import SwiftUI

/// Settings that fall out of the notch. Rest the pointer on the notch and a black panel springs down from it, like the product's
/// notch; move away and it folds back up. The settings inside are the same view the Settings window shows.
@MainActor
final class NotchDropdownState: ObservableObject {
    @Published var isOpen = false
    var notch = CGSize(width: 150, height: 32)
}

private final class DropdownPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

struct NotchDropdownView: View {
    @ObservedObject var state: NotchDropdownState
    @ObservedObject var model: SettingsModel
    var preview = false
    static let width: CGFloat = 486
    static let height: CGFloat = 640

    var body: some View {
        let open = state.isOpen
        ZStack(alignment: .top) {
            UnevenRoundedRectangle(bottomLeadingRadius: open ? 26 : 12, bottomTrailingRadius: open ? 26 : 12)
                .fill(.black)
            VStack(spacing: 0) {
                HStack {
                    Circle().fill(Color(red: 0.17, green: 0.91, blue: 0.74)).frame(width: 7, height: 7)
                    Text("ORE").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                    Spacer()
                    Text("Settings").font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                }
                .padding(.horizontal, 22).frame(height: state.notch.height)
                Group {
                    if preview { SettingsView(model: model, preview: true).frame(maxHeight: .infinity, alignment: .top) }   // offscreen renders cannot show a ScrollView
                    else { ScrollView(.vertical, showsIndicators: false) { SettingsView(model: model) } }
                }
                    .frame(width: Self.width - 20)
                    .background(Color(white: 0.96))
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .padding(.horizontal, 10).padding(.bottom, 10)
            }
            .opacity(open ? 1 : 0)
            .animation(open ? .easeOut(duration: 0.22).delay(0.16) : .easeIn(duration: 0.12), value: open)
        }
        .frame(width: open ? Self.width : state.notch.width, height: open ? Self.height : state.notch.height, alignment: .top)
        .clipped()
        .animation(.spring(response: 0.5, dampingFraction: 0.74), value: open)
        .frame(width: Self.width, height: Self.height, alignment: .top)
        .environment(\.colorScheme, .light)
    }
}

@MainActor
final class NotchDropdown {
    private let panel = DropdownPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let state = NotchDropdownState()
    private let model: SettingsModel
    private var timer: Timer?
    private var hoverSince: TimeInterval?
    private var awaySince: TimeInterval?
    private var closing: UUID?
    private var suppressed: () -> Bool = { false }

    init(model: SettingsModel) {
        self.model = model
        panel.contentView = NSHostingView(rootView: NotchDropdownView(state: state, model: model))
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.level = .screenSaver
        panel.ignoresMouseEvents = true
        panel.onEscape = { [weak self] in self?.close() }
    }

    /// `suppressed` is true while the assistant is listening, thinking or speaking: the notch belongs to its status pill then.
    func start(suppressed: @escaping () -> Bool) {
        self.suppressed = suppressed
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func geometry(for screen: NSScreen) -> NotchGeometry {
        NotchGeometry(screen: screen.frame, safeTop: screen.safeAreaInsets.top,
                      auxiliaryLeft: screen.auxiliaryTopLeftArea, auxiliaryRight: screen.auxiliaryTopRightArea)
    }

    private func tick() {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) || mouse.y >= $0.frame.maxY - 1 && mouse.x >= $0.frame.minX && mouse.x <= $0.frame.maxX }) ?? NSScreen.main else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let notch = geometry(for: screen).cutout ?? CGRect(x: screen.frame.midX - 75, y: screen.frame.maxY - 32, width: 150, height: 32)
        if state.isOpen {
            let box = CGRect(x: notch.midX - NotchDropdownView.width / 2, y: screen.frame.maxY - NotchDropdownView.height,
                             width: NotchDropdownView.width, height: NotchDropdownView.height).insetBy(dx: -14, dy: -14)
            if box.contains(mouse) { awaySince = nil; return }
            // Always fold when the pointer has left, even with a text field focused: the first field takes focus the moment the
            // panel opens, so waiting for it to lose focus left the panel stuck open.
            if awaySince == nil { awaySince = now }
            if now - (awaySince ?? now) > 0.4 { close() }
            return
        }
        guard !suppressed() else { hoverSince = nil; return }
        let zone = notch.insetBy(dx: -28, dy: -4).union(CGRect(x: notch.minX - 28, y: screen.frame.maxY - 2, width: notch.width + 56, height: 4))
        if zone.contains(mouse) {
            if hoverSince == nil { hoverSince = now }
            if now - (hoverSince ?? now) > 0.22 { open(on: screen, notch: notch) }
        } else {
            hoverSince = nil
        }
    }

    private func open(on screen: NSScreen, notch: CGRect) {
        hoverSince = nil
        awaySince = nil
        closing = nil
        model.open()
        state.notch = notch.size
        let frame = CGRect(x: notch.midX - NotchDropdownView.width / 2, y: screen.frame.maxY - NotchDropdownView.height,
                           width: NotchDropdownView.width, height: NotchDropdownView.height)
        panel.setFrame(frame, display: true)
        panel.ignoresMouseEvents = false
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil)   // the ElevenLabs field must not grab focus: the person clicks the field they want
        state.isOpen = true
    }

    func close() {
        guard state.isOpen else { return }
        state.isOpen = false
        awaySince = nil
        panel.ignoresMouseEvents = true
        panel.makeFirstResponder(nil)
        let id = UUID()
        closing = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            guard let self, self.closing == id, !self.state.isOpen else { return }
            self.panel.orderOut(nil)
        }
    }
}
