import GitCore
import SwiftUI

/// A button shown on every hunk header (Stage, Discard…). Its title can mention selected lines.
struct HunkAction: Identifiable {
    let id: String
    let systemImage: String
    var role: ButtonRole?
    /// Title for the number of selected lines in that hunk (0 = the whole hunk).
    let title: (Int) -> String
    let perform: (DiffHunk) -> Void
}

/// Lets the user pick individual `+`/`-` lines by clicking their line numbers.
struct DiffLineSelection {
    let selectedIDs: Set<Int>
    let toggle: (DiffLine, DiffHunk, _ extendingRange: Bool) -> Void
}

enum DiffLayout: String, CaseIterable, Identifiable {
    case unified, split
    var id: Self { self }
}

/// Diff of one file, unified or side by side. Lazy, so large diffs only build the rows on screen.
struct DiffView: View {
    let diff: FileDiff
    var hunkActions: [HunkAction] = []
    var lineSelection: DiffLineSelection?

    var body: some View {
        if diff.isBinary {
            ContentUnavailableView("Binary File", systemImage: "doc.zipper",
                                   description: Text("This file isn't text, so there is nothing to compare line by line."))
        } else if diff.isEmpty, diff.isNewFile {
            ContentUnavailableView("Empty File", systemImage: "doc",
                                   description: Text("This new file has no content yet."))
        } else if diff.isEmpty, diff.isDeletedFile {
            ContentUnavailableView("Empty File", systemImage: "doc",
                                   description: Text("The deleted file had no content."))
        } else if diff.isEmpty {
            ContentUnavailableView("No Text Changes", systemImage: "equal.circle",
                                   description: Text("Only file metadata (like permissions) changed."))
        } else {
            DiffLines(diff: diff, hunkActions: hunkActions, lineSelection: lineSelection)
        }
    }
}

private struct DiffLines: View {
    let diff: FileDiff
    let hunkActions: [HunkAction]
    let lineSelection: DiffLineSelection?

    /// A per-user preference, not window state.
    @AppStorage("diffLayout") private var layout: DiffLayout = .unified

    var body: some View {
        // Widest possible line number, used to size the gutters from the content itself.
        let gutterTemplate = String(diff.hunks.reduce(0) {
            max($0, $1.oldStart + $1.oldCount, $1.newStart + $1.newCount)
        })

        VStack(spacing: 0) {
            DiffFileHeader(diff: diff, layout: $layout, isSelectable: lineSelection != nil)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(diff.hunks) { hunk in
                        HunkHeaderRow(hunk: hunk, actions: hunkActions,
                                      selectedCount: selectedCount(in: hunk))
                        DiffHunkBody(hunk: hunk, layout: layout, gutterTemplate: gutterTemplate,
                                     lineSelection: lineSelection)
                    }
                }
                .textSelection(.enabled)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func selectedCount(in hunk: DiffHunk) -> Int {
        guard let selected = lineSelection?.selectedIDs, !selected.isEmpty else { return 0 }
        return hunk.lines.count { selected.contains($0.id) }
    }
}

/// The rows of one hunk in the chosen layout. Each `ForEach` produces one constant row type.
private struct DiffHunkBody: View {
    let hunk: DiffHunk
    let layout: DiffLayout
    let gutterTemplate: String
    let lineSelection: DiffLineSelection?

    var body: some View {
        switch layout {
        case .unified:
            ForEach(hunk.lines) { line in
                DiffLineRow(line: line, gutterTemplate: gutterTemplate,
                            isSelected: lineSelection?.selectedIDs.contains(line.id) == true,
                            toggleSelection: toggle(for: line))
            }
        case .split:
            ForEach(hunk.splitRows) { row in
                SplitDiffRowView(row: row, gutterTemplate: gutterTemplate,
                                 selectedIDs: lineSelection?.selectedIDs ?? [],
                                 toggleSelection: { line, extend in lineSelection?.toggle(line, hunk, extend) },
                                 isSelectable: lineSelection != nil)
            }
        }
    }

    private func toggle(for line: DiffLine) -> ((Bool) -> Void)? {
        guard let lineSelection, line.isChange else { return nil }
        return { extend in lineSelection.toggle(line, hunk, extend) }
    }
}

private struct DiffFileHeader: View {
    let diff: FileDiff
    @Binding var layout: DiffLayout
    let isSelectable: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(diff.oldPath.map { "\($0) → \(diff.path)" } ?? diff.path)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(verbatim: "+\(diff.additions)")
                .foregroundStyle(.green)
                .accessibilityLabel("\(diff.additions) lines added")
            Text(verbatim: "−\(diff.deletions)")
                .foregroundStyle(.red)
                .accessibilityLabel("\(diff.deletions) lines removed")
            Spacer()
            if isSelectable {
                Text("Click line numbers to pick lines")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Picker("Layout", selection: $layout) {
                Label("Unified", systemImage: "rectangle").tag(DiffLayout.unified)
                Label("Side by Side", systemImage: "rectangle.split.2x1").tag(DiffLayout.split)
            }
            .pickerStyle(.segmented)
            .labelStyle(.iconOnly)
            .labelsHidden()
            .fixedSize()
            .help("Unified or side-by-side diff")
        }
        .font(.callout.monospacedDigit())
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}
