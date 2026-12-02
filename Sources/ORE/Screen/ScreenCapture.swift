import Foundation

public enum ScreenCapture {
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
