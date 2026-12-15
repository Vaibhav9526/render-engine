import CoreGraphics
import Foundation
import ORESpatial
import OREScene
import OREAgent

private struct FakeNode: AXNode {
    var attributes: [String: String] = [:]
    var frame: CGRect?
    var parentBox: [FakeNode] = []
    var kids: [FakeNode] = []
    func string(_ attribute: String) -> String? { attributes[attribute] }
    var parent: AXNode? { parentBox.first }
    var children: [AXNode] { kids }
}

private func node(_ role: String, _ title: String? = nil, frame: CGRect? = nil, extra: [String: String] = [:]) -> FakeNode {
    var a = extra; a["AXRole"] = role; if let title { a["AXTitle"] = title }
    return FakeNode(attributes: a, frame: frame)
}

func spatialPipelineTests() {
    // Coordinates: secondary display above the primary (cocoa y up), Retina scale handled by the crop size.
    let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let above = CGRect(x: 0, y: 900, width: 1920, height: 1080)
    let left = CGRect(x: -1280, y: -60, width: 1280, height: 1024)
    let pointOnAbove = CGPoint(x: 100, y: 1500)                              // cocoa
    let local = SpatialSpace.local(fromCocoa: pointOnAbove, screenFrame: above)
    check("cocoa point on a display above the primary becomes top-left local", local == CGPoint(x: 100, y: 480))
    let global = SpatialSpace.global(fromLocal: local, screenFrame: above, primaryHeight: 900)
    check("the Accessibility space puts a display above the primary at negative y", global == CGPoint(x: 100, y: -600))
    check("global and local convert back", SpatialSpace.local(fromGlobal: global, screenFrame: above, primaryHeight: 900) == local)
    let g2 = SpatialSpace.global(fromLocal: CGPoint(x: 10, y: 20), screenFrame: left, primaryHeight: 900)
    check("a display left of the primary gives negative x and a shifted y", g2 == CGPoint(x: -1270, y: 900 - 964 + 20))
    check("the primary display maps y flipped and x unchanged", SpatialSpace.global(fromLocal: CGPoint(x: 5, y: 7), screenFrame: primary, primaryHeight: 900) == CGPoint(x: 5, y: 7))
    check("the display under the pointer is picked", SpatialSpace.displayIndex(containing: pointOnAbove, frames: [primary, above, left]) == 1
          && SpatialSpace.displayIndex(containing: CGPoint(x: -5, y: 10), frames: [primary, above, left]) == 2)
    check("a pointer on a seam picks the nearest display", SpatialSpace.displayIndex(containing: CGPoint(x: 1440, y: 450), frames: [primary, left]) == 0)

    // A resting pointer sends no events: the recorder stamps the release time on the same point, which makes it a hover.
    var rest = Trail(); rest.add(x: 300, y: 200, at: 10.0); rest.add(x: 300, y: 200, at: 10.8)
    check("a pointer that never moved still counts its dwell as a hover", rest.points.count == 1 && { if case .hover = rest.classify() { return true }; return false }())

    // Crop sizing and clamping.
    check("a Retina crop doubles the points", SpatialCropper.pixelSize(for: CGRect(x: 0, y: 0, width: 280, height: 280), scale: 2) == CGSize(width: 560, height: 560))
    let big = SpatialCropper.pixelSize(for: CGRect(x: 0, y: 0, width: 2000, height: 1000), scale: 2)
    check("a huge crop is shrunk to the longest-side cap, keeping the ratio", big.width == 1600 && big.height == 800)
    check("a tiny focus is not usable", SpatialCropper.usable(CGRect(x: 10, y: 10, width: 3, height: 3), display: CGSize(width: 1440, height: 900)) == nil)
    let clamped = SpatialCropper.usable(CGRect(x: -30, y: 800, width: 200, height: 200), display: CGSize(width: 1440, height: 900))
    check("a focus past the edge is clamped onto the display", clamped == CGRect(x: 0, y: 800, width: 170, height: 100))

    // Windows: our own overlay never counts; no window means the desktop.
    let windows = [WindowInfo(pid: 50, layer: 1000, bounds: CGRect(x: 0, y: 0, width: 1440, height: 900)),
                   WindowInfo(pid: 70, layer: 0, bounds: CGRect(x: 200, y: 100, width: 600, height: 400)),
                   WindowInfo(pid: 80, layer: 0, bounds: CGRect(x: 0, y: 0, width: 300, height: 300))]
    check("the topmost non-own window is found past the overlay", WindowProbe.topWindow(at: CGPoint(x: 250, y: 150), in: windows, excludingPID: 50)?.pid == 70)
    check("a point on bare desktop finds no window", WindowProbe.topWindow(at: CGPoint(x: 1000, y: 800), in: windows, excludingPID: 50) == nil)

    // Context: parents, nearby text, selection, secrets.
    let toolbar = node("AXToolbar", "Format")
    let window = node("AXWindow", "Draft.md")
    var button = node("AXButton", "Bold", frame: CGRect(x: 100, y: 100, width: 30, height: 30))
    var italic = node("AXButton", "Italic", frame: CGRect(x: 140, y: 100, width: 30, height: 30))
    let far = node("AXButton", "Share", frame: CGRect(x: 900, y: 100, width: 30, height: 30))
    let label = node("AXStaticText", nil, frame: CGRect(x: 100, y: 60, width: 60, height: 20), extra: ["AXValue": "Font size"])
    var bar = toolbar; bar.parentBox = [window]; bar.kids = [button, italic, far, label]
    button.parentBox = [bar]; italic.parentBox = [bar]
    let ctx = ContextBuilder.build(element: button, point: CGPoint(x: 115, y: 115))
    check("parents list the toolbar then the window", ctx.parents == ["toolbar \"Format\"", "window \"Draft.md\""])
    check("nearby siblings include close labels, not far ones or the element itself", ctx.nearby.contains("Italic") && ctx.nearby.contains("Font size") && !ctx.nearby.contains("Share") && !ctx.nearby.contains("Bold"))
    check("the nearest sibling comes first", ctx.nearby.first == "Italic")

    var area = node("AXTextArea", nil, frame: CGRect(x: 0, y: 0, width: 400, height: 300), extra: ["AXSelectedText": String(repeating: "word ", count: 80)])
    area.parentBox = [window]
    let areaContext = ContextBuilder.build(element: area, point: CGPoint(x: 50, y: 50))
    check("selected text of a text area is included and bounded", (areaContext.selectedText?.count ?? 0) > 20 && areaContext.selectedText!.count <= ContextBuilder.maxSelectedCharacters)

    var secure = node("AXTextField", nil, frame: CGRect(x: 0, y: 0, width: 200, height: 20), extra: ["AXSubrole": "AXSecureTextField", "AXSelectedText": "hunter2", "AXValue": "hunter2"])
    secure.parentBox = [window]
    check("a secure text field is sensitive and its selection is not read", SpatialPrivacy.isSensitive(secure) && ContextBuilder.build(element: secure, point: .zero).selectedText == nil)
    let named = node("AXTextField", nil, extra: ["AXPlaceholderValue": "Enter your password"])
    check("a field that names itself a password is sensitive", SpatialPrivacy.isSensitive(named))
    check("a card number or a token is sensitive", SpatialPrivacy.isSensitive(node("AXTextField", "Card number")) && SpatialPrivacy.isSensitive(node("AXTextField", "API key")))
    check("an ordinary field is not sensitive", !SpatialPrivacy.isSensitive(node("AXTextField", "Search")) && !SpatialPrivacy.isSensitive(node("AXButton", "Pinned items")))
    var parentWithSecret = node("AXGroup", "Login"); parentWithSecret.kids = [secure, button]
    var probeButton = button; probeButton.parentBox = [parentWithSecret]
    var secretLabeled = node("AXStaticText", nil, frame: CGRect(x: 90, y: 90, width: 40, height: 10), extra: ["AXValue": "swordfish", "AXDescription": "Password hint"])
    secretLabeled.parentBox = [parentWithSecret]
    parentWithSecret.kids = [secure, secretLabeled, probeButton]
    probeButton.parentBox = [parentWithSecret]
    let near = ContextBuilder.build(element: probeButton, point: CGPoint(x: 115, y: 115))
    check("neighbouring secret fields never leak into the nearby text", !near.nearby.joined().contains("swordfish") && !near.nearby.joined().contains("hunter2") && !near.nearby.joined().contains("Password"))
    var many = node("AXGroup", "Many")
    many.kids = (0..<40).map { node("AXButton", String(repeating: "x", count: 50) + "\($0)", frame: CGRect(x: 100 + Double($0), y: 100, width: 10, height: 10)) }
    var lone = node("AXButton", "Lone", frame: CGRect(x: 100, y: 100, width: 10, height: 10)); lone.parentBox = [many]
    let bounded = ContextBuilder.build(element: lone, point: CGPoint(x: 105, y: 105))
    check("nearby text is bounded in count and size", bounded.nearby.count <= ContextBuilder.maxNearby && bounded.nearby.joined().count <= ContextBuilder.maxNearbyCharacters)

    // Prompt text.
    let display = CGSize(width: 1440, height: 900)
    let withContext = SpatialPrompt.describe(.hover(x: 115, y: 115), element: ElementInfo(role: "AXButton", title: "Bold", app: "Notes"), display: display,
                                             context: ctx, focus: CGRect(x: 0, y: 0, width: 280, height: 280))
    check("the prompt carries the parent chain, nearby labels and the crop region", withContext.contains("toolbar \"Format\"") && withContext.contains("\"Italic\"") && withContext.contains("crop image shows region"))
    let noImage = SpatialPrompt.describe(.hover(x: 10, y: 10), element: nil, display: display, crop: .unavailable("Screen Recording is not allowed for this app"))
    check("without a crop the prompt says why and still describes the spot", noImage.contains("No cropped image is attached") && noImage.contains("Screen Recording") && noImage.contains("(10, 10)"))
    let desktop = SpatialPrompt.describe(.hover(x: 700, y: 400), element: ElementInfo(role: "AXScrollArea", app: "Finder"), display: display, isDesktop: true)
    check("a hover on the bare desktop says so instead of naming Finder's list", desktop.contains("empty desktop space") && !desktop.contains("Finder"))
    check("a question with no gesture adds nothing", SpatialPrompt.describe(.none, element: nil, display: display, context: ctx).isEmpty)
    let longValue = ContextBuilder.clip(String(repeating: "a\n", count: 300), 100)
    check("clipping flattens newlines and ends with an ellipsis", longValue.count == 100 && !longValue.contains("\n") && longValue.hasSuffix("…"))
    let info = ElementProbe.elementInfo(secure, app: "Safari")
    check("a secure field's value is not put in the element info", info.value == nil && info.role == "AXTextField")

    // Cropping with no permission returns text only (does not prompt).
    let capture = SpatialCapture(gesture: .hover(x: 300, y: 300), focus: CGRect(x: 160, y: 160, width: 280, height: 280), display: display, displayID: CGMainDisplayID(),
                                 displayFrame: primary, scale: 2, probePoint: CGPoint(x: 300, y: 300), overlayWindowIDs: [], element: nil)
    let sem = DispatchSemaphore(value: 0)
    var built: SpatialQuestion?
    Task.detached { built = await SpatialQuestionBuilder.build(capture, includeCrop: false); sem.signal() }
    _ = sem.wait(timeout: .now() + 10)
    check("includeCrop false gives the prompt and a reason, no image", built != nil && built!.cropPNG == nil && built!.cropUnavailable == "cropping is off" && built!.prompt.contains("(300, 300)"))
    let plain = SpatialTurnInput(spoken: "What is this?", spatial: nil)
    check("a turn with no gesture is the spoken question alone", plain.text == "What is this?" && plain.attachments.isEmpty)
    if let built {
        let turn = SpatialTurnInput(spoken: "What is this?", spatial: built)
        check("a turn with a gesture appends the screen context and has no attachment without a crop", turn.text.hasPrefix("What is this?") && turn.text.contains("[Screen context]") && turn.attachments.isEmpty)
        var withCrop = built; withCrop.cropPNG = Data([0x89, 0x50, 0x4E, 0x47])
        // Replay two captured answer shapes through the real parser and pen route. The offline
        // responder picks the cursor-only reply if the model input declares the question is about the hover.
        let sketch = #"{"say":"Sure, a quick pen sketch of Castro's tile instead.","marks":[{"do":"rect","rect":[1075,530,180,235],"color":"ink","size":4},{"do":"circle","at":[1165,600],"r":38,"color":"ink","size":4},{"do":"line","pts":[[1140,585],[1155,585]],"size":4},{"do":"line","pts":[[1175,585],[1190,585]],"size":4},{"do":"curve","pts":[[1145,625],[1165,635],[1185,625]],"size":4},{"do":"line","pts":[[1120,700],[1165,690],[1210,700]],"size":4},{"do":"text","at":[1120,745],"text":"CASTRO","size":24}]}"#
        func replay(_ turn: SpatialTurnInput, pointer: CGPoint) -> PenPath {
            let dot = """
            {"say":"That spot is empty wallpaper, just dots and a little cursor.","marks":[{"do":"dot","at":[\(Int(pointer.x)),\(Int(pointer.y))],"r":6}]}
            """
            var parser = BeatStreamParser(canvas: display)
            let events = parser.feed((turn.text.contains("Their question is about that spot") ? dot : sketch) + "\n")
            let beats = events.compactMap { event -> Beat? in
                if case let .beatDone(_, beat) = event { return beat }
                return nil
            }
            return PenPath(scene: InkScene(width: Int(display.width), height: Int(display.height), beats: beats))
        }
        let positions = [CGPoint(x: 230, y: 343), CGPoint(x: 88, y: 160),
                         CGPoint(x: 860, y: 190), CGPoint(x: 1310, y: 790)]
        var standaloneEntries: [CGPoint?] = [], pointingEntries: [CGPoint?] = []
        var standaloneHasCrop = false
        for point in positions {
            var hover = withCrop
            hover.gesture = .hover(x: point.x, y: point.y)
            hover.prompt = SpatialPrompt.describe(hover.gesture, element: nil, display: display, isDesktop: true)
            let standalone = SpatialTurnInput(spoken: "Can you draw a sketch of Castro?", spatial: hover)
            standaloneEntries.append(replay(standalone, pointer: point).entry)
            standaloneHasCrop = standaloneHasCrop || !standalone.attachments.isEmpty
            let pointing = SpatialTurnInput(spoken: "Can you sketch this?", spatial: hover)
            pointingEntries.append(replay(pointing, pointer: point).entry)
        }
        let entry = CGPoint(x: 1075, y: 530)
        check("standalone sketch ink starts at its drawing target for four resting pointer positions (got \(standaloneEntries))",
              standaloneEntries == positions.map { _ in Optional(entry) } && !standaloneHasCrop)
        check("a sketch of this keeps the hover reference at all four positions", pointingEntries == positions.map(Optional.some))
        var selection = withCrop
        selection.gesture = .circle(CGRect(x: 90, y: 90, width: 100, height: 100))
        check("a deliberate circled region still supplies its crop for a drawing",
              !SpatialTurnInput(spoken: "Sketch a motor driver", spatial: selection).attachments.isEmpty)
        check("a sketch follow-up uses conversation without an unrelated hover",
              SpatialTurnInput(spoken: "Just draw them", spatial: withCrop).text == "Just draw them")
        var path: URL?
        do {
            check("incidental hover leaves named questions alone",
                  SpatialTurnInput(spoken: "How does a windmill work?", spatial: withCrop).context == nil)
            let t = SpatialTurnInput(spoken: "What is this?", spatial: withCrop)
            path = t.attachments.first
            check("a crop becomes a temporary file that exists while the turn lives", path != nil && FileManager.default.fileExists(atPath: path!.path))
            withExtendedLifetime(t) {}
        }
        check("the temporary crop is deleted when the turn is released", path != nil && !FileManager.default.fileExists(atPath: path!.path))
    }
    var none: SpatialQuestion? = nil
    let sem2 = DispatchSemaphore(value: 0)
    var quiet = capture; quiet.gesture = .none
    Task.detached { none = await SpatialQuestionBuilder.build(quiet); sem2.signal() }
    _ = sem2.wait(timeout: .now() + 10)
    check("no gesture gives no question", none == nil)
}
