import GitCore
import SwiftUI

/// Review one pull request: checks, conversation (comment, approve, request changes) and files.
///
/// Everything from the server is shown as plain text (`Text(verbatim:)`): no Markdown links that could
/// open other apps, and no images or avatars that would load from other servers.
struct PullRequestDetailView: View {
    let model: RepositoryModel
    @Bindable var detail: PullRequestDetailModel
    @State private var tab: Tab = .conversation

    enum Tab: Hashable { case conversation, files, checks }

    var body: some View {
        VStack(spacing: 0) {
            PullRequestHeader(model: model, detail: detail)
            Picker("View", selection: $tab) {
                Text("Conversation").tag(Tab.conversation)
                Text("Files").tag(Tab.files)
                Text(checksTitle).tag(Tab.checks)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            Divider()
            switch tab {
            case .conversation: ConversationTab(detail: detail)
            case .files: FilesTab(model: model, detail: detail)
            case .checks: ChecksTab(checks: detail.checks)
            }
        }
        .task { await detail.load() }
        .alert("Couldn't Send", isPresented: $detail.hasSubmitError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: detail.submitError ?? "")
        }
    }

    private var checksTitle: String {
        guard let status = detail.checks.value, !status.checks.isEmpty else { return String(localized: "Checks") }
        return String(localized: "Checks (\(status.checks.count))")
    }
}

private struct PullRequestHeader: View {
    let model: RepositoryModel
    let detail: PullRequestDetailModel

    var body: some View {
        let request = detail.request
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: request.title).font(.title3.bold()).lineLimit(2)
                Text(verbatim: "#\(request.number)").foregroundStyle(.secondary)
                Spacer()
                if let overall = detail.checks.value?.overall { CheckStateIcon(state: overall) }
            }
            HStack(spacing: 6) {
                Text(verbatim: request.author)
                Label {
                    Text(verbatim: "\(request.headBranch) → \(request.baseBranch)")
                } icon: {
                    Image(systemName: "arrow.triangle.branch")
                }
                .lineLimit(1)
                .truncationMode(.middle)
                if request.isDraft { Text("Draft") }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            HStack {
                Button("Open in Browser", systemImage: "safari") { SystemActions.openWebPage(request.webURL) }
                Button("Check Out Branch", systemImage: "arrow.down.circle") { model.checkOut(request) }
                    .disabled(!model.status.isClean || (request.isFromFork && detail.hosting?.fetchRef(forRequest: request.number) == nil))
                    .help(model.status.isClean ? "Switch to this pull request's branch" : "Commit or stash your changes first")
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await detail.load() } }
                    .labelStyle(.iconOnly)
            }
            .controlSize(.small)
        }
        .padding(12)
    }
}

// MARK: Conversation

private struct ConversationTab: View {
    @Bindable var detail: PullRequestDetailModel

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if !detail.request.body.isEmpty {
                        CommentCard(comment: PullRequestComment(id: "body", author: detail.request.author,
                                                                body: detail.request.body, date: nil))
                    }
                    switch detail.conversation {
                    case .idle, .loading:
                        ProgressView().frame(maxWidth: .infinity)
                    case .failed(let message):
                        Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    case .loaded(let comments) where comments.isEmpty && detail.request.body.isEmpty:
                        Text("No comments yet.").foregroundStyle(.secondary)
                    case .loaded(let comments):
                        ForEach(comments) { CommentCard(comment: $0) }
                    }
                }
                .padding(12)
            }
            Divider()
            ReviewComposer(detail: detail)
        }
    }
}

