import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Everything a held-keys gesture adds to a question: the gesture, the crop, the element, and the sentence that
/// describes them. Self-contained: the app shell only has to forward `prompt` and `makeCropFile()` to the agent turn.
public struct SpatialQuestion {
    public var gesture: Gesture
    public var focus: CGRect?                 // display points, top left origin
    public var display: CGSize
    public var displayID: UInt32
    public var element: ElementInfo?
    public var context: ElementContext?
    public var isDesktop: Bool
    public var cropPNG: Data?
    public var cropPixels: CGSize?
    /// Why there is no crop: Screen Recording not allowed, no focus area, or the capture failed.
    public var cropUnavailable: String?
    public var prompt: String
}

/// A temporary PNG for the agent's image attachment; the folder is deleted when this is released.
public final class CropFile {
    public let url: URL
    private let directory: URL
    init(data: Data) throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ore-spatial-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        url = directory.appendingPathComponent("crop.png")
        do { try data.write(to: url, options: .atomic) } catch { try? FileManager.default.removeItem(at: directory); throw error }
    }
    deinit { try? FileManager.default.removeItem(at: directory) }
}

extension SpatialQuestion {
    public func makeCropFile() -> CropFile? { cropPNG.flatMap { try? CropFile(data: $0) } }
}

public enum SpatialCropper {
    public static let maxSide = 1600.0
    static let minSide = 16.0

    /// Pixel size of the crop: the focus size times the backing scale, shrunk so the longest side is at most `maxSide`.
    public static func pixelSize(for focus: CGRect, scale: CGFloat, maxSide: Double = SpatialCropper.maxSide) -> CGSize {
        var w = Double(focus.width * scale), h = Double(focus.height * scale)
        let longest = max(w, h)
        if longest > maxSide { let k = maxSide / longest; w *= k; h *= k }
        return CGSize(width: max(minSide, w.rounded()), height: max(minSide, h.rounded()))
    }

    /// The focus rect clamped to the display and rounded to whole points; nil when it is not a real area.
    public static func usable(_ focus: CGRect?, display: CGSize) -> CGRect? {
        guard let f = focus else { return nil }
        let r = f.intersection(CGRect(origin: .zero, size: display)).integral
        return r.width >= 8 && r.height >= 8 ? r : nil
    }

    public static var hasScreenRecordingPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// Captures only `focus` of one display (never the whole desktop), leaving out our own overlay windows.
    public static func capture(focus: CGRect, displayID: CGDirectDisplayID, scale: CGFloat, excludingWindowIDs: [CGWindowID]) async throws -> (png: Data, pixels: CGSize) {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else { throw CocoaError(.fileNoSuchFile) }
        // Keep the companion, its labels and other ORE overlays out of the model's crop.
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excluded = content.windows.filter {
            $0.owningApplication?.processID == ownPID || excludingWindowIDs.contains($0.windowID)
        }
        let filter = SCContentFilter(display: display, excludingWindows: excluded)
        let size = pixelSize(for: focus, scale: scale)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = focus
        configuration.width = Int(size.width)
        configuration.height = Int(size.height)
        configuration.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        guard let data = pngData(image) else { throw CocoaError(.fileWriteUnknown) }
        return (data, CGSize(width: image.width, height: image.height))
    }

    static func pngData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, image, nil)
        return CGImageDestinationFinalize(d) ? data as Data : nil
    }
}

public enum SpatialQuestionBuilder {
    /// Runs the slow parts: the element probe (off the main thread, bounded by AX timeouts) and the crop.
    /// Never prompts for a permission. Without Screen Recording the question carries the text only, with the reason.
    public static func build(_ capture: SpatialCapture, includeCrop: Bool = true) async -> SpatialQuestion? {
        guard capture.gesture != .none else { return nil }
        let point = capture.probePoint
        let probe = await Task.detached(priority: .userInitiated) { ElementProbe.probe(at: point) }.value

        let focus = SpatialCropper.usable(capture.focus, display: capture.display)
        var png: Data?, pixels: CGSize?, reason: String?
        if !includeCrop {
            reason = "cropping is off"
        } else if let focus {
            if !SpatialCropper.hasScreenRecordingPermission {
                reason = "Screen Recording is not allowed for this app"
            } else {
                do {
                    let shot = try await SpatialCropper.capture(focus: focus, displayID: capture.displayID, scale: capture.scale, excludingWindowIDs: capture.overlayWindowIDs)
                    png = shot.png; pixels = shot.pixels
                } catch { reason = "the screenshot could not be taken" }
            }
        } else {
            reason = "there is no area to crop"
        }
        let prompt = SpatialPrompt.describe(capture.gesture, element: probe.element, display: capture.display, context: probe.context,
                                            isDesktop: probe.isDesktop, focus: focus, crop: reason.map { .unavailable($0) } ?? .attached)
        return SpatialQuestion(gesture: capture.gesture, focus: capture.focus, display: capture.display, displayID: capture.displayID,
                               element: probe.element, context: probe.context, isDesktop: probe.isDesktop,
                               cropPNG: png, cropPixels: pixels, cropUnavailable: reason, prompt: prompt)
    }
}

/// The three calls the app shell makes. No dependency on the shell.
@MainActor
public final class SpatialSession {
    private let recorder: SpatialRecorder
    public init(screen: NSScreen? = nil) { recorder = SpatialRecorder(screen: screen) }

    public var isRecording: Bool { recorder.isRecording }

    /// Call when the talk keys go down.
    public func begin() { recorder.begin() }

    /// Call when they go up. Returns nil when the pointer did nothing meaningful (a quick tap or a tiny wiggle).
    public func end(includeCrop: Bool = true) async -> SpatialQuestion? {
        guard recorder.isRecording else { return nil }
        return await SpatialQuestionBuilder.build(recorder.end(), includeCrop: includeCrop)
    }

    /// A cancelled turn: stop and drop the gesture.
    public func cancel() { if recorder.isRecording { _ = recorder.end() } }
}
