import Foundation
import ApplicationServices
import AppKit

public struct ElementInfo: Equatable {
    public var role: String
    public var title: String?
    public var detail: String?
    public var value: String?
    public var app: String?
    public init(role: String, title: String? = nil, detail: String? = nil, value: String? = nil, app: String? = nil) {
        self.role = role; self.title = title; self.detail = detail; self.value = value; self.app = app
    }
}

/// The text around an element that tells the model what it belongs to: its containers, its neighbours and any selection.
public struct ElementContext: Equatable {
    public var parents: [String] = []        // innermost first, e.g. "toolbar \"Format\"", "window \"Draft.md\""
    public var nearby: [String] = []         // titles and labels of siblings close to the pointer, nearest first
    public var selectedText: String?
    public init(parents: [String] = [], nearby: [String] = [], selectedText: String? = nil) {
        self.parents = parents; self.nearby = nearby; self.selectedText = selectedText
    }
    public var isEmpty: Bool { parents.isEmpty && nearby.isEmpty && selectedText == nil }
}

/// One node of the Accessibility tree, reduced to what the context builder reads. The real implementation wraps an
/// `AXUIElement`; tests supply a fake tree.
public protocol AXNode {
    func string(_ attribute: String) -> String?
    /// Global top-left coordinates, the same space as the probe point.
    var frame: CGRect? { get }
    var parent: AXNode? { get }
    var children: [AXNode] { get }
}

public enum SpatialPrivacy {
    private static let sensitive = try! NSRegularExpression(pattern:
        "pass ?(word|code|phrase)|passwd|\\bpwd\\b|secret|token|api ?key|private ?key|\\bcvv\\b|\\bcvc\\b|security code|card number|\\botp\\b|one[- ]time|\\bpin\\b|social security|\\bssn\\b|recovery (code|key)",
        options: [.caseInsensitive])

    /// True for secure text fields and for fields that name themselves like a secret. Their value, selection and
    /// neighbouring values are never read.
    public static func isSensitive(role: String?, subrole: String?, labels: [String?]) -> Bool {
        if role == "AXSecureTextField" || subrole == "AXSecureTextField" { return true }
        for case let label? in labels {
            if sensitive.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)) != nil { return true }
        }
        return false
    }

    public static func isSensitive(_ node: AXNode) -> Bool {
        isSensitive(role: node.string("AXRole"), subrole: node.string("AXSubrole"),
                    labels: [node.string("AXTitle"), node.string("AXDescription"), node.string("AXPlaceholderValue"), node.string("AXIdentifier"), node.string("AXHelp")])
    }
}

public enum ContextBuilder {
    public static let nearbyRadius = 200.0
    public static let maxNearby = 6
    public static let maxNearbyCharacters = 300
    public static let maxSelectedCharacters = 200
    static let containerRoles: Set<String> = ["AXWindow", "AXSheet", "AXToolbar", "AXGroup", "AXTabGroup", "AXSplitGroup", "AXList", "AXOutline", "AXTable", "AXRadioGroup", "AXPopover", "AXWebArea", "AXMenuBar", "AXScrollArea"]
    static let textRoles: Set<String> = ["AXTextArea", "AXTextField", "AXComboBox", "AXWebArea"]

    public static func clip(_ s: String, _ n: Int) -> String {
        let one = s.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return one.count <= n ? one : String(one.prefix(n - 1)) + "…"
    }

    static func label(_ node: AXNode) -> String? {
        for key in ["AXTitle", "AXDescription"] { if let s = node.string(key), !s.isEmpty { return s } }
        return nil
    }

