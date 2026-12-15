import AppKit
import ImageIO
import CoreImage
import OREAgent
import OREScene
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Owns the temporary attachment until the agent turn is complete.
final class CapturedDisplay {
    let image: AgentScreenshot
    private let directory: URL

    private init(image: AgentScreenshot, directory: URL) {
        self.image = image
        self.directory = directory
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    @MainActor
    static func source(_ screen: NSScreen) async throws -> (SCContentFilter, SCStreamConfiguration)? {
        guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else {
            return nil
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == id }) else { return nil }
        let ownApp = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: ownApp, exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.width = display.width
        configuration.height = display.height
        configuration.showsCursor = false
        return (filter, configuration)
    }

    @MainActor
    static func capture(_ screen: NSScreen) async throws -> CapturedDisplay? {
        let frame = screen.frame
        guard let (filter, configuration) = try await source(screen) else { return nil }
        let screenshot = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        try Task.checkCancellation()
        return try write(screenshot, frame: frame)
    }

    static func write(_ screenshot: CGImage, frame: CGRect) throws -> CapturedDisplay {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ore-capture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                               attributes: [.posixPermissions: 0o700])
        let url = directory.appendingPathComponent("display.png")
        do {
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            CGImageDestinationAddImage(destination, screenshot, nil)
            guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
            let geometry = ScreenshotDisplay(number: 1, frame: frame, pixels: CGSize(width: screenshot.width, height: screenshot.height))
            return CapturedDisplay(image: AgentScreenshot(url: url, display: geometry), directory: directory)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}

/// The review loop reads one current frame, even if the network falls behind.
@MainActor
final class ReviewDisplay: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private var latest: CVPixelBuffer?
    private let context = CIContext()

    func start(_ screen: NSScreen) async throws {
        guard SarvamPrivacy.sendScreenshots(), let (filter, config) = try await CapturedDisplay.source(screen) else { return }
        try Task.checkCancellation()
        guard SarvamPrivacy.sendScreenshots() else { return }
        let scale = min(1, 1024.0 / Double(max(config.width, config.height)))
        config.width = Int(Double(config.width) * scale)
        config.height = Int(Double(config.height) * scale)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 4)
        config.queueDepth = 3
        config.capturesAudio = false
        let capture = SCStream(filter: filter, configuration: config, delegate: self)
        try capture.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
        stream = capture
        do {
            try await capture.startCapture()
            if Task.isCancelled || stream !== capture || !SarvamPrivacy.sendScreenshots() {
                try? await capture.stopCapture()
                clear(capture)
            }
        } catch {
            clear(capture)
            throw error
        }
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        MainActor.assumeIsolated {
            guard self.stream === stream, type == .screen, sampleBuffer.isValid,
                  let info = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
                  let status = info[.status] as? Int, status != SCFrameStatus.idle.rawValue else { return }
            latest = status == SCFrameStatus.complete.rawValue ? sampleBuffer.imageBuffer : nil
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in clear(stream) }
    }

    private func clear(_ capture: SCStream) {
        guard stream === capture else { return }
        stream = nil
        latest = nil
    }

    func stop() {
        guard let capture = stream else { return }
        clear(capture)
        capture.stopCapture { _ in }
    }

    func frame<T>(_ encode: @escaping (CGImage) -> T?) async -> T? {
        guard SarvamPrivacy.sendScreenshots(), let latest, let capture = stream else { return nil }
        let image = await Task.detached(priority: .utility) { [context] () -> T? in
            let source = CIImage(cvPixelBuffer: latest)
            guard let cg = context.createCGImage(source, from: source.extent) else { return nil }
            return encode(cg)
        }.value
        return stream === capture && SarvamPrivacy.sendScreenshots() ? image : nil
    }
}
