import GitCore
import SwiftUI

/// Opens a pull / merge request for the current branch. Without a token, hands off to the browser.
struct NewPullRequestSheet: View {
    let model: RepositoryModel
    let pullRequests: PullRequestsModel

    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var bodyText = ""
    @State private var baseBranch = ""
    @State private var isDraft = false
    @State private var isCreating = false
    @State private var errorMessage: String?

    private var headBranch: String { model.publishedBranchName ?? model.currentBranchName }
    private var isPublished: Bool { model.publishedBranchName != nil }
    private var bases: [String] {
        let remote = model.remoteBranches.filter { $0.remoteName == "origin" }.map(\.nameWithoutRemote)
        return Array(Set(remote + [pullRequests.defaultBranch].compactMap { $0 })).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(pullRequests.hosting.provider.newRequestTitle)
                .font(.title2.bold())
            Text("From “\(headBranch)” into the branch you choose on \(pullRequests.hosting.fullName).")
                .foregroundStyle(.secondary)

            Form {
                TextField("Title", text: $title)
                TextField("Description", text: $bodyText, axis: .vertical)
                    .lineLimit(4...10)
                Picker("Merge into", selection: $baseBranch) {
                    ForEach(bases, id: \.self) { Text($0).tag($0) }
                }
                Toggle("Create as draft", isOn: $isDraft)
            }
            .formStyle(.grouped)

            NewRequestStatus(isPublished: isPublished, isAuthenticated: pullRequests.isAuthenticated,
                             errorMessage: errorMessage, publish: model.push)

            HStack {
                Button("Open in Browser Instead") {
                    SystemActions.openWebPage(pullRequests.hosting.newRequestURL(branch: headBranch,
                                                                              base: baseBranch.isEmpty ? nil : baseBranch))
                    dismiss()
                }
                .disabled(!isPublished)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isPublished || !pullRequests.isAuthenticated || isCreating
                              || title.trimmingCharacters(in: .whitespaces).isEmpty || baseBranch.isEmpty)
            }
        }
        .padding(20)
        .frame(minWidth: 520, idealWidth: 580)
        .task {
            _ = await pullRequests.makeClient() // learn whether a token exists
            if title.isEmpty { title = model.history.rows.first?.commit.subject ?? headBranch }
            if baseBranch.isEmpty {
                baseBranch = pullRequests.defaultBranch ?? (bases.contains("main") ? "main" : bases.first ?? "")
            }
        }
    }

    private func create() {
        isCreating = true
        errorMessage = nil
        let request = NewPullRequest(title: title, body: bodyText, headBranch: headBranch,
                                     baseBranch: baseBranch, isDraft: isDraft)
        Task(name: "Create pull request") {
            defer { isCreating = false }
            do {
                let created = try await pullRequests.create(request)
                SystemActions.openWebPage(created.webURL)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct NewRequestStatus: View {
    let isPublished: Bool
    let isAuthenticated: Bool
    let errorMessage: String?
    let publish: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !isPublished {
                HStack {
                    Label("This branch isn't on the remote yet.", systemImage: "icloud.slash")
                    Button("Publish Branch", action: publish)
                }
                .foregroundStyle(.orange)
            } else if !isAuthenticated {
                HStack {
                    Label("Not signed in. Add a token, or open the page in your browser.", systemImage: "person.crop.circle.badge.questionmark")
                    SettingsLink { Text("Settings…") }
                }
                .foregroundStyle(.secondary)
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "xmark.circle.fill")
                    .foregroundStyle(.red)
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }
}