    /// `point` is in the same space as the nodes' frames (global top left).
    public static func build(element: AXNode, point: CGPoint) -> ElementContext {
        var context = ElementContext()
        if !SpatialPrivacy.isSensitive(element), let role = element.string("AXRole"), textRoles.contains(role),
           let selection = element.string("AXSelectedText"), !selection.isEmpty {
            context.selectedText = clip(selection, maxSelectedCharacters)
        }

        var node = element.parent
        var depth = 0
        while let current = node, depth < 10 {
            if let role = current.string("AXRole"), role != "AXApplication", containerRoles.contains(role), let title = label(current) {
                let kind = String(role.dropFirst(2)).lowercased()
                let entry = "\(kind) \"\(clip(title, 60))\""
                if context.parents.last != entry { context.parents.append(entry) }
            }
            node = current.parent
            depth += 1
        }
        if context.parents.count > 4 { context.parents = Array(context.parents.prefix(3)) + [context.parents.last!] }

        if let siblings = element.parent?.children {
            var candidates: [(distance: Double, text: String)] = []
            let own = element.string("AXTitle") ?? element.string("AXDescription")
            for sibling in siblings.prefix(60) {
                guard let frame = sibling.frame, !SpatialPrivacy.isSensitive(sibling) else { continue }
                let distance = hypot(frame.midX - point.x, frame.midY - point.y)
                guard distance <= nearbyRadius else { continue }
                var text = label(sibling)
                if text == nil, sibling.string("AXRole") == "AXStaticText" { text = sibling.string("AXValue") }
                guard let t = text, !t.isEmpty, t != own else { continue }
                candidates.append((distance, clip(t, 60)))
            }
            var used = 0
            for c in candidates.sorted(by: { $0.distance < $1.distance }) where context.nearby.count < maxNearby {
                if context.nearby.contains(c.text) || used + c.text.count > maxNearbyCharacters { continue }
                context.nearby.append(c.text); used += c.text.count
            }
        }
        return context
    }

    public static func describe(_ context: ElementContext) -> String {
        var parts: [String] = []
        if !context.parents.isEmpty { parts.append("It sits inside " + context.parents.joined(separator: ", inside ") + ".") }
        if !context.nearby.isEmpty { parts.append("Nearby on screen: " + context.nearby.map { "\"\($0)\"" }.joined(separator: ", ") + ".") }
        if let s = context.selectedText { parts.append("Selected text there: \"\(s)\".") }
        return parts.joined(separator: " ")
    }
}

/// One window of the on-screen list, front to back.
public struct WindowInfo: Equatable {
    public var pid: Int32
    public var layer: Int
    public var bounds: CGRect       // global top-left coordinates
    public var alpha: Double
    public init(pid: Int32, layer: Int, bounds: CGRect, alpha: Double = 1) { self.pid = pid; self.layer = layer; self.bounds = bounds; self.alpha = alpha }
}

public enum WindowProbe {
    /// The frontmost real window at a point, skipping our own windows (the click-through trail overlay). Nil means the
    /// point is on the bare desktop.
    public static func topWindow(at point: CGPoint, in windows: [WindowInfo], excludingPID own: Int32?) -> WindowInfo? {
        windows.first { $0.pid != own && $0.layer >= 0 && $0.alpha > 0.01 && $0.bounds.contains(point) }
    }

    public static func onScreenWindows() -> [WindowInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { d in
            guard let pid = d[kCGWindowOwnerPID as String] as? Int32, let layer = d[kCGWindowLayer as String] as? Int,
                  let b = d[kCGWindowBounds as String] as? [String: Any], let rect = CGRect(dictionaryRepresentation: b as CFDictionary) else { return nil }
            return WindowInfo(pid: pid, layer: layer, bounds: rect, alpha: (d[kCGWindowAlpha as String] as? Double) ?? 1)
        }
    }
}

/// An `AXUIElement` as an `AXNode`. Every call is bounded by a short messaging timeout so a hung app cannot stall a question.
struct LiveAXNode: AXNode {
    let element: AXUIElement
    init(_ element: AXUIElement) { self.element = element; AXUIElementSetMessagingTimeout(element, 0.4) }

    func string(_ attribute: String) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &v) == .success, let s = v as? String, !s.isEmpty else { return nil }
        return s
    }
    var frame: CGRect? {
        var p: CFTypeRef?, s: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &p) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &s) == .success,
              let pv = p, let sv = s, CFGetTypeID(pv) == AXValueGetTypeID(), CFGetTypeID(sv) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(pv as! AXValue, .cgPoint, &origin), AXValueGetValue(sv as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }
    var parent: AXNode? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &v) == .success, let r = v, CFGetTypeID(r) == AXUIElementGetTypeID() else { return nil }
        return LiveAXNode(r as! AXUIElement)
    }
    var children: [AXNode] {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &v) == .success, let list = v as? [AXUIElement] else { return [] }
        return list.prefix(60).map { LiveAXNode($0) }
    }
    var pid: pid_t { var p: pid_t = 0; AXUIElementGetPid(element, &p); return p }
}

/// What the Accessibility API and the window list say about a point.
public struct ProbeResult {
    public var element: ElementInfo?
    public var context: ElementContext?
    /// No app window is under the pointer: it is on the bare desktop. Known without the Accessibility permission.
    public var isDesktop: Bool
}

