import AppKit
import SwiftUI

enum ReferenceStyle {
    // Reference CSS, PR #44: menu/page matte, divider, changelog blue, and menu text tracking.
    static let matte = Color(red: 245 / 255, green: 245 / 255, blue: 245 / 255)
    static let divider = Color.black.opacity(0.05)
    static let blue = Color(red: 15 / 255, green: 127 / 255, blue: 1)
    static let paleBlue = Color(red: 214 / 255, green: 230 / 255, blue: 1)
    static let tracking: CGFloat = -0.42

    static let menuIcon = image("icon-light")
    static let mascotOpen = image("notch-open")
    static let mascotBlink = image("notch-blink")

    private static func image(_ name: String) -> NSImage? {
        Bundle.module.url(forResource: name, withExtension: "svg", subdirectory: "Reference").flatMap(NSImage.init(contentsOf:))
    }
}

public enum NotchActivity: String, CaseIterable {
    case idle = "Idle", listening = "Listening", thinking = "Thinking", speaking = "Speaking"
}

struct NotchView: View {
    let activity: NotchActivity
    let level: Float

    private let weights: [CGFloat] = [0.36, 0.68, 1, 0.76, 0.48, 0.24]

    var body: some View {
        HStack(spacing: 12) {
            if let mascot = activity == .thinking ? ReferenceStyle.mascotBlink : ReferenceStyle.mascotOpen {
                Image(nsImage: mascot).resizable().scaledToFit().frame(width: 31, height: 24)
                    .accessibilityHidden(true)
            }
            Text(activity.rawValue)
                .font(.system(size: 14, weight: .medium))
                .tracking(ReferenceStyle.tracking)
                .foregroundStyle(.white)
            Spacer(minLength: 10)
            if activity == .thinking {
                HStack(spacing: 5) {
                    ForEach(0..<3) { index in
                        Circle().fill(ReferenceStyle.paleBlue.opacity(1 - Double(index) * 0.22)).frame(width: 4, height: 4)
                    }
                }
                .accessibilityHidden(true)
            } else {
                let signal = CGFloat(level.isFinite ? min(max(level, 0), 1) : 0)
                HStack(spacing: 3) {
                    ForEach(weights.indices, id: \.self) { index in
                        Capsule().fill(index == 2 ? ReferenceStyle.paleBlue : ReferenceStyle.blue)
                            .frame(width: 3, height: 4 + 18 * signal * weights[index])
                    }
                }
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 17)
        .frame(width: 208, height: 44)
        .background(.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 16, bottomTrailingRadius: 16))
    }
}

public struct CaptionFocus: Equatable {
    public let before: String
    public let current: String
    public let after: String

    public init(text: String, wordIndex: Int?) {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard let wordIndex, words.indices.contains(wordIndex) else {
            (before, current, after) = ("", "", text)
            return
        }
        let word = words[wordIndex]
        before = String(text[..<word.startIndex])
        current = String(word)
        after = String(text[word.endIndex...])
    }
}

struct CaptionView: View {
    let text: String
    let word: Int?

    var body: some View {
        let focus = CaptionFocus(text: text, wordIndex: word)
        (Text(focus.before).foregroundColor(.white.opacity(0.68))
         + Text(focus.current).bold().foregroundColor(ReferenceStyle.paleBlue).underline()
         + Text(focus.after).foregroundColor(.white.opacity(word == nil ? 0.88 : 0.65)))
            .font(.system(size: 20, weight: .medium))
            .tracking(ReferenceStyle.tracking)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.black.opacity(0.92), in: RoundedRectangle(cornerRadius: 15))
            .accessibilityLabel(text)
    }
}

struct OnboardingView: View {
    let permissions: PermissionState
    let request: (AppPermission) -> Void
    let openSettings: (AppPermission) -> Void
    let refresh: () -> Void
    let proceed: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("Welcome to ORE").font(.system(size: 26, weight: .medium)).tracking(-0.78)
            Text("Set up screen and voice access to ask a question.")
                .font(.system(size: 14)).foregroundStyle(.secondary)
            ForEach(AppPermission.allCases) { permission in
                HStack(spacing: 12) {
                    Image(systemName: permission.symbol).font(.system(size: 16, weight: .medium))
                        .frame(width: 31, height: 31)
                        .background(ReferenceStyle.paleBlue, in: RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(permission.title).font(.system(size: 13, weight: .medium))
                        Text(permission.summary).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if permission.granted(permissions) {
                        Label("Allowed", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 11)).foregroundStyle(.green)
                    } else {
                        VStack(alignment: .trailing, spacing: 3) {
                            Button("Allow") { request(permission) }
                            Button("Open Settings") { openSettings(permission) }
                                .buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(ReferenceStyle.blue)
                        }
                    }
                }
                .padding(11)
                .background(.white, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ReferenceStyle.divider))
            }
            HStack {
                Button("Refresh", action: refresh)
                Spacer()
                Button("Continue", action: proceed)
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(!permissions.canContinue)
            }
        }
        .padding(22)
        .frame(width: 466)
        .background(ReferenceStyle.matte)
        .environment(\.colorScheme, .light)
    }
}