private struct CommentCard: View {
    let comment: PullRequestComment

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(verbatim: comment.author.isEmpty ? "—" : comment.author).bold()
                switch comment.kind {
                case .approved:
                    Label("Approved", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                case .changesRequested:
                    Label("Requested changes", systemImage: "exclamationmark.bubble.fill").foregroundStyle(.orange)
                case .reviewed:
                    Label("Reviewed", systemImage: "text.bubble")
                case .comment:
                    EmptyView()
                }
                if let path = comment.filePath {
                    Text(verbatim: comment.line.map { "\(path):\($0)" } ?? path)
                        .font(.caption.monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let date = comment.date {
                    Text(date, format: .relative(presentation: .named)).foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            if !comment.body.isEmpty {
                Text(verbatim: comment.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
}

private struct ReviewComposer: View {
    @Bindable var detail: PullRequestDetailModel

    private var hasText: Bool { !detail.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        if detail.isAuthenticated {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Leave a comment", text: $detail.draft, axis: .vertical)
                    .lineLimit(2...6)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    if detail.isSubmitting { ProgressView().controlSize(.small) }
                    Spacer()
                    if detail.hosting?.provider.supportsRequestingChanges == true {
                        Button("Request Changes") { Task { await detail.submit(.requestChanges) } }
                            .disabled(!hasText || detail.isSubmitting)
                            .help("Explain what should change, then request changes")
                    }
                    Button("Approve") { Task { await detail.submit(.approve) } }
                        .disabled(detail.isSubmitting)
                    Button("Comment") { Task { await detail.submit(.comment) } }
                        .keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(.borderedProminent)
                        .disabled(!hasText || detail.isSubmitting)
                }
            }
            .padding(12)
        } else {
            HStack {
                Text("Sign in to comment and review.").foregroundStyle(.secondary)
                Spacer()
                SettingsLink { Text("Add an Account…") }
            }
            .padding(12)
        }
    }
}

// MARK: Files

private struct FilesTab: View {
    let model: RepositoryModel
    @Bindable var detail: PullRequestDetailModel

    var body: some View {
        switch detail.files {
        case .idle:
            ContentUnavailableView {
                Label("Review the Changes", systemImage: "doc.text.magnifyingglass")
            } description: {
                Text("GitDesk fetches this pull request's commits from origin and shows what it changes, like the Files tab on the website.")
            } actions: {
                Button("Fetch and Show Files") { Task { await detail.loadFiles(in: model.repository) } }
                    .buttonStyle(.borderedProminent)
            }
        case .loading:
            ProgressView("Fetching…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't Load Files", systemImage: "exclamationmark.triangle")
            } description: {
                Text(verbatim: message)
            } actions: {
                Button("Try Again") { Task { await detail.loadFiles(in: model.repository) } }
            }
        case .loaded(let files):
            HStack(spacing: 0) {
                List(files.changes, selection: $detail.selectedFileID) { file in
                    FileChangeRow(change: file, toggle: nil)
                }
                .frame(minWidth: 200, idealWidth: 260, maxWidth: 320)
                Divider()
                Group {
                    switch detail.fileDiff {
                    case .idle: ContentUnavailableView("Select a File", systemImage: "doc.text.magnifyingglass")
                    case .loading: ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    case .failed(let message):
                        ContentUnavailableView("Couldn't Show Changes", systemImage: "exclamationmark.triangle",
                                               description: Text(verbatim: message))
                    case .loaded(let diff): DiffView(diff: diff)
                    }
                }
                .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
            }
            .task(id: detail.selectedFileID) { await detail.loadSelectedFileDiff(in: model.repository) }
        }
    }
}

// MARK: Checks

private struct ChecksTab: View {
    let checks: PullRequestDetailModel.Loadable<CIStatus>

    var body: some View {
        switch checks {
        case .idle, .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView("Couldn't Load Checks", systemImage: "exclamationmark.triangle",
                                   description: Text(verbatim: message))
        case .loaded(let status) where status.checks.isEmpty:
            ContentUnavailableView("No Checks", systemImage: "checkmark.circle",
                                   description: Text("No CI results were reported for the newest commit."))
        case .loaded(let status):
            List(status.checks) { CheckRow(check: $0) }
        }
    }
}

struct CheckRow: View {
    let check: Check

    var body: some View {
        HStack(spacing: 8) {
            CheckStateIcon(state: check.state)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: check.name).lineLimit(1)
                if let detail = check.detail {
                    Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer()
            if let url = check.url {
                Button("Details", systemImage: "arrow.up.forward.square") { SystemActions.openWebPage(url) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Open the CI run in the browser")
            }
        }
    }
}

struct CheckStateIcon: View {
    let state: CheckState

    var body: some View {
        Image(systemName: symbol)
            .foregroundStyle(color)
            .accessibilityLabel(label)
            .help(label)
    }

    private var symbol: String {
        switch state {
        case .success: "checkmark.circle.fill"
        case .failure: "xmark.circle.fill"
        case .pending: "clock.fill"
        case .neutral: "minus.circle.fill"
        }
    }

    private var color: Color {
        switch state {
        case .success: .green
        case .failure: .red
        case .pending: .orange
        case .neutral: .secondary
        }
    }

    private var label: String {
        switch state {
        case .success: String(localized: "Checks passed")
        case .failure: String(localized: "Checks failed")
        case .pending: String(localized: "Checks running")
        case .neutral: String(localized: "Checks skipped")
        }
    }
}
