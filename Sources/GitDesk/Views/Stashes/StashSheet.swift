import SwiftUI

/// Puts the current changes aside (git stash push).
struct StashSheet: View {
    let model: RepositoryModel

    @Environment(\.dismiss) private var dismiss
    @State private var message = ""
    @State private var includeUntracked = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Stash Changes").font(.title2.bold())
            Text("Your changes are put aside and the working tree becomes clean. Bring them back any time from Stashes in the sidebar.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Form {
                TextField("Description", text: $message, prompt: Text("What were you working on?"))
                Toggle("Include new (untracked) files", isOn: $includeUntracked)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Stash") {
                    model.stashChanges(message: message, includeUntracked: includeUntracked)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 420, idealWidth: 460)
    }
}
