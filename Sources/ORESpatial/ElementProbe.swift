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

/// The real interface element under a screen point (a button, a field, a menu item) through the Accessibility API.
/// Optional: needs the Accessibility permission; without it `elementAt` returns nil and the screenshot crop is used alone.
public enum ElementProbe {
    public static var isAvailable: Bool { AXIsProcessTrusted() }

    /// `point` is in global display coordinates with the origin at the top left of the main display.
    public static func elementAt(_ point: CGPoint) -> ElementInfo? {
        guard AXIsProcessTrusted() else { return nil }
        let system = AXUIElementCreateSystemWide()
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success, let element = hit else { return nil }
        func string(_ key: String) -> String? {
            var v: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &v) == .success, let s = v as? String, !s.isEmpty else { return nil }
            return String(s.prefix(200))
        }
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        return ElementInfo(role: string(kAXRoleAttribute as String) ?? "unknown",
                           title: string(kAXTitleAttribute as String),
                           detail: string(kAXDescriptionAttribute as String) ?? string(kAXHelpAttribute as String),
                           value: string(kAXValueAttribute as String),
                           app: NSRunningApplication(processIdentifier: pid)?.localizedName)
    }
}

public enum SpatialPrompt {
    /// The sentence handed to the model next to the cropped screenshot.
    public static func describe(_ gesture: Gesture, element: ElementInfo?, display: CGSize) -> String {
        var parts: [String] = []
        switch gesture {
        case let .hover(x, y): parts.append("The person held the talk keys and rested the pointer at (\(Int(x)), \(Int(y))) on a \(Int(display.width)) by \(Int(display.height)) screen.")
        case let .circle(r): parts.append("The person held the talk keys and drew a circle around the region x \(Int(r.minX)), y \(Int(r.minY)), \(Int(r.width)) by \(Int(r.height)).")
        case let .stroke(r): parts.append("The person held the talk keys and drew across the region x \(Int(r.minX)), y \(Int(r.minY)), \(Int(r.width)) by \(Int(r.height)).")
        case .none: return ""
        }
        if let e = element {
            var d = "Under the pointer is a \(e.role)"
            if let t = e.title { d += " titled \"\(t)\"" }
            if let a = e.detail { d += ", described as \"\(a)\"" }
            if let v = e.value { d += ", with value \"\(v)\"" }
            if let app = e.app { d += ", in \(app)" }
            parts.append(d + ".")
        }
        parts.append("Their question is about that spot; the attached image is cropped to it.")
        return parts.joined(separator: " ")
    }
}
