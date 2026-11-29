import GitCore
import SwiftUI

/// GitHub / GitLab tokens. Stored with git's credential helper (macOS Keychain), so the same token
/// works for pushing over HTTPS and for the API.
struct AccountsSettings: View {
    @AppStorage("gitlabHost") private var gitlabHost = "gitlab.com"

    var body: some View {
        Form {
            AccountSection(provider: .github, host: "github.com",
                           tokenPage: URL(string: "https://github.com/settings/tokens/new?scopes=repo&description=GitDesk")!)
            AccountSection(provider: .gitlab, host: gitlabHost,
                           tokenPage: URL(string: "https://\(gitlabHost)/-/user_settings/personal_access_tokens?name=GitDesk&scopes=api,write_repository")!)
            Section {
                TextField("GitLab server", text: $gitlabHost, prompt: Text(verbatim: "gitlab.com"))
            } footer: {
                Text("For a self-hosted GitLab, enter its host name. GitHub Enterprise uses the host from your remote.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct AccountSection: View {
    let provider: HostingRepository.Provider
    let host: String
    let tokenPage: URL

    @State private var token = ""
    @State private var status: Status = .checking

    enum Status: Equatable {
        case checking, signedOut
        case signedIn(String)
        case failed(String)
    }

    var body: some View {
        Section {
            LabeledContent("Status") {
                switch status {
                case .checking: ProgressView().controlSize(.small)
                case .signedOut: Text("Not signed in").foregroundStyle(.secondary)
                case .signedIn(let login): Label("Signed in as \(login)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                case .failed(let message): Text(message).foregroundStyle(.red)
                }
            }
            SecureField("Personal access token", text: $token)
            HStack {
                Link("Create a token…", destination: tokenPage)
                Spacer()
                Button("Remove", role: .destructive) { Task { await remove() } }
                    .disabled(status == .signedOut || status == .checking)
                Button("Save") { Task { await save() } }
                    .disabled(token.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            Text(verbatim: "\(provider.displayName) — \(host)")
        }
        .task(id: host) { await check() }
    }

    private var probe: HostingClient {
        HostingClient(repository: HostingRepository(provider: provider, host: host, namespace: "_", name: "_"),
                      token: nil)
    }

    private func check() async {
        status = .checking
        guard let saved = await (try? HostingCredentials())?.token(for: host) else {
            status = .signedOut
            return
        }
        await verify(saved)
    }

    private func verify(_ token: String) async {
        let client = HostingClient(repository: probe.repository, token: token)
        do {
            status = .signedIn(try await client.currentUser())
        } catch is CancellationError {
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    private func save() async {
        let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let login = try await HostingClient(repository: probe.repository, token: value).currentUser()
            try await HostingCredentials().save(token: value, username: login.isEmpty ? "token" : login, for: host)
            token = ""
            status = .signedIn(login)
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    private func remove() async {
        try? await HostingCredentials().remove(for: host)
        status = .signedOut
    }
}
