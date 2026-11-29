import GitCore
import SwiftUI

/// One row of the side-by-side diff: the old line on the left, the new line on the right.
struct SplitDiffRowView: View {
    let row: SplitDiffRow
    let gutterTemplate: String
    let selectedIDs: Set<Int>
    let toggleSelection: (DiffLine, Bool) -> Void
    let isSelectable: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            SplitDiffHalf(line: row.left, side: .old, gutterTemplate: gutterTemplate,
                          isSelected: row.left.map { selectedIDs.contains($0.id) } ?? false,
                          toggle: toggle(for: row.left))
            Divider()
            SplitDiffHalf(line: row.right, side: .new, gutterTemplate: gutterTemplate,
                          isSelected: row.right.map { selectedIDs.contains($0.id) } ?? false,
                          toggle: toggle(for: row.right))
        }
        .font(.body.monospaced())
    }

    private func toggle(for line: DiffLine?) -> ((Bool) -> Void)? {
        guard isSelectable, let line, line.isChange else { return nil }
        return { extend in toggleSelection(line, extend) }
    }
}

private struct SplitDiffHalf: View {
    enum Side { case old, new }

    let line: DiffLine?
    let side: Side
    let gutterTemplate: String
    let isSelected: Bool
    let toggle: ((Bool) -> Void)?

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            DiffGutter(isSelected: isSelected, toggle: toggle) {
                LineNumber(number: side == .old ? line?.oldLineNumber : line?.newLineNumber,
                           template: gutterTemplate)
            }
            Text(verbatim: line.map { DiffLineStyle.marker(for: $0.kind) } ?? " ")
                .foregroundStyle(line.map { DiffLineStyle.tint(for: $0.kind) } ?? .secondary)
                .padding(.horizontal, 4)
                .accessibilityHidden(true)
            Text(line.map { DiffLineStyle.text(for: $0, contrast: contrast) } ?? AttributedString(" "))
                .italic(line?.kind == .noNewlineMarker)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(line.map(DiffLineStyle.accessibilityText(for:)) ?? "")
        }
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DiffLineStyle.background(for: line?.kind, contrast: contrast))
        .overlay(alignment: .leading) { SelectionBar(isSelected: isSelected) }
        .accessibilityHidden(line == nil)
    }
}
