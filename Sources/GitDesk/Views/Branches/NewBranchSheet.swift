import SwiftUI

struct NewBranchSheet: View {
    let model: RepositoryModel
    let request: NewBranchRequest

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var switchToBranch = true
    @State private var validation: Validation = .empty
    @State private var isCreating = false

    private enum Validation { case empty, checking, valid, invalid }

    /// Spaces are the most common mistake; quietly turn them into dashes.
    private var sanitizedName: String {
        name.trimmingCharacters(in: .whitespaces).replacing(" ", with: "-")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Branch").font(.title2.bold())

            Form {
                TextField("Name", text: $name, prompt: Text(verbatim: "feature/login-screen"))
                LabeledContent("Starts from") {
                    Text(verbatim: request.startPointTitle)
                        .font(.body.monospaced())
                }
                Toggle("Switch to the new branch", isOn: $switchToBranch)
            }
            .formStyle(.grouped)

            NameFeedback(validation: validation, original: name, sanitized: sanitizedName)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create Branch", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(validation != .valid || isCreating)
            }
        }
        .padding(20)
        .frame(minWidth: 420, idealWidth: 460)
        .task(id: sanitizedName) { await validate() }
    }

    private func validate() async {
        let candidate = sanitizedName
        guard !candidate.isEmpty else {
            validation = .empty
            return
        }
        validation = .checking
        do { try await Task.sleep(for: .milliseconds(200)) } catch { return } // debounce typing
        validation = await model.isValidBranchName(candidate) ? .valid : .invalid
    }

    private func create() {
        isCreating = true
        let branchName = sanitizedName
        let startPoint = request.startPoint
        let shouldSwitch = switchToBranch
        Task(name: "Create branch") {
            let created = await model.createBranch(named: branchName, from: startPoint, switchToIt: shouldSwitch)
            isCreating = false
            if created { dismiss() }
        }
    }

    private struct NameFeedback: View {
        let validation: Validation
        let original: String
        let sanitized: String

        var body: some View {
            switch validation {
            case .invalid:
                Label("Branch names can't contain things like “..”, “~”, “^”, “:” or end with “/”.",
                      systemImage: "xmark.circle.fill")
                    .foregroundStyle(.red)
                    .font(.callout)
            case .valid where sanitized != original.trimmingCharacters(in: .whitespaces):
                Label("Will be created as “\(sanitized)”.", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
                    .font(.callout)
            case .empty, .checking, .valid:
                EmptyView()
            }
        }
    }
}
