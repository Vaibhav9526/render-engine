import AppKit
import ImageIO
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
    static func capture(_ screen: NSScreen) async throws -> CapturedDisplay? {
        guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else {
            return nil
        }
        let frame = screen.frame
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == id }) else { return nil }
        let ownApp = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: ownApp, exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.width = display.width
        configuration.height = display.height
        configuration.showsCursor = false
        let screenshot = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        try Task.checkCancellation()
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
