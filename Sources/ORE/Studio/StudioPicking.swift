import Metal

/// Zero-based indices into the scene's beats, marks, and stage parts.
public struct StudioPartHit: Equatable, Sendable {
    public let beatIndex: Int
    public let markIndex: Int
    public let partIndex: Int
}

/// A request to read the frontmost part at a top-left-origin target pixel in this frame.
/// The result is delivered on a Metal callback thread after the caller commits the frame.
public struct StudioPickRequest: Sendable {
    public let pixel: SIMD2<Int>
    let completion: @Sendable (StudioPartHit?) -> Void

    public init(pixel: SIMD2<Int>, completion: @escaping @Sendable (StudioPartHit?) -> Void) {
        self.pixel = pixel
        self.completion = completion
    }
}

struct StudioPickCandidate {
    let beat: Int
    let mark: Int
    let image: StudioImage

    func localPixel(_ pixel: SIMD2<Int>) -> MTLOrigin? {
        let v = image.viewport
        guard (v.x..<(v.x + v.width)).contains(pixel.x),
              (v.y..<(v.y + v.height)).contains(pixel.y) else { return nil }
        return MTLOrigin(x: pixel.x - v.x, y: pixel.y - v.y, z: 0)
    }
}

enum StudioPicking {
    static func encode(_ request: StudioPickRequest, candidates: [StudioPickCandidate], into buffer: MTLCommandBuffer) {
        let visible = candidates.compactMap { candidate in
            candidate.localPixel(request.pixel).map { (candidate, $0) }
        }
        let alignment = 256
        let bytesPerCandidate = 2 * alignment
        guard !visible.isEmpty, let results = buffer.device.makeBuffer(length: visible.count * bytesPerCandidate,
                                                                       options: .storageModeShared),
              let encoder = buffer.makeBlitCommandEncoder() else {
            buffer.addCompletedHandler { _ in request.completion(nil) }
            return
        }
        encoder.label = "Studio pick readback"
        func copy(_ texture: MTLTexture, pixel: MTLOrigin, offset: Int) {
            encoder.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: pixel,
                         sourceSize: MTLSize(width: 1, height: 1, depth: 1), to: results, destinationOffset: offset,
                         destinationBytesPerRow: alignment, destinationBytesPerImage: alignment)
        }
        for (i, (candidate, pixel)) in visible.enumerated() {
            copy(candidate.image.ids.opaque, pixel: pixel, offset: i * bytesPerCandidate)
            if let clear = candidate.image.ids.clear {
                copy(clear, pixel: pixel, offset: i * bytesPerCandidate + alignment)
            }
        }
        encoder.endEncoding()
        let indices = visible.map { (beat: $0.0.beat, mark: $0.0.mark, hasClear: $0.0.image.ids.clear != nil) }
        buffer.addCompletedHandler { finished in
            guard finished.status == .completed else { request.completion(nil); return }
            let bytes = results.contents()
            for i in indices.indices.reversed() {
                let entry = indices[i]
                let offset = i * bytesPerCandidate
                let opaque = bytes.load(fromByteOffset: offset, as: UInt32.self)
                let clear = entry.hasClear ? bytes.load(fromByteOffset: offset + alignment, as: UInt32.self) : 0
                let id = clear == 0 ? opaque : clear
                if id != 0 {
                    request.completion(StudioPartHit(beatIndex: entry.beat, markIndex: entry.mark, partIndex: Int(id) - 1))
                    return
                }
            }
            request.completion(nil)
        }
    }
}
