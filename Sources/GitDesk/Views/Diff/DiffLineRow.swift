import GitCore
import SwiftUI

/// One line of the unified diff.
struct DiffLineRow: View {
    let line: DiffLine
    /// The widest line number in this diff; gutters size themselves to it.
    let gutterTemplate: String
    let isSelected: Bool
    /// `nil` when the line can't be selected (context lines, read-only diffs).
    let toggleSelection: ((Bool) -> Void)?

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            DiffGutter(isSelected: isSelected, toggle: toggleSelection) {
                HStack(spacing: 0) {
                    LineNumber(number: line.oldLineNumber, template: gutterTemplate)
                    LineNumber(number: line.newLineNumber, template: gutterTemplate)
                }
            }
            Text(verbatim: DiffLineStyle.marker(for: line.kind))
                .foregroundStyle(DiffLineStyle.tint(for: line.kind))
                .padding(.horizontal, 6)
                .accessibilityHidden(true)
            Text(DiffLineStyle.text(for: line, contrast: contrast))
                .italic(line.kind == .noNewlineMarker)
                .foregroundStyle(line.kind == .noNewlineMarker ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(DiffLineStyle.accessibilityText(for: line))
        }
        .font(.body.monospaced())
        .padding(.trailing, 12)
        .background(DiffLineStyle.background(for: line.kind, contrast: contrast))
        .overlay(alignment: .leading) { SelectionBar(isSelected: isSelected) }
        .accessibilityElement(children: .contain)
    }
}
