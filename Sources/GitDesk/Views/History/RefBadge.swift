import GitCore
import SwiftUI

/// Branch / tag label next to a commit. Icon + text, so it doesn't rely on color.
struct RefBadge: View {
    let ref: RefLabel

    var body: some View {
        Label(ref.name, systemImage: systemImage)
            .labelStyle(.titleAndIcon)
            .font(.caption.weight(ref.isCurrent ? .bold : .medium))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: .capsule)
            .overlay { Capsule().strokeBorder(color.opacity(ref.isCurrent ? 0.6 : 0)) }
            .accessibilityLabel(accessibilityText)
    }

    private var systemImage: String {
        switch ref.kind {
        case .head: "location.fill"
        case .localBranch: ref.isCurrent ? "checkmark.circle.fill" : "arrow.triangle.branch"
        case .remoteBranch: "cloud"
        case .tag: "tag"
        }
    }

    private var color: Color {
        switch ref.kind {
        case .head: .purple
        case .localBranch: .accentColor
        case .remoteBranch: .teal
        case .tag: .orange
        }
    }

    private var accessibilityText: String {
        switch ref.kind {
        case .head: String(localized: "Detached HEAD")
        case .localBranch: ref.isCurrent ? String(localized: "Current branch \(ref.name)") : String(localized: "Branch \(ref.name)")
        case .remoteBranch: String(localized: "Remote branch \(ref.name)")
        case .tag: String(localized: "Tag \(ref.name)")
        }
    }
}
