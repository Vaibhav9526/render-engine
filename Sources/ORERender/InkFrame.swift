import Metal
import CoreGraphics

extension InkRenderer {
    /// Encodes the same layer order for snapshots and live frames. All passes use one queue.
    func encodeFrame(at time: Double, into target: MTLTexture, on buffer: MTLCommandBuffer,
                     backdrop: InkBackdrop, color: MTLClearColor = MTLClearColor(),
                     image: MTLTexture? = nil) throws {
        let xScale = Double(target.width) / Double(canvas.x)
        let yScale = Double(target.height) / Double(canvas.y)
        let canvasSize = CGSize(width: Double(canvas.x), height: Double(canvas.y))
        var projections: [Int: CGPoint]?
        var stageLayer: MTLTexture?
        var labelInputs: LabelStageInputs?
        let activeWindows = windows.compactMap { window -> (InkWindow, Float)? in
            if let answerEnd, time >= answerEnd { return nil }
            let appearance = window.appearance(at: time)
            return appearance > 0 ? (window, appearance) : nil
        }

        if let stageRenderer, stageWindow == nil || activeWindows.contains(where: { $0.0.index == stageWindow }) {
            let size = stageRect?.size ?? canvasSize
            let width = stageRect == nil ? target.width : max(1, Int((size.width * min(2, xScale)).rounded()))
            let height = stageRect == nil ? target.height : max(1, Int((size.height * min(2, yScale)).rounded()))
            let texture = try layer(width: width, height: height, reusing: stageTexture)
            stageTexture = texture
            let start = max(stageStart, activeWindows.first { $0.0.index == stageWindow }?.0.start ?? stageStart)
            let raw = max(0, time - start)
            let elapsed = stageClockOverride.map { max(0, $0(raw)) } ?? raw
            try stageRenderer.encode(at: elapsed, into: texture, on: buffer, background: stageBackingColor)
            stageLayer = texture
            labelInputs = stageLabelInputs(at: time)
            let pixels = CGSize(width: width, height: height)
            projections = stageRenderer.projectedParts(at: elapsed, canvas: pixels).mapValues { p in
                CGPoint(x: (stageRect?.minX ?? 0) + p.x * size.width / pixels.width,
                        y: (stageRect?.minY ?? 0) + p.y * size.height / pixels.height)
            }
        }

        var windowLayers: [(MTLTexture, CGRect, Float)] = []
        for (window, appearance) in activeWindows {
            let surface = window.surface
            let width = Int((Double(surface.size.x) * min(2, xScale)).rounded(.up))
            let height = Int((Double(surface.size.y) * min(2, yScale)).rounded(.up))
            let texture = try layer(width: width, height: height, reusing: windowTextures[window.index])
            windowTextures[window.index] = texture
            let encoder = try pass(texture, on: buffer)
            drawLayers(.cards, at: time, on: encoder, backdrop: backdrop, window: window)
            if let clip = bodyScissor(window, texture: texture) {
                encoder.setScissorRect(clip)
                let hasStage = window.index == stageWindow
                if hasStage, let stageLayer, let stageRect {
                    drawBackdrop(stageLayer, rect: stageRect, surface: surface, on: encoder)
                }
                drawLayers(.content, at: time, on: encoder, backdrop: backdrop,
                           projectedParts: hasStage ? projections : nil,
                           labelInputs: hasStage ? labelInputs : nil, window: window)
            }
            encoder.endEncoding()

            let scale = StageEntry.cardScale(progress: appearance)
            let w = Double(surface.size.x) * scale, h = Double(surface.size.y) * scale
            let destination = CGRect(x: window.bounds.midX - w / 2, y: window.bounds.midY - h / 2, width: w, height: h)
            windowLayers.append((texture, destination, appearance))
        }

        let encoder = try pass(target, on: buffer, color: color)
        if let image { drawBackdrop(image, on: encoder) }
        if let stageLayer, stageRect == nil || framelessStage {
            drawLayers(.cards, at: time, on: encoder, backdrop: backdrop)
            drawBackdrop(stageLayer, rect: framelessStage ? stageRect : nil, on: encoder)
            drawLayers(.content, at: time, on: encoder, backdrop: backdrop, projectedParts: projections,
                           labelInputs: labelInputs)
        } else {
            encode(at: time, on: encoder, backdrop: backdrop)
        }
        for (texture, rect, opacity) in windowLayers {
            drawBackdrop(texture, rect: rect, opacity: opacity, on: encoder)
        }
        encoder.endEncoding()
    }


    /// The solid colour behind a frameless model, or clear: only when the model would vanish into the screen under it.
    var stageBackingColor: MTLClearColor? {
        switch stageBacking {
        case "light": return MTLClearColor(red: 0.93, green: 0.94, blue: 0.96, alpha: 0.96)   // the product's cool light-grey card
        case "dark": return MTLClearColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 0.94)
        default: return nil
        }
    }

    private func bodyScissor(_ window: InkWindow, texture: MTLTexture) -> MTLScissorRect? {
        let surface = window.surface
        let xScale = Double(texture.width) / Double(surface.size.x)
        let yScale = Double(texture.height) / Double(surface.size.y)
        let rect = window.body.offsetBy(dx: -Double(surface.origin.x), dy: -Double(surface.origin.y))
        let x = Int((rect.minX * xScale).rounded(.up))
        let y = Int((rect.minY * yScale).rounded(.up))
        let width = Int((rect.maxX * xScale).rounded(.down)) - x
        let height = Int((rect.maxY * yScale).rounded(.down)) - y
        guard width > 0, height > 0 else { return nil }
        return MTLScissorRect(x: x, y: y, width: width, height: height)
    }

    private func layer(width: Int, height: Int, reusing texture: MTLTexture?) throws -> MTLTexture {
        if let texture, texture.width == width, texture.height == height { return texture }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width,
                                                                   height: height, mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = [.renderTarget, .shaderRead]
        guard let layer = device.makeTexture(descriptor: descriptor) else { throw InkError("Could not allocate ink layer") }
        return layer
    }

    private func pass(_ target: MTLTexture, on buffer: MTLCommandBuffer,
                      color: MTLClearColor = MTLClearColor()) throws -> MTLRenderCommandEncoder {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = color
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { throw InkError("Could not draw ink") }
        return encoder
    }
}
