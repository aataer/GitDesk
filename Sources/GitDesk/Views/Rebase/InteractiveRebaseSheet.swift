import GitCore
import SwiftUI

/// "Edit History": reorder, reword, squash, fix up or drop commits (an interactive rebase without the
/// text editor). Oldest commit at the top, like git's own todo list.
struct InteractiveRebaseSheet: View {
    let model: RepositoryModel
    let plan: InteractiveRebasePlan

    @Environment(\.dismiss) private var dismiss
    @State private var steps: [RebaseStep] = []
    @State private var selection: RebaseStep.ID?

    /// With merges, git keeps the shape of the history: no reordering, fewer choices per commit.
    private var preservesMerges: Bool { RebasePlanRules.hasMerges(plan.steps) }

    private var problem: String? {
        do { try RebasePlanRules.validate(steps) } catch { return error.localizedDescription }
        if steps.contains(where: { $0.action == .reword && $0.message.trimmingCharacters(in: .whitespaces).isEmpty }) {
            return String(localized: "A reworded commit needs a message.")
        }
        return nil
    }

    private var hasChanges: Bool {
        steps.map(\.id) != plan.steps.map(\.id)
            || steps.contains { $0.action != .pick }
    }

    private var rewritesPushedCommits: Bool {
        guard let firstChange = steps.indices.first(where: { steps[$0].action != .pick || steps[$0].id != plan.steps[$0].id })
        else { return false }
        return steps[firstChange...].contains { plan.isPushed($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Edit History of “\(plan.branchName)”").font(.title2.bold())
                Text(preservesMerges
                     ? "Oldest commit at the top. These commits include merges, which are kept: choose what happens to each commit; the order stays."
                     : "Oldest commit at the top. Drag to reorder, and choose what happens to each commit.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            List(selection: $selection) {
                ForEach($steps) { $step in
                    RebaseStepRow(step: $step, isPushed: plan.isPushed(step),
                                  actions: RebasePlanRules.allowedActions(for: step, in: steps),
                                  combineTarget: preservesMerges ? RebasePlanRules.combineTarget(of: step, in: steps) : nil,
                                  isReorderable: !preservesMerges)
                        .tag(step.id)
                        .contextMenu {
                            if !preservesMerges {
                                Button("Move Up") { move(step.id, by: -1) }
                                    .disabled(steps.first?.id == step.id)
                                Button("Move Down") { move(step.id, by: 1) }
                                    .disabled(steps.last?.id == step.id)
                            }
                        }
                }
                .onMove(perform: preservesMerges ? nil : { steps.move(fromOffsets: $0, toOffset: $1) })
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .frame(minHeight: 240)

            RebaseFooterMessages(problem: problem, rewritesPushedCommits: rewritesPushedCommits)

            HStack {
                Button("Reset") { steps = plan.steps }
                    .disabled(!hasChanges)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Rewrite History") { model.runInteractiveRebase(steps) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(problem != nil || !hasChanges)
            }
        }
        .padding(20)
        .frame(minWidth: 640, idealWidth: 720, minHeight: 460, idealHeight: 560)
        .onAppear { if steps.isEmpty { steps = plan.steps } }
        #if DEBUG
        .background(DebugSnapshotAnchor(isEnabled: DebugSnapshot.showsRebase))
        #endif
    }

    /// Keyboard / VoiceOver alternative to dragging.
    private func move(_ id: RebaseStep.ID, by offset: Int) {
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard steps.indices.contains(target) else { return }
        steps.swapAt(index, target)
    }
}

private struct RebaseStepRow: View {
    @Binding var step: RebaseStep
    let isPushed: Bool
    let actions: [RebaseAction]
    /// With merges, the commit a squash/fixup joins (its parent, not necessarily the row above).
    let combineTarget: RebaseStep?
    let isReorderable: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: step.commit.isMerge ? "arrow.triangle.merge" : "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .opacity(isReorderable || step.commit.isMerge ? 1 : 0)
                .accessibilityHidden(true)
            Picker("Action", selection: $step.action) {
                ForEach(actions.contains(step.action) ? actions : actions + [step.action], id: \.self) { action in
                    Text(action.title).tag(action)
                }
            }
            .labelsHidden()
            .fixedSize()
            .help(step.action.explanation)

            VStack(alignment: .leading, spacing: 2) {
                if step.action == .reword {
                    TextField("Commit message", text: $step.message, axis: .vertical)
                        .lineLimit(1...4)
                        .textFieldStyle(.roundedBorder)
                } else {
                    Text(step.commit.subject)
                        .strikethrough(step.action == .drop)
                        .foregroundStyle(step.action == .drop ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text(verbatim: step.commit.shortSHA).font(.caption.monospaced())
                    Text(step.commit.authorName)
                    if step.action.combinesWithPrevious {
                        if let combineTarget {
                            Label("Joins \(combineTarget.commit.shortSHA)", systemImage: "arrow.turn.left.up")
                        } else {
                            Label("Joins the commit above", systemImage: "arrow.turn.left.up")
                        }
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if isPushed {
                Label("Pushed", systemImage: "icloud")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("This commit is already on the remote")
            }
        }
        .padding(.vertical, 2)
        .padding(.leading, step.action.combinesWithPrevious ? 20 : 0)
        .accessibilityElement(children: .contain)
    }
}

private struct RebaseFooterMessages: View {
    let problem: String?
    let rewritesPushedCommits: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let problem {
                Label(problem, systemImage: "xmark.circle.fill")
                    .foregroundStyle(.red)
            }
            if rewritesPushedCommits {
                Label("Some of these commits are already pushed. After rewriting, you'll need to force-push, and others who pulled them will have to reset.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            Label("You can undo this with ⌘Z right afterwards.", systemImage: "arrow.uturn.backward")
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }
}

extension RebaseAction {
    var title: String {
        switch self {
        case .pick: String(localized: "Keep")
        case .reword: String(localized: "Edit Message")
        case .squash: String(localized: "Squash")
        case .fixup: String(localized: "Fixup")
        case .drop: String(localized: "Drop")
        }
    }

    var explanation: String {
        switch self {
        case .pick: String(localized: "Keep the commit as it is")
        case .reword: String(localized: "Keep the changes, change the message")
        case .squash: String(localized: "Combine with the commit above, keeping both messages")
        case .fixup: String(localized: "Combine with the commit above, keeping only its message")
        case .drop: String(localized: "Remove the commit and its changes")
        }
    }
}
