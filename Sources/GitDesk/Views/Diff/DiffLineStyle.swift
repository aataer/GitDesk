import GitCore
import SwiftUI

/// Colors, markers and highlighted text shared by the unified and side-by-side rows.
enum DiffLineStyle {
    static func marker(for kind: DiffLine.Kind) -> String {
        switch kind {
        case .addition: "+"
        case .deletion: "−"
        case .context, .noNewlineMarker: " "
        }
    }

    static func tint(for kind: DiffLine.Kind) -> Color {
        switch kind {
        case .addition: .green
        case .deletion: .red
        case .context, .noNewlineMarker: .secondary
        }
    }

    static func background(for kind: DiffLine.Kind?, contrast: ColorSchemeContrast) -> Color {
        let strength = contrast == .increased ? 0.28 : 0.14
        return switch kind {
        case .addition: Color.green.opacity(strength)
        case .deletion: Color.red.opacity(strength)
        case .context, .noNewlineMarker: Color.clear
        case nil: Color.secondary.opacity(0.06) // empty side of a split row
        }
    }

    /// The line's text with the words that changed (vs. its paired line) highlighted.
    static func text(for line: DiffLine, contrast: ColorSchemeContrast) -> AttributedString {
        var text = AttributedString(line.text.isEmpty ? " " : line.text)
        guard !line.changedRanges.isEmpty else { return text }
        let highlight = tint(for: line.kind).opacity(contrast == .increased ? 0.55 : 0.35)
        let length = line.text.count
        for range in line.changedRanges where range.upperBound <= length {
            let lower = text.index(text.startIndex, offsetByCharacters: range.lowerBound)
            let upper = text.index(lower, offsetByCharacters: range.count)
            text[lower..<upper].backgroundColor = highlight
        }
        return text
    }

    static func accessibilityText(for line: DiffLine) -> String {
        switch line.kind {
        case .addition: String(localized: "Added line \(line.newLineNumber ?? 0): \(line.text)")
        case .deletion: String(localized: "Removed line \(line.oldLineNumber ?? 0): \(line.text)")
        case .context: String(localized: "Line \(line.newLineNumber ?? 0): \(line.text)")
        case .noNewlineMarker: String(localized: "No newline at end of file")
        }
    }
}

/// Right-aligned line number whose width comes from `template` (the widest number), not a magic number.
struct LineNumber: View {
    let number: Int?
    let template: String

    var body: some View {
        Text(verbatim: template)
            .hidden()
            .overlay(alignment: .trailing) {
                Text(verbatim: number.map { String($0) } ?? "")
            }
            .padding(.horizontal, 6)
    }
}

/// The line-number gutter. For selectable lines it's a button: click selects, Shift-click extends.
struct DiffGutter<Numbers: View>: View {
    let isSelected: Bool
    let toggle: ((Bool) -> Void)?
    @ViewBuilder let numbers: Numbers

    var body: some View {
        Button {
            toggle?(NSEvent.modifierFlags.contains(.shift))
        } label: {
            numbers
                .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                .fontWeight(isSelected ? .bold : nil)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(toggle == nil)
        .help(toggle == nil ? "" : String(localized: "Select this line (Shift-click selects a range)"))
        .accessibilityLabel(isSelected ? "Deselect line" : "Select line")
        .accessibilityHidden(toggle == nil)
    }
}

/// Accent bar on the leading edge of selected lines.
struct SelectionBar: View {
    let isSelected: Bool

    var body: some View {
        Rectangle()
            .fill(.tint)
            .frame(width: 3)
            .opacity(isSelected ? 1 : 0)
            .accessibilityHidden(true)
    }
}
