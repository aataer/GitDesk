import GitCore
import SwiftUI

struct HunkHeaderRow: View {
    let hunk: DiffHunk
    let actions: [HunkAction]
    /// Selected lines in this hunk; actions then apply to just those lines.
    let selectedCount: Int

    var body: some View {
        HStack(spacing: 8) {
            Text(hunk.header)
                .font(.callout.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            ForEach(actions) { action in
                Button(action.title(selectedCount), systemImage: action.systemImage, role: action.role) {
                    action.perform(hunk)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(Color.accentColor.opacity(0.08))
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Change block: lines \(hunk.newStart) to \(hunk.newStart + max(hunk.newCount - 1, 0))")
    }
}
