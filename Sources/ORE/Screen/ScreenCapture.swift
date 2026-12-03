import AppKit
import ImageIO
import ORECursor
import ScreenCaptureKit
import UniformTypeIdentifiers

extension NSScreen {
    var captureDisplayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

final class CapturedScreens {
    struct Image {
        let number: Int
        let displayID: CGDirectDisplayID
        let pixels: CGSize
        let url: URL
    }

    let images: [Image]
    private let directory: URL

    init(images: [Image], directory: URL) {
        self.images = images
        self.directory = directory
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    var promptDescription: String {
        images.map { "screen\($0.number): \(Int($0.pixels.width)) × \(Int($0.pixels.height)) pixels" }
            .joined(separator: "; ")
    }

    func location(of tag: ScreenPointTag) -> CGPoint? {
        guard let image = images.first(where: { $0.number == tag.screen }),
              let frame = NSScreen.screens.first(where: { $0.captureDisplayID == image.displayID })?.frame else { return nil }
        return tag.location(in: frame, screenshotPixels: image.pixels)
    }
}

public enum ScreenCapture {
    /// Capture the drawing screen first, followed by other attached displays, for screenshot point tags.
    @MainActor
    static func captureScreens(startingWith screen: NSScreen) async throws -> CapturedScreens {
        guard let primaryID = screen.captureDisplayID else { throw EngineError("display ID unavailable") }
        let others = NSScreen.screens.compactMap(\.captureDisplayID).filter { $0 != primaryID }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let ownApplications = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ore-screens-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            var images: [CapturedScreens.Image] = []
            for (index, id) in ([primaryID] + others).enumerated() {
                try Task.checkCancellation()
                do {
                    guard let display = content.displays.first(where: { $0.displayID == id }) else {
                        throw EngineError("display unavailable during capture")
                    }
                    let filter = SCContentFilter(display: display, excludingApplications: ownApplications, exceptingWindows: [])
                    let config = SCStreamConfiguration()
                    config.width = display.width
                    config.height = display.height
                    config.showsCursor = false
                    let screenshot = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    let url = directory.appendingPathComponent("screen\(index + 1).png")
                    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                        throw EngineError("screen image could not be created")
                    }
                    CGImageDestinationAddImage(destination, screenshot, nil)
                    guard CGImageDestinationFinalize(destination) else { throw EngineError("screen image could not be written") }
                    let pixels = CGSize(width: screenshot.width, height: screenshot.height)
                    images.append(CapturedScreens.Image(number: index + 1, displayID: id, pixels: pixels, url: url))
                } catch {
                    if index == 0 { throw error }
                    // A secondary display can disconnect while the primary capture remains usable.
                }
            }
            try Task.checkCancellation()
            return CapturedScreens(images: images, directory: directory)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    /// Capture the main display to a PNG scaled to `width` pixels, so the agent's coordinates match the canvas grid.
    /// Needs Screen Recording permission for the calling app.
    public static func capture(width: Int, to url: URL) throws {
        func run(_ path: String, _ args: [String]) throws {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
            if p.terminationStatus != 0 { throw EngineError("\(path) exited \(p.terminationStatus)") }
        }
        try run("/usr/sbin/screencapture", ["-x", "-t", "png", url.path])
        try run("/usr/bin/sips", ["--resampleWidth", String(width), url.path])
    }
}
