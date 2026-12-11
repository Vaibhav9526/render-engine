import AppKit
import AVFoundation
import ImageIO

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let main = directory.appendingPathComponent("ore-launch.mp4")
let loop = directory.appendingPathComponent("ore-launch-loop.mp4")

func verify(_ url: URL, size: CGSize, frames: Int, sound: Bool) async throws {
    let asset = AVURLAsset(url: url)
    let video = try await asset.loadTracks(withMediaType: .video)
    let audio = try await asset.loadTracks(withMediaType: .audio)
    let duration = try await asset.load(.duration).seconds
    precondition(video.count == 1 && audio.count == (sound ? 1 : 0))
    let track = video[0]
    let naturalSize = try await track.load(.naturalSize)
    let videoFormats = try await track.load(.formatDescriptions)
    precondition(naturalSize == size && CMFormatDescriptionGetMediaSubType(videoFormats[0]) == kCMVideoCodecType_H264)
    precondition(abs(duration - Double(frames) / 30) < 1e-5)
    let reader = try AVAssetReader(asset: asset)
    let videoOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ])
    reader.add(videoOutput)
    let audioOutput = audio.first.map { AVAssetReaderTrackOutput(track: $0, outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
    ]) }
    if let audioOutput { reader.add(audioOutput) }
    if let track = audio.first {
        let formats = try await track.load(.formatDescriptions)
        precondition(CMFormatDescriptionGetMediaSubType(formats[0]) == kAudioFormatMPEG4AAC)
    }
    precondition(reader.startReading())
    var count = 0
    var audioPeak = 0
    var audioSamples = 0
    while let sample = videoOutput.copyNextSampleBuffer() {
        precondition(abs(sample.presentationTimeStamp.seconds - Double(count) / 30) < 1e-5)
        guard let pixel = sample.imageBuffer else { preconditionFailure("Missing video frame") }
        CVPixelBufferLockBaseAddress(pixel, .readOnly)
        let bytes = CVPixelBufferGetBaseAddress(pixel)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(pixel)
        let w = CVPixelBufferGetWidth(pixel)
        let h = CVPixelBufferGetHeight(pixel)
        var brightest = 0
        var darkest = 255
        for row in Swift.stride(from: 5, to: h, by: 11) {
            for col in Swift.stride(from: 5, to: w, by: 11) {
                let i = row * stride + col * 4
                let value = (Int(bytes[i]) + Int(bytes[i + 1]) + Int(bytes[i + 2])) / 3
                brightest = max(brightest, value)
                darkest = min(darkest, value)
            }
        }
        CVPixelBufferUnlockBaseAddress(pixel, .readOnly)
        precondition(brightest - darkest > 45, "Blank frame \(count)")
        count += 1
    }
    while let sample = audioOutput?.copyNextSampleBuffer(), let block = sample.dataBuffer {
        let length = CMBlockBufferGetDataLength(block)
        var samples = [Int16](repeating: 0, count: length / 2)
        samples.withUnsafeMutableBytes {
            precondition(CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!) == noErr)
        }
        audioPeak = max(audioPeak, samples.map { abs(Int($0)) }.max() ?? 0)
        audioSamples += samples.count
    }
    precondition(reader.status == .completed && count == frames)
    if sound { precondition(audioSamples >= 27 * 48000 - 2048 && (4000..<32000).contains(audioPeak)) }
    print("\(url.lastPathComponent) \(naturalSize), \(count) frames, \(duration) s, \(audioSamples) audio samples, peak \(audioPeak)")
}

try await verify(main, size: CGSize(width: 1920, height: 1080), frames: 810, sound: true)
try await verify(loop, size: CGSize(width: 960, height: 540), frames: 180, sound: false)

let generator = AVAssetImageGenerator(asset: AVURLAsset(url: main))
generator.requestedTimeToleranceBefore = .zero
generator.requestedTimeToleranceAfter = .zero
generator.maximumSize = CGSize(width: 480, height: 270)
let stops = [0.0, 1.1, 3.0, 3.55, 4.92, 5.97, 6.65, 7.4, 8.9, 9.05, 9.7, 10.8,
             12.4, 13.93, 14.0, 14.65, 15.35, 16.73, 17.8, 19.0, 20.32, 21.7, 21.8, 22.9,
             23.13, 24.0, 24.87, 26.5]
for (sheet, start) in stride(from: 0, to: stops.count, by: 12).enumerated() {
    let times = Array(stops[start..<min(start + 12, stops.count)])
    let columns = 3
    let rows = (times.count + columns - 1) / columns
    let context = CGContext(data: nil, width: columns * 480, height: rows * 292, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(gray: 0.04, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
    for (index, time) in times.enumerated() {
        let position = CMTime(value: Int64((time * 30).rounded()), timescale: 30)
        let frame = try await generator.image(at: position).image
        let x = (index % columns) * 480, y = (rows - 1 - index / columns) * 292
        context.draw(frame, in: CGRect(x: x, y: y + 22, width: 480, height: 270))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSAttributedString(string: String(format: "%.2f s", position.seconds), attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white,
        ]).draw(at: CGPoint(x: x + 8, y: y + 3))
        NSGraphicsContext.current = nil
    }
    let target = output.appendingPathComponent("final-sheet-\(sheet + 1).png")
    let destination = CGImageDestinationCreateWithURL(target as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(destination))
}
