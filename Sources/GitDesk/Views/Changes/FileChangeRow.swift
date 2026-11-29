import GitCore
import SwiftUI

/// One changed file. `toggle` stages/unstages it; `nil` hides the button (conflicts, commit details).
struct FileChangeRow: View {
    let change: FileChange
    let toggle: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            ChangeKindBadge(kind: change.kind)
            // The file name keeps its width; the folder path truncates first.
            HStack(spacing: 6) {
                Text(change.fileName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                Text(change.directory)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .foregroundStyle(.secondary)
            }
            .help(change.originalPath.map { "\($0) → \(change.path)" } ?? change.path)
            Spacer(minLength: 4)
            if let toggle {
                StageToggleButton(isStaged: change.area == .staged, action: toggle)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(change.path), \(change.kind.displayName)")
    }
}

private struct StageToggleButton: View {
    let isStaged: Bool
    let action: () -> Void

    var body: some View {
        Button(isStaged ? "Unstage" : "Stage",
               systemImage: isStaged ? "minus.circle" : "plus.circle",
               action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help(isStaged ? "Unstage (Space)" : "Stage (Space)")
    }
}

/// Status letter in a colored capsule. The letter carries the meaning; color only reinforces it.
struct ChangeKindBadge: View {
    let kind: ChangeKind

    var body: some View {
        Text(verbatim: kind.badge)
            .font(.caption.monospaced().bold())
            .foregroundStyle(color)
            .frame(minWidth: 18)
            .padding(.vertical, 1)
            .background(color.opacity(0.15), in: .rect(cornerRadius: 4))
            .help(kind.displayName)
            .accessibilityLabel(kind.displayName)
    }

    private var color: Color {
        switch kind {
        case .added, .untracked: .green
        case .modified, .typeChanged: .orange
        case .deleted: .red
        case .renamed, .copied: .blue
        case .conflicted: .purple
        }
    }
}
