import GitCore
import SwiftUI

/// Hosting accounts. Tokens are stored with git's credential helper (macOS Keychain), so the same
/// token works for pushing over HTTPS and for the API (except Bitbucket, see `credentialHosts`).
struct AccountsSettings: View {
    @AppStorage("gitlabHost") private var gitlabHost = "gitlab.com"
    @AppStorage("azureOrganization") private var azureOrganization = ""

    var body: some View {
        Form {
            AccountSection(
                account: Account(provider: .github, host: "github.com",
                                 tokenPage: URL(string: "https://github.com/settings/tokens/new?scopes=repo&description=GitDesk")!))
            AccountSection(
                account: Account(provider: .gitlab, host: gitlabHost,
                                 tokenPage: URL(string: "https://\(gitlabHost)/-/user_settings/personal_access_tokens?name=GitDesk&scopes=api,write_repository")!))
            Section {
                TextField("GitLab server", text: $gitlabHost, prompt: Text(verbatim: "gitlab.com"))
            } footer: {
                Text("For a self-hosted GitLab, enter its host name. GitHub Enterprise uses the host from your remote.")
                    .foregroundStyle(.secondary)
            }
            AccountSection(
                account: Account(provider: .bitbucket, host: "api.bitbucket.org",
                                 tokenPage: URL(string: "https://id.atlassian.com/manage-profile/security/api-tokens")!,
                                 usernameLabel: String(localized: "Atlassian account email")),
                footer: String(localized: "Create an API token with Bitbucket scopes (read and write for repositories and pull requests). It's used only for the API; pushing keeps using git's own sign-in."))
            AccountSection(
                account: Account(provider: .azureDevOps, host: "dev.azure.com",
                                 tokenPage: URL(string: "https://dev.azure.com/\(azureOrganization.isEmpty ? "_" : azureOrganization)/_usersSettings/tokens")!,
                                 organization: azureOrganization),
                footer: String(localized: "Create a personal access token with Code (Read & Write) and, for CI status, Build (Read)."))
            Section {
                TextField("Azure DevOps organization", text: $azureOrganization, prompt: Text(verbatim: "my-company"))
            } footer: {
                Text("Used to check the token. Repositories use the organization from their remote.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct Account: Hashable {
    let provider: HostingRepository.Provider
    /// The host the credential is stored for.
    let host: String
    let tokenPage: URL
    /// Bitbucket needs a user name next to the token; others take the token alone.
    var usernameLabel: String?
    var organization: String = ""

    /// A stand-in repository, enough to reach the provider's "who am I" endpoint.
    var probe: HostingRepository? {
        switch provider {
        case .azureDevOps:
            guard !organization.isEmpty else { return nil }
            return HostingRepository(provider: provider, host: "dev.azure.com", namespace: "\(organization)/_", name: "_")
        case .bitbucket:
            return HostingRepository(provider: provider, host: "bitbucket.org", namespace: "_", name: "_")
        default:
            return HostingRepository(provider: provider, host: host, namespace: "_", name: "_")
        }
    }
}

private struct AccountSection: View {
    let account: Account
    var footer: String?

    @State private var username = ""
    @State private var token = ""
    @State private var status: Status = .checking

    enum Status: Equatable {
        case checking, signedOut
        case signedIn(String)
        case saved
        case failed(String)
    }

    private var canSave: Bool {
        !token.trimmingCharacters(in: .whitespaces).isEmpty
            && (account.usernameLabel == nil || !username.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    var body: some View {
        Section {
            LabeledContent("Status") {
                switch status {
                case .checking: ProgressView().controlSize(.small)
                case .signedOut: Text("Not signed in").foregroundStyle(.secondary)
                case .signedIn(let login): Label("Signed in as \(login)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                case .saved: Label("Token saved", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .failed(let message): Text(message).foregroundStyle(.red)
                }
            }
            if let usernameLabel = account.usernameLabel {
                TextField(usernameLabel, text: $username)
                    .textContentType(.username)
            }
            SecureField(account.provider == .bitbucket ? "API token" : "Personal access token", text: $token)
            HStack {
                Link("Create a token…", destination: account.tokenPage)
                Spacer()
                Button("Remove", role: .destructive) { Task { await remove() } }
                    .disabled(status == .signedOut || status == .checking)
                Button("Save") { Task { await save() } }
                    .disabled(!canSave)
            }
        } header: {
            Text(verbatim: "\(account.provider.displayName) — \(account.host)")
        } footer: {
            if let footer { Text(footer).foregroundStyle(.secondary) }
        }
        .task(id: account) { await check() }
    }

    private func check() async {
        status = .checking
        guard let saved = await (try? HostingCredentials())?.credential(for: account.host) else {
            status = .signedOut
            return
        }
        await verify(saved)
    }

    private func verify(_ credential: HostingCredential) async {
        guard let probe = account.probe else {
            status = .saved // Azure without an organization: nothing to check against
            return
        }
        do {
            let login = try await HostingClient(repository: probe, credential: credential).currentUser()
            status = .signedIn(login.isEmpty ? credential.username : login)
        } catch is CancellationError {
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    private func save() async {
        let secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            var stored = HostingCredential(username: account.usernameLabel == nil ? "token" : name, secret: secret)
            if let probe = account.probe {
                // Check the token before keeping it.
                let login = try await HostingClient(repository: probe, credential: stored).currentUser()
                if account.usernameLabel == nil, !login.isEmpty, account.provider != .azureDevOps {
                    stored = HostingCredential(username: login, secret: secret)
                }
                status = .signedIn(login.isEmpty ? stored.username : login)
            } else {
                status = .saved
            }
            try await HostingCredentials().save(token: stored.secret, username: stored.username, for: account.host)
            token = ""
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    private func remove() async {
        try? await HostingCredentials().remove(for: account.host)
        status = .signedOut
    }
}
