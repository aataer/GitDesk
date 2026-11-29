import GitCore
import SwiftUI

/// Settings window (⌘,).
struct SettingsView: View {
    @State private var model = SettingsModel()

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettings(model: model)
            }
            Tab("Identity", systemImage: "person.crop.circle") {
                IdentitySettings(model: model)
            }
            Tab("Accounts", systemImage: "person.2") {
                AccountsSettings()
            }
            Tab("Diff", systemImage: "rectangle.split.2x1") {
                DiffSettings()
            }
            Tab("AI", systemImage: "sparkles") {
                AISettings()
            }
        }
        .frame(width: 520)
        .task { await model.load() }
    }
}

private struct GeneralSettings: View {
    let model: SettingsModel
    @Environment(Updater.self) private var updater
    @AppStorage(AppSettings.gitExecutablePathKey) private var customGitPath = ""
    @AppStorage(AppSettings.defaultCloneFolderKey) private var cloneFolder = ""

    var body: some View {
        Form {
            Section("Git") {
                LabeledContent("Using") {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(model.gitPath ?? String(localized: "Git not found"))
                            .textSelection(.enabled)
                        if let version = model.gitVersion {
                            Text("Version \(version)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                LabeledContent("Git executable") {
                    HStack {
                        Text(customGitPath.isEmpty ? String(localized: "Automatic") : customGitPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Choose…", action: chooseGit)
                        Button("Automatic") { customGitPath = "" }
                            .disabled(customGitPath.isEmpty)
                    }
                }
            }
            if updater.isConfigured {
                Section("Updates") {
                    Toggle("Check for updates automatically", isOn: Bindable(updater).automaticallyChecksForUpdates)
                    Button("Check Now", action: updater.checkForUpdates)
                        .disabled(!updater.canCheckForUpdates)
                }
            }
            Section("Cloning") {
                LabeledContent("Clone into") {
                    HStack {
                        Text(AppSettings.defaultCloneFolder.path(percentEncoded: false))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Choose…", action: chooseCloneFolder)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task(id: customGitPath) {
            AppSettings.applyToGit()
            await model.refreshGitInfo()
        }
    }

    private func chooseGit() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(filePath: "/opt/homebrew/bin")
        panel.message = String(localized: "Choose the git executable to use.")
        if panel.runModal() == .OK, let url = panel.url { customGitPath = url.path(percentEncoded: false) }
    }

    private func chooseCloneFolder() {
        if let url = SystemActions.chooseFolder(message: String(localized: "Where should new clones go?"),
                                                prompt: String(localized: "Choose"), canCreateDirectories: true) {
            cloneFolder = url.path(percentEncoded: false)
        }
    }
}

private struct IdentitySettings: View {
    @Bindable var model: SettingsModel

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $model.userName, prompt: Text("Ada Lovelace"))
                TextField("Email", text: $model.userEmail, prompt: Text(verbatim: "ada@example.com"))
                    .textContentType(.emailAddress)
            } header: {
                Text("Your Commits")
            } footer: {
                Text("Stored in your global Git configuration (~/.gitconfig) and shown as the author of every commit you make.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                if let message = model.identityMessage {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Save") { Task { await model.saveIdentity() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.hasIdentityChanges || !model.isIdentityValid)
            }
        }
        .formStyle(.grouped)
    }
}

private struct DiffSettings: View {
    @AppStorage("diffLayout") private var layout: DiffLayout = .unified

    var body: some View {
        Form {
            Picker("Show changes", selection: $layout) {
                Text("Unified").tag(DiffLayout.unified)
                Text("Side by Side").tag(DiffLayout.split)
            }
            .pickerStyle(.radioGroup)
        }
        .formStyle(.grouped)
    }
}
