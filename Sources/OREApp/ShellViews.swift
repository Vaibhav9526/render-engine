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

    var highlight: Color {
        switch self {
        case .idle, .listening: return ReferenceStyle.blue
        case .thinking: return Color(red: 1, green: 0.73, blue: 0.42)
        case .speaking: return Color(red: 0.37, green: 0.79, blue: 1)
        }
    }
}

struct NotchView: View {
    let activity: NotchActivity
    let level: Float
    var animated = false

    private let weights: [CGFloat] = [0.36, 0.68, 1, 0.76, 0.48, 0.24]

    var body: some View {
        HStack(spacing: 10) {
            if animated {
                MotionHost(motion: .mascot(activity), content: mascot).frame(width: 42, height: 32)
            } else {
                mascot
            }
            Text(activity.rawValue)
                .font(.system(size: 14, weight: .medium))
                .tracking(ReferenceStyle.tracking)
                .foregroundStyle(.white)
            Spacer(minLength: 10)
            if activity == .thinking {
                HStack(spacing: 5) {
                    ForEach(0..<3) { index in
                        Circle().fill(activity.highlight.opacity(1 - Double(index) * 0.22)).frame(width: 5, height: 5)
                    }
                }
                .accessibilityHidden(true)
            } else {
                let signal = CGFloat(level.isFinite ? min(max(level, 0), 1) : 0)
                HStack(spacing: 3) {
                    ForEach(weights.indices, id: \.self) { index in
                        Capsule().fill(index == 2 ? ReferenceStyle.paleBlue : activity.highlight)
                            .frame(width: 3, height: 4 + 18 * signal * weights[index])
                    }
                }
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 12)
        .frame(width: 215, height: 46)
        .background {
            let shape = UnevenRoundedRectangle(bottomLeadingRadius: 16, bottomTrailingRadius: 16)
            shape.fill(
                LinearGradient(colors: [Color(red: 0.09, green: 0.11, blue: 0.15), .black], startPoint: .top, endPoint: .bottom)
            )
            .overlay(shape.strokeBorder(activity.highlight.opacity(0.2)))
        }
    }

    private var mascot: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(activity.highlight.opacity(0.18))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(activity.highlight.opacity(0.25)))
            if let image = activity == .thinking ? ReferenceStyle.mascotBlink : ReferenceStyle.mascotOpen {
                Image(nsImage: image).resizable().scaledToFit().frame(width: 27, height: 22)
            }
        }
        .frame(width: 42, height: 32)
        .accessibilityHidden(true)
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
    var animated = false

    var body: some View {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        CaptionWordLayout {
            ForEach(words.indices, id: \.self) { index in
                if word == index && animated {
                    MotionHost(motion: .captionWord, content: token(words[index], highlighted: true))
                        .fixedSize()
                } else {
                    token(words[index], highlighted: word == index)
                        .fixedSize()
                }
            }
        }
        .padding(.horizontal, 17)
        .padding(.vertical, 11)
        .background(.black.opacity(0.92), in: RoundedRectangle(cornerRadius: 15))
        .accessibilityLabel(text)
    }

    private func token(_ word: String, highlighted: Bool) -> some View {
        Text(word)
            .font(.system(size: 20, weight: .medium))
            .tracking(ReferenceStyle.tracking)
            .foregroundStyle(highlighted ? ReferenceStyle.paleBlue : .white.opacity(self.word == nil ? 0.88 : 0.68))
            .padding(.horizontal, 3)
            .padding(.vertical, 2)
            .background(highlighted ? ReferenceStyle.blue.opacity(0.26) : .clear, in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct CaptionWordLayout: Layout {
    private let lineGap: CGFloat = 3
    private struct Row {
        var start: Int
        var end: Int
        var width: CGFloat
        var height: CGFloat
    }

    private func arrangement(_ sizes: [CGSize], width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row(start: 0, end: 0, width: 0, height: 0)
        for (index, size) in sizes.enumerated() {
            if index > row.start, row.width + size.width > width {
                rows.append(row)
                row = Row(start: index, end: index, width: 0, height: 0)
            }
            row.end = index + 1
            row.width += size.width
            row.height = max(row.height, size.height)
        }
        if !sizes.isEmpty { rows.append(row) }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let rows = arrangement(sizes, width: proposal.width ?? .infinity)
        return CGSize(width: rows.map(\.width).max() ?? 0,
                      height: rows.reduce(0) { $0 + $1.height } + CGFloat(max(0, rows.count - 1)) * lineGap)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var y = bounds.minY
        for row in arrangement(sizes, width: proposal.width ?? bounds.width) {
            var x = bounds.midX - row.width / 2
            for index in row.start..<row.end {
                let size = sizes[index]
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width
            }
            y += row.height + lineGap
        }
    }
}

struct OnboardingView: View {
    let permissions: PermissionState
    let request: (AppPermission) -> Void
    let openSettings: (AppPermission) -> Void
    let refresh: () -> Void
    let proceed: () -> Void
    var animated = false

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("Welcome to ORE").font(.system(size: 26, weight: .medium)).tracking(-0.78)
            Text("Set up screen and voice access to ask a question.")
                .font(.system(size: 14)).foregroundStyle(.secondary)
            ForEach(Array(AppPermission.allCases.enumerated()), id: \.element) { index, permission in
                if animated {
                    MotionHost(motion: .onboardingCard(index), content: row(permission).environment(\.colorScheme, .light))
                } else {
                    row(permission)
                }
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

    private func row(_ permission: AppPermission) -> some View {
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
        .frame(width: 422)
        .background(.white, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ReferenceStyle.divider))
    }
}
