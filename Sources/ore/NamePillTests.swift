import AppKit
import Foundation
import ORECursor
import ORERender
import OREScene

func namePillTests() {
    guard let pill = NamePill("Mixer") else { check("a nonempty title produces a name pill", false); return }
    check("name pill uses the 12-point character-width and height formula",
          abs(pill.size.width - 57.6) < 0.001 && abs(pill.size.height - 22.8) < 0.001)
    check("name pills skip blank titles and measure graphemes",
          NamePill(" \n\t") == nil && NamePill("👩🏽‍💻")?.size == NamePill("M")?.size)

    let canvas = CGSize(width: 480, height: 300)
    let target = CGRect(x: 220, y: 130, width: 34, height: 20)
    let upper = CGRect(x: 0, y: 0, width: 480, height: target.minY)
    let left = CGRect(x: 0, y: 0, width: target.maxX + 4, height: canvas.height)
    let busy = [upper, left]
    let result = pill.placement(around: target, busy: busy, canvas: canvas)
    check("name pill selects a free spot when preferred candidates would cover text",
          result.map { rect in
              let full = rect.insetBy(dx: -1, dy: -1).union(rect.offsetBy(dx: 0, dy: 2))
              return full.minX > left.maxX && (busy + [target]).allSatisfy { TagPlacement.overlapArea(full, $0) == 0 }
          } ?? false)

    let corner = CGRect(x: 446, y: 278, width: 34, height: 22)
    check("name pill placement at a screen corner keeps the rim and shadow on screen",
          pill.placement(around: corner, busy: [], canvas: canvas).map { rect in
              let safe = CGRect(origin: .zero, size: canvas).insetBy(dx: 4, dy: 4)
              return safe.contains(rect.insetBy(dx: -1, dy: -2)) && TagPlacement.overlapArea(rect, corner) == 0
          } ?? false)
    check("name pills are suppressed when text fills the canvas or the capsule cannot fit",
          pill.placement(around: target, busy: [CGRect(origin: .zero, size: canvas)], canvas: canvas) == nil
              && pill.placement(around: .zero, busy: [], canvas: CGSize(width: 40, height: 24)) == nil)

    let fixture = ScreenTextBox(text: "Mixer", rect: target, isLine: true)
    var point = Mark(kind: "point", text: "Mixer", duration: 0.25, advance: 0.40)
    point.at = CGPoint(x: target.midX, y: target.midY)
    let snapped = ScreenSnap.apply(to: [point], boxes: [fixture])[0]
    var line = Mark(kind: "line", duration: 0.30, advance: 0.30)
    line.points = [.zero, CGPoint(x: 40, y: 40)]
    let path = PenPath(scene: InkScene(width: 480, height: 300, beats: [Beat(say: "", marks: [snapped, line])], lineDurations: [0.7]))
    check("a named point keeps its snapped target box and releases its pill as the pen travels",
          snapped.rect == target && path.stationaryMarkIndex(at: 0.1) == 0
              && path.stationaryMarkIndex(at: 0.3) == nil && path.stationaryMarkIndex(at: 0.5) == 1)

    let suite = "ore.cursor.selftest.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suite) else { check("cursor defaults suite is available", false); return }
    defer { defaults.removePersistentDomain(forName: suite) }
    check("cursor color defaults to Auto and retains the amber/blue luminance rule",
          CursorColorChoice.load(from: defaults) == .auto && CursorColorChoice.auto.accentHex == nil
              && CompanionColor.choose(luminance: 0.18) == .amber && CompanionColor.choose(luminance: 0.9) == .blue)
    let colors = CursorColorChoice.allCases.dropFirst().map(\.accentHex)
    check("explicit cursor colors match the recovered palette",
          colors == ["#3380FF", "#FF4C4C", "#D4A017", "#26C281"])
    check("each cursor choice persists and reloads from UserDefaults",
          (Array(CursorColorChoice.allCases.dropFirst()) + [.auto]).allSatisfy { choice in
              choice.save(to: defaults)
              return UserDefaults(suiteName: suite).map { CursorColorChoice.load(from: $0) == choice } ?? false
          })

    var card = Mark(kind: "card", duration: 0.4, advance: 0.4)
    card.rect = CGRect(x: 120, y: 28, width: 85, height: 80)
    var ring = Mark(kind: "ring", duration: 0.4, advance: 0.4)
    ring.at = CGPoint(x: 55, y: 72)
    ring.radius = 21
    var scene = InkScene(width: 224, height: 142, beats: [Beat(say: "", marks: [ring, card])])
    scene.guideAccent = CursorColorChoice.green.accentHex
    scene.guidePaperTint = CursorColorChoice.green.paperHex
    do {
        let renderer = try InkRenderer(scene: scene)
        let bitmaps = try ["#171C23", "#FFFFFF"].compactMap {
            NSBitmapImageRep(data: try renderer.png(at: 2, background: $0))
        }
        check("the selected color renders on guide ink and tints paper on both backdrops", bitmaps.count == 2 && bitmaps.allSatisfy { image in
            let greenRing = (30..<80).contains { x in
                (45..<57).contains { y in
                    guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                    return color.greenComponent > color.redComponent + 0.3 && color.greenComponent > color.blueComponent + 0.1
                }
            }
            guard let paper = image.colorAt(x: 160, y: 66)?.usingColorSpace(.sRGB) else { return false }
            return greenRing && paper.greenComponent > paper.redComponent && paper.redComponent > paper.blueComponent
        })
    } catch {
        check("the selected guide color renders in the offscreen scene: " + error.localizedDescription, false)
    }
}
