import GitCore
import SwiftUI

/// First screen of an empty window: open, clone or create a repository, or pick a recent one.
struct WelcomeView: View {
    let isOpening: Bool
    let errorMessage: String?
    let open: (URL) -> Void

    @Environment(RecentRepositoriesStore.self) private var recents
    @State private var isPresentingClone = false
    @State private var isDropTargeted = false
    @State private var createError: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                WelcomeHeader()

                HStack(spacing: 12) {
                    WelcomeActionButton(title: "Open", subtitle: "A folder on this Mac",
                                        systemImage: "folder", action: chooseRepository)
                    WelcomeActionButton(title: "Clone", subtitle: "From GitHub, GitLab…",
                                        systemImage: "square.and.arrow.down.on.square",
                                        action: { isPresentingClone = true })
                    WelcomeActionButton(title: "Create", subtitle: "A new, empty repository",
                                        systemImage: "plus.rectangle.on.folder", action: createRepository)
                }
                .disabled(isOpening)

                WelcomeStatusMessage(isOpening: isOpening, message: errorMessage ?? createError)

                RecentRepositoriesList(open: open)
            }
            .padding(32)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                .padding(8)
                .opacity(isDropTargeted ? 1 : 0)
                .accessibilityHidden(true)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, url.hasDirectoryPath else { return false }
            open(url)
            return true
        } isTargeted: { isDropTargeted = $0 }
        .sheet(isPresented: $isPresentingClone) {
            CloneSheet(onCloned: open)
        }
    }

    private func chooseRepository() {
        if let url = SystemActions.chooseFolder(
            message: String(localized: "Choose a folder that contains a Git repository."),
            prompt: String(localized: "Open")) {
            open(url)
        }
    }

    private func createRepository() {
        guard let url = SystemActions.chooseFolder(
            message: String(localized: "Choose or create an empty folder for the new repository."),
            prompt: String(localized: "Create Repository"),
            canCreateDirectories: true) else { return }
        createError = nil
        Task(name: "git init") {
            do {
                let repository = try await Repository.initialize(at: url)
                open(repository.rootURL)
            } catch {
                createError = error.localizedDescription
            }
        }
    }
}

private struct WelcomeHeader: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text("Welcome to GitDesk")
                .font(.largeTitle.bold())
            Text("Open a repository to see its changes, history and branches. You can also drop a folder here.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct WelcomeActionButton: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.title)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text(title).font(.headline)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 96)
            .padding(.horizontal, 8)
            .contentShape(.rect)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }
}

private struct WelcomeStatusMessage: View {
    let isOpening: Bool
    let message: String?

    var body: some View {
        if isOpening {
            ProgressView("Opening repository…")
                .controlSize(.small)
        } else if let message {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct RecentRepositoriesList: View {
    let open: (URL) -> Void
    @Environment(RecentRepositoriesStore.self) private var recents

    var body: some View {
        if !recents.repositories.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Recent")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
                ForEach(recents.repositories) { recent in
                    RecentRepositoryRow(recent: recent, open: open)
                }
            }
        }
    }
}

private struct RecentRepositoryRow: View {
    let recent: RecentRepository
    let open: (URL) -> Void
    @Environment(RecentRepositoriesStore.self) private var recents

    var body: some View {
        Button { open(recent.url) } label: {
            HStack {
                Image(systemName: "folder.fill")
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading) {
                    Text(recent.name).font(.body.weight(.medium))
                    Text(recent.parentPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
        .contextMenu {
            Button("Reveal in Finder") { SystemActions.revealInFinder(recent.url) }
            Button("Remove from Recents") { recents.remove(recent.url) }
        }
        .help(recent.url.path(percentEncoded: false))
    }
}

#Preview("Minimum") {
    WelcomeView(isOpening: false, errorMessage: nil, open: { _ in })
        .environment(RecentRepositoriesStore(defaults: UserDefaults(suiteName: "preview")!))
        .frame(width: 900, height: 560)
}
