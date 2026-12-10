import AppKit
import ORERender
import OREAgent

/// A taped, slightly tilted photo with a handwritten caption beside the model, as the product shows a real thing before it builds
/// it (Colosseum, Burj Khalifa, a person). It is its own click-through window, so the 3D stage and labels are untouched.
@MainActor
final class PhotoCard {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)

    init() {
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.level = .screenSaver
    }

    /// Left of centre, tilted 3 degrees, about 17 percent of the screen wide (the recordings: x17 to 41 percent, 24 percent wide).
    func show(_ reference: Reference, on screen: NSScreen) {
        guard let (root, frame) = Self.build(reference, screen: screen.frame, scale: screen.backingScaleFactor) else { return }
        panel.setFrame(frame, display: false)
        panel.contentView = root
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.35; panel.animator().alphaValue = 1 }
    }

    /// The card's view and its screen frame, also used offscreen by `ore photo-preview`.
    static func build(_ reference: Reference, screen: CGRect, scale: CGFloat) -> (NSView, CGRect)? {
        guard let file = reference.image, let photo = NSImage(contentsOf: file), photo.size.width > 0 else { return nil }
        InkFonts.ensureRegistered()
        let screen = (frame: screen, backingScaleFactor: scale)
        let width = (screen.frame.width * 0.19).rounded()
        let inset: CGFloat = width * 0.045
        let aspect = min(max(photo.size.height / photo.size.width, 0.95), 1.45)
        let photoHeight = (width - 2 * inset) * aspect
        let caption: CGFloat = reference.subtitle.isEmpty ? 46 : 62
        let height = inset + photoHeight + caption
        let pad: CGFloat = 40   // room for the tilt and the shadow
        let size = CGSize(width: width + 2 * pad, height: height + 2 * pad)
        let origin = CGPoint(x: screen.frame.minX + screen.frame.width * 0.10 - pad,
                             y: screen.frame.midY - size.height / 2 + screen.frame.height * 0.03)
        let root = NSView(frame: CGRect(origin: .zero, size: size))
        root.wantsLayer = true
        let card = CALayer()
        card.frame = CGRect(x: pad, y: pad, width: width, height: height)
        card.backgroundColor = NSColor(srgbRed: 0.93, green: 0.95, blue: 0.97, alpha: 1).cgColor
        card.cornerRadius = 4
        card.shadowOpacity = 0.45; card.shadowRadius = 10; card.shadowOffset = CGSize(width: 0, height: -3)
        card.setAffineTransform(CGAffineTransform(rotationAngle: -3 * .pi / 180))
        let image = CALayer()
        image.frame = CGRect(x: inset, y: height - inset - photoHeight, width: width - 2 * inset, height: photoHeight)
        var rect = CGRect(origin: .zero, size: photo.size)
        image.contents = photo.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        image.contentsGravity = .resizeAspectFill
        image.masksToBounds = true
        card.addSublayer(image)
        func text(_ string: String, size: CGFloat, font: String, y: CGFloat, alpha: CGFloat) {
            let layer = CATextLayer()
            layer.string = string
            layer.font = NSFont(name: font, size: size) ?? NSFont.systemFont(ofSize: size)
            layer.fontSize = size
            layer.foregroundColor = NSColor(white: 0.1, alpha: alpha).cgColor
            layer.alignmentMode = .center
            layer.truncationMode = .end
            layer.contentsScale = screen.backingScaleFactor
            layer.frame = CGRect(x: inset, y: y, width: width - 2 * inset, height: size + 6)
            card.addSublayer(layer)
        }
        text(reference.title, size: 24, font: InkFonts.handwriting, y: caption - 34, alpha: 0.92)
        if !reference.subtitle.isEmpty { text(reference.subtitle, size: 14, font: InkFonts.handwriting, y: 10, alpha: 0.55) }
        let tape = CALayer()
        tape.frame = CGRect(x: width / 2 - 34, y: height - 8, width: 68, height: 18)
        tape.backgroundColor = NSColor(srgbRed: 0.55, green: 0.7, blue: 0.95, alpha: 0.75).cgColor
        card.addSublayer(tape)
        root.layer?.addSublayer(card)
        return (root, CGRect(origin: origin, size: size))
    }

    func hide() {
        guard panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; panel.animator().alphaValue = 0 }, completionHandler: { [panel] in
            MainActor.assumeIsolated { panel.orderOut(nil) }
        })
    }
}

/// `ore photo-preview "<question>" out.png`: the card for a question, drawn on a dark 1440 x 900 screen (needs the network once).
@MainActor
public enum PhotoCardPreview {
    public static func png(question: String, to path: String) async -> Bool {
        guard let reference = await ReferenceLookup.fetch(for: question) else { print("no reference for \"\(question)\""); return false }
        print("reference: \(reference.title) | \(reference.subtitle) | photo \(reference.image != nil)")
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        guard let (root, frame) = PhotoCard.build(reference, screen: screen, scale: 1) else { return false }
        guard let context = CGContext(data: nil, width: 1440, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.setFillColor(CGColor(gray: 0.11, alpha: 1)); context.fill(screen)
        context.translateBy(x: frame.minX, y: frame.minY)
        root.layer?.render(in: context)
        guard let image = context.makeImage() else { return false }
        let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        return (try? data?.write(to: URL(fileURLWithPath: path))) != nil
    }
}