/// The real interface element under a screen point (a button, a field, a menu item) through the Accessibility API.
/// Optional: needs the Accessibility permission; without it the element is nil and the screenshot crop is used alone.
public enum ElementProbe {
    public static var isAvailable: Bool { AXIsProcessTrusted() }

    /// `point` is in global coordinates: origin at the top left of the primary display, y down.
    public static func probe(at point: CGPoint) -> ProbeResult {
        let own = ProcessInfo.processInfo.processIdentifier
        let windows = WindowProbe.onScreenWindows()
        let top = WindowProbe.topWindow(at: point, in: windows, excludingPID: own)
        guard AXIsProcessTrusted() else { return ProbeResult(element: nil, context: nil, isDesktop: top == nil) }

        var hit: AXUIElement?
        var found: LiveAXNode?
        var err = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit)
        if err == .success, let e = hit { found = LiveAXNode(e) }
        // The system-wide hit can land on our own click-through overlay; ask the app that owns the real window instead.
        if found == nil || found!.pid == own, let top {
            hit = nil
            err = AXUIElementCopyElementAtPosition(AXUIElementCreateApplication(top.pid), Float(point.x), Float(point.y), &hit)
            found = err == .success ? hit.map { LiveAXNode($0) } : nil
        }
        guard let node = found, node.pid != own else { return ProbeResult(element: nil, context: nil, isDesktop: top == nil) }
        let info = elementInfo(node)
        let context = ContextBuilder.build(element: node, point: point)
        return ProbeResult(element: info, context: context.isEmpty ? nil : context, isDesktop: top == nil)
    }

    public static func elementInfo(_ node: AXNode, app: String? = nil) -> ElementInfo {
        let sensitive = SpatialPrivacy.isSensitive(node)
        func clip(_ s: String?, _ n: Int) -> String? { s.map { ContextBuilder.clip($0, n) } }
        var name = app
        if name == nil, let live = node as? LiveAXNode { name = NSRunningApplication(processIdentifier: live.pid)?.localizedName }
        return ElementInfo(role: node.string("AXRole") ?? "unknown",
                           title: clip(node.string("AXTitle"), 120),
                           detail: clip(node.string("AXDescription") ?? node.string("AXHelp"), 120),
                           value: sensitive ? nil : clip(node.string("AXValue"), 160),
                           app: name)
    }

    /// Kept for callers that only want the element.
    public static func elementAt(_ point: CGPoint) -> ElementInfo? { probe(at: point).element }
}

public enum CropStatus: Equatable {
    case attached
    case unavailable(String)
}

public enum SpatialPrompt {
    /// The text handed to the model next to the cropped screenshot.
    public static func describe(_ gesture: Gesture, element: ElementInfo?, display: CGSize, context: ElementContext? = nil,
                                isDesktop: Bool = false, focus: CGRect? = nil, crop: CropStatus = .attached) -> String {
        var parts: [String] = []
        switch gesture {
        case let .hover(x, y): parts.append("The person held the talk keys and rested the pointer at (\(Int(x)), \(Int(y))) on a \(Int(display.width)) by \(Int(display.height)) screen.")
        case let .circle(r): parts.append("The person held the talk keys and drew a circle around the region x \(Int(r.minX)), y \(Int(r.minY)), \(Int(r.width)) by \(Int(r.height)).")
        case let .stroke(r): parts.append("The person held the talk keys and drew across the region x \(Int(r.minX)), y \(Int(r.minY)), \(Int(r.width)) by \(Int(r.height)).")
        case .none: return ""
        }
        if isDesktop {
            parts.append("The pointer is over empty desktop space; no app window is under it.")
        } else if let e = element {
            var d = "Under the pointer is a \(e.role)"
            if let t = e.title { d += " titled \"\(t)\"" }
            if let a = e.detail { d += ", described as \"\(a)\"" }
            if let v = e.value { d += ", with value \"\(v)\"" }
            if let app = e.app { d += ", in \(app)" }
            parts.append(d + ".")
            if let c = context, !c.isEmpty { parts.append(ContextBuilder.describe(c)) }
        }
        switch crop {
        case .attached:
            if let f = focus { parts.append("Their question is about that spot; the crop image shows region x \(Int(f.minX)), y \(Int(f.minY)), \(Int(f.width)) by \(Int(f.height)) of the screen.") }
            else { parts.append("Their question is about that spot; the attached image is cropped to it.") }
        case let .unavailable(reason):
            parts.append("Their question is about that spot. No cropped image is attached (\(reason)); rely on the description above.")
        }
        return parts.joined(separator: " ")
    }
}
