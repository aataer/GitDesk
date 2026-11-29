import GitCore
import SwiftUI

/// Every line with the commit that last changed it. Consecutive lines from the same commit form a
/// block; the annotation is shown once per block, with an age bar (brighter = newer).
struct BlameView: View {
    let model: FileInspectorModel

    var body: some View {
        VStack(spacing: 0) {
            BlameRevisionBar(model: model)
            Divider()
            switch model.blame {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ContentUnavailableView("Couldn't Blame This File", systemImage: "exclamationmark.triangle",
                                       description: Text(message))
            case .loaded(let blame):
                BlameLines(model: model, blame: blame)
            }
        }
        .task(id: BlameRequest(revision: model.blameRevision, path: model.blamePath)) { await model.loadBlame() }
    }
}

private struct BlameRequest: Hashable {
    let revision: String?
    let path: String
}

private struct BlameRevisionBar: View {
    let model: FileInspectorModel

    var body: some View {
        HStack {
            if let revision = model.blameRevision {
                Label("Showing the file as it was at \(String(revision.prefix(8)))", systemImage: "clock.arrow.circlepath")
                Spacer()
                Button("Back to Current Version", action: model.blameWorkingCopy)
            } else {
                Label("Current version, including uncommitted changes", systemImage: "doc.text")
                Spacer()
                Text("Right-click a line to see the file before that change")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private struct BlameLines: View {
    let model: FileInspectorModel
    let blame: BlameResult

    var body: some View {
        let template = String(blame.lines.count)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(blame.lines) { line in
                    BlameLineRow(line: line, commit: blame.commits[line.sha], age: age(of: line),
                                 gutterTemplate: template, blameBefore: model.blameBefore)
                }
            }
            .textSelection(.enabled)
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    /// 0 = oldest commit in this file, 1 = newest (uncommitted lines count as newest).
    private func age(of line: BlameLine) -> Double {
        guard let commit = blame.commits[line.sha], !commit.isUncommitted,
              let range = blame.dateRange else { return 1 }
        let span = range.upperBound.timeIntervalSince(range.lowerBound)
        guard span > 0 else { return 1 }
        return commit.date.timeIntervalSince(range.lowerBound) / span
    }
}

private struct BlameLineRow: View {
    let line: BlameLine
    let commit: BlameCommit?
    let age: Double
    let gutterTemplate: String
    let blameBefore: (BlameCommit) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            BlameAnnotation(commit: commit)
                .opacity(line.startsBlock ? 1 : 0)
                .frame(width: 300, alignment: .leading) // column width, so code lines up
                .padding(.horizontal, 8)
            LineNumber(number: line.lineNumber, template: gutterTemplate)
                .foregroundStyle(.tertiary)
            Text(verbatim: line.text.isEmpty ? " " : line.text)
                .font(.body.monospaced())
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 4)
        .padding(.trailing, 12)
        // Age bar as a background, so it always matches the row's height (wrapped lines included).
        .background(alignment: .leading) {
            Rectangle()
                .fill(Color.accentColor.opacity(0.15 + 0.85 * age))
                .frame(width: 4)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .top) { Divider().opacity(line.startsBlock ? 1 : 0) }
        .contextMenu {
            if let commit {
                Button("Copy Commit ID") { SystemActions.copyToPasteboard(commit.sha) }
                    .disabled(commit.isUncommitted)
                Button("Show File Before This Change") { blameBefore(commit) }
                    .disabled(commit.previousSHA == nil)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct BlameAnnotation: View {
    let commit: BlameCommit?

    var body: some View {
        HStack(spacing: 6) {
            if let commit, commit.isUncommitted {
                Text("Not committed yet")
                    .foregroundStyle(.orange)
            } else if let commit {
                Text(verbatim: commit.shortSHA)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Text(commit.author)
                    .lineLimit(1)
                Text(commit.date, format: .relative(presentation: .named))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
        }
        .font(.caption)
        .help(commit.map { "\($0.summary)\n\($0.author) <\($0.authorEmail)>" } ?? "")
    }
}
