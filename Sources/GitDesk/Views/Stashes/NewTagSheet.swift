import SwiftUI

struct NewTagSheet: View {
    let model: RepositoryModel
    let request: NewTagRequest

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var message = ""
    @State private var pushAfterCreating = false
    @State private var isValid = false
    @State private var isCreating = false

    private var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Tag").font(.title2.bold())

            Form {
                TextField("Name", text: $name, prompt: Text(verbatim: "v1.2.0"))
                LabeledContent("Commit") {
                    Text(verbatim: request.commitTitle)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                TextField("Message", text: $message, prompt: Text("Optional — adds release notes (annotated tag)"),
                          axis: .vertical)
                    .lineLimit(2...5)
                if let remote = model.defaultRemote {
                    Toggle("Push to “\(remote)” after creating", isOn: $pushAfterCreating)
                }
            }
            .formStyle(.grouped)

            if !trimmedName.isEmpty && !isValid {
                Label("Tag names can't contain spaces or characters like “..”, “~”, “^” or “:”.",
                      systemImage: "xmark.circle.fill")
                    .foregroundStyle(.red)
                    .font(.callout)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create Tag", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid || isCreating)
            }
        }
        .padding(20)
        .frame(minWidth: 440, idealWidth: 480)
        .task(id: trimmedName) {
            guard !trimmedName.isEmpty else {
                isValid = false
                return
            }
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return } // debounce typing
            isValid = await model.isValidTagName(trimmedName)
        }
    }

    private func create() {
        isCreating = true
        let tagName = trimmedName
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let remote = pushAfterCreating ? model.defaultRemote : nil
        Task(name: "Create tag") {
            let created = await model.createTag(named: tagName, at: request.commitSHA,
                                                message: text.isEmpty ? nil : text, pushTo: remote)
            isCreating = false
            if created { dismiss() }
        }
    }
}
