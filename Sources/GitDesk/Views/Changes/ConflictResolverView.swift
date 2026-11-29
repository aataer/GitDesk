import GitCore
import SwiftUI

/// Resolves one conflicted file: pick a side (or both) for every conflict block, then save.
struct ConflictResolverView: View {
    let model: RepositoryModel
    let document: ConflictDocument?
    let change: FileChange

    var body: some View {
        VStack(spacing: 0) {
            ConflictHeader(model: model, change: change, document: document)
            Divider()
            if let document, !document.conflicts.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ConflictSideExplanation(operation: model.status.operation)
                        ForEach(document.conflicts) { block in
                            ConflictBlockCard(block: block, choice: model.conflictChoices[block.id]) {
                                model.choose($0, for: block)
                            }
                        }
                    }
                    .padding(12)
                }
                Divider()
                ConflictFooter(model: model, document: document)
            } else if document != nil {
                ContentUnavailableView {
                    Label("No Conflict Markers Left", systemImage: "checkmark.circle")
                } description: {
                    Text("It looks like this file was fixed in an editor. Mark it as resolved to continue.")
                } actions: {
                    Button("Mark as Resolved") { model.markResolved([change]) }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                ContentUnavailableView {
                    Label("Choose a Version", systemImage: "doc.questionmark")
                } description: {
                    Text("This file can't be merged line by line (it's binary, or one side deleted it). Keep one side's version.")
                }
            }
        }
    }
}

private struct ConflictHeader: View {
    let model: RepositoryModel
    let change: FileChange
    let document: ConflictDocument?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(change.path)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let count = document?.conflicts.count, count > 0 {
                    Text("^[\(count) conflict](inflect: true) in this file")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Menu("Use Whole File") {
                Button("Keep Ours for the Whole File") { model.resolveWholeFile(change, takingOurs: true) }
                Button("Keep Theirs for the Whole File") { model.resolveWholeFile(change, takingOurs: false) }
            }
            .fixedSize()
            .help("Resolve every conflict in this file by keeping one side")
            Button("Open in Editor", systemImage: "square.and.pencil") {
                SystemActions.openWithDefaultApp(model.fileURL(for: change))
            }
            .help("Fix the file by hand, then come back and mark it resolved")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// "Ours" and "theirs" mean different things in a merge and in a rebase; say it in plain words.
private struct ConflictSideExplanation: View {
    let operation: InProgressOperation?

    var body: some View {
        Label(text, systemImage: "info.circle")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var text: String {
        switch operation?.kind {
        case .rebase:
            String(localized: "Rebasing: “ours” is the branch you are rebasing onto; “theirs” is your commit being replayed.")
        case .cherryPick, .revert:
            String(localized: "“Ours” is your current branch; “theirs” is the change being applied.")
        default:
            String(localized: "“Ours” is your current branch; “theirs” is the branch being merged in.")
        }
    }
}

private struct ConflictBlockCard: View {
    let block: ConflictBlock
    let choice: ConflictResolution?
    let choose: (ConflictResolution) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Conflict \(block.id + 1)")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 8) {
                ConflictSide(title: String(localized: "Ours"), label: block.oursLabel, text: block.ours,
                             tint: .blue, isChosen: choice == .ours || choice == .oursThenTheirs || choice == .theirsThenOurs)
                ConflictSide(title: String(localized: "Theirs"), label: block.theirsLabel, text: block.theirs,
                             tint: .purple, isChosen: choice == .theirs || choice == .oursThenTheirs || choice == .theirsThenOurs)
            }
            HStack {
                Spacer()
                Text("Keep:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ResolutionButton(title: String(localized: "Ours"), resolution: .ours, choice: choice, choose: choose)
                ResolutionButton(title: String(localized: "Theirs"), resolution: .theirs, choice: choice, choose: choose)
                ResolutionButton(title: String(localized: "Ours + Theirs"), resolution: .oursThenTheirs, choice: choice, choose: choose)
                ResolutionButton(title: String(localized: "Theirs + Ours"), resolution: .theirsThenOurs,
                                 choice: choice, choose: choose)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(choice == nil ? Color.orange.opacity(0.6) : Color.green.opacity(0.6))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(choice == nil ? "Conflict \(block.id + 1), unresolved" : "Conflict \(block.id + 1), resolved")
    }
}

private struct ResolutionButton: View {
    let title: String
    let resolution: ConflictResolution
    let choice: ConflictResolution?
    let choose: (ConflictResolution) -> Void

    var body: some View {
        Button { choose(resolution) } label: {
            Label(title, systemImage: choice == resolution ? "checkmark.circle.fill" : "circle")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityAddTraits(choice == resolution ? .isSelected : [])
    }
}

private struct ConflictSide: View {
    let title: String
    let label: String
    let text: String
    let tint: Color
    let isChosen: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isChosen ? AnyShapeStyle(tint) : AnyShapeStyle(.tertiary))
                    .accessibilityHidden(true)
                Text(title).font(.caption.bold())
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text(verbatim: text.isEmpty ? String(localized: "(empty)") : text)
                .font(.body.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
                .background(tint.opacity(isChosen ? 0.16 : 0.06), in: .rect(cornerRadius: 6))
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

private struct ConflictFooter: View {
    let model: RepositoryModel
    let document: ConflictDocument

    var body: some View {
        let remaining = document.conflicts.count - model.conflictChoices.count
        HStack {
            if remaining > 0 {
                Label("^[\(remaining) conflict](inflect: true) left to choose", systemImage: "circle.dashed")
                    .foregroundStyle(.secondary)
            } else {
                Label("All conflicts have a choice", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
            Spacer()
            Button("Save and Mark Resolved", action: model.saveConflictResolution)
                .buttonStyle(.borderedProminent)
                .disabled(remaining > 0)
                .keyboardShortcut("s")
        }
        .font(.callout)
        .padding(12)
    }
}
