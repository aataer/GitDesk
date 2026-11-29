import GitCore
import SwiftUI

/// Shown instead of a repository whose own settings or hooks can run programs on this Mac.
struct TrustPromptView: View {
    let rootURL: URL
    let report: RepositoryTrustReport
    let trust: () -> Void
    let cancel: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label("Do you trust “\(rootURL.lastPathComponent)”?", systemImage: "exclamationmark.shield.fill")
                    .font(.title2.bold())
                    .foregroundStyle(.orange)
                Text("This repository's own settings tell Git to run the programs below. Git runs them during everyday actions like showing changes, committing or switching branches. Only continue if you know where this repository came from.")
                    .fixedSize(horizontal: false, vertical: true)
                Text("Repositories you clone never contain these settings; they come from a folder someone else prepared, such as a downloaded archive.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !report.riskyConfig.isEmpty {
                    TrustItemList(title: String(localized: "Settings that run programs"), items: report.riskyConfig)
                }
                if !report.hooks.isEmpty {
                    TrustItemList(title: String(localized: "Hooks (scripts Git runs automatically)"), items: report.hooks)
                }

                HStack {
                    Button("Reveal in Finder") { SystemActions.revealInFinder(rootURL) }
                    Spacer()
                    Button("Don't Open", role: .cancel, action: cancel)
                        .keyboardShortcut(.cancelAction)
                    Button("Trust and Open", action: trust)
                }
            }
            .padding(28)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct TrustItemList: View {
    let title: String
    let items: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(items, id: \.self) { item in
                    Text(verbatim: item)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(10)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
        }
    }
}
