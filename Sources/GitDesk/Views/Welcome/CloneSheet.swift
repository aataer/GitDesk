import GitCore
import SwiftUI

struct CloneSheet: View {
    let onCloned: (URL) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var remoteURL = ""
    @State private var parentFolder = CloneSheet.defaultParentFolder
    @State private var folderName = ""
    @State private var isFolderNameEdited = false
    @State private var cloneTask: Task<Void, Never>?
    @State private var errorMessage: String?
    @State private var progress: GitProgress?

    private var isCloning: Bool { cloneTask != nil }

    private var destination: URL { parentFolder.appending(path: folderName, directoryHint: .isDirectory) }

    private var canClone: Bool {
        !isCloning
            && !remoteURL.trimmingCharacters(in: .whitespaces).isEmpty
            && !folderName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Clone a Repository").font(.title2.bold())

            Form {
                TextField("Repository URL", text: $remoteURL, prompt: Text(verbatim: "https://github.com/owner/repo.git"))
                    .onChange(of: remoteURL) { suggestFolderName() }
                LabeledContent("Save in") {
                    HStack {
                        Text(parentFolder.path(percentEncoded: false))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Choose…", action: chooseParentFolder)
                    }
                }
                TextField("Folder name", text: $folderName)
                    .onChange(of: folderName) { _, newValue in
                        isFolderNameEdited = !newValue.isEmpty && newValue != Self.folderName(for: remoteURL)
                    }
            }
            .formStyle(.grouped)
            .disabled(isCloning)

            CloneStatus(isCloning: isCloning, progress: progress, errorMessage: errorMessage)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Clone", action: clone)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canClone)
            }
        }
        .padding(20)
        .frame(minWidth: 480, idealWidth: 540)
    }

    private func suggestFolderName() {
        guard !isFolderNameEdited else { return }
        folderName = Self.folderName(for: remoteURL)
    }

    private func chooseParentFolder() {
        if let url = SystemActions.chooseFolder(
            message: String(localized: "Choose where to save the repository."),
            prompt: String(localized: "Choose"), canCreateDirectories: true) {
            parentFolder = url
        }
    }

    private func clone() {
        errorMessage = nil
        let remote = remoteURL.trimmingCharacters(in: .whitespaces)
        let target = destination
        progress = nil
        cloneTask = Task(name: "git clone") {
            defer { cloneTask = nil }
            let (updates, continuation) = AsyncStream.makeStream(of: GitProgress.self,
                                                                 bufferingPolicy: .bufferingNewest(1))
            async let showProgress: Void = show(updates)
            defer { continuation.finish() }
            do {
                let repository = try await Repository.clone(from: remote, to: target,
                                                            progress: { continuation.yield($0) })
                continuation.finish()
                await showProgress
                dismiss()
                onCloned(repository.rootURL)
            } catch is CancellationError {
            } catch let error as GitError {
                errorMessage = UserFacingError(error, context: .other).alertMessage
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func show(_ updates: AsyncStream<GitProgress>) async {
        for await update in updates { progress = update }
    }

    private func cancel() {
        if let cloneTask {
            cloneTask.cancel()
        } else {
            dismiss()
        }
    }

    /// `https://github.com/owner/repo.git` → `repo`
    static func folderName(for remote: String) -> String {
        var name = remote.trimmingCharacters(in: .whitespaces)
        while name.hasSuffix("/") { name.removeLast() }
        if let separator = name.lastIndex(where: { $0 == "/" || $0 == ":" }) {
            name = String(name[name.index(after: separator)...])
        }
        if name.hasSuffix(".git") { name.removeLast(4) }
        return name
    }

    private static var defaultParentFolder: URL { AppSettings.defaultCloneFolder }
}

private struct CloneStatus: View {
    let isCloning: Bool
    let progress: GitProgress?
    let errorMessage: String?

    var body: some View {
        if isCloning {
            VStack(alignment: .leading, spacing: 4) {
                if let fraction = progress?.fraction {
                    ProgressView(value: fraction)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
                Text(progress?.phase ?? String(localized: "Connecting…"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if let errorMessage {
            Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }
}
