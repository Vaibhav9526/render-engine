import AppKit
// tile out.png in1.png in2.png ...: 2x2 grid of equally sized images
let a = CommandLine.arguments
let imgs = a.dropFirst(2).compactMap { NSImage(contentsOfFile: $0) }
guard let f = imgs.first else { exit(1) }
let w = f.size.width / 2, h = f.size.height / 2
let cols = 2, rows = (imgs.count + 1) / 2
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w) * cols, pixelsHigh: Int(h) * rows, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
for (i, im) in imgs.enumerated() { im.draw(in: NSRect(x: CGFloat(i % cols) * w, y: CGFloat(rows - 1 - i / cols) * h, width: w, height: h)) }
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[1]))
