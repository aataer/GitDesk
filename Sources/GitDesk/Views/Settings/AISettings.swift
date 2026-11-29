import SwiftUI

/// Commit message suggestions: off, on-device, or Claude with the user's own API key.
struct AISettings: View {
    @AppStorage(AIProvider.defaultsKey) private var providerRaw = AIProvider.current.rawValue
    @AppStorage(AIProvider.claudeModelKey) private var claudeModelRaw = ClaudeModel.opus.rawValue
    @AppStorage(AIProvider.claudeUploadConfirmedKey) private var uploadConfirmed = false
    @State private var apiKey = ""
    @State private var hasKey = APIKeyStore.hasKey

    private var provider: AIProvider { AIProvider(rawValue: providerRaw) ?? .off }

    var body: some View {
        Form {
            Section {
                Picker("Suggestions", selection: $providerRaw) {
                    ForEach(AIProvider.allCases) { Text($0.title).tag($0.rawValue) }
                }
            } footer: {
                Text(footer).foregroundStyle(.secondary)
            }

            if provider == .onDevice, case .unavailable(let reason) = OnDeviceModel.availability {
                Section {
                    Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }

            if provider == .claude {
                Section("Claude") {
                    Picker("Model", selection: $claudeModelRaw) {
                        ForEach(ClaudeModel.allCases) { Text(verbatim: $0.title).tag($0.rawValue) }
                    }
                    LabeledContent("API key") {
                        if hasKey {
                            HStack {
                                Label("Saved in Keychain", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                                Button("Remove", role: .destructive) {
                                    APIKeyStore.delete()
                                    hasKey = false
                                }
                            }
                        } else {
                            Text("Not set").foregroundStyle(.secondary)
                        }
                    }
                    SecureField("Anthropic API key", text: $apiKey, prompt: Text(verbatim: "sk-ant-…"))
                    HStack {
                        Link("Get an API key…", destination: URL(string: "https://console.anthropic.com/settings/keys")!)
                        Spacer()
                        Button("Save") {
                            if APIKeyStore.save(apiKey.trimmingCharacters(in: .whitespacesAndNewlines)) {
                                apiKey = ""
                                hasKey = true
                            }
                        }
                        .disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Toggle("Send without asking each time", isOn: $uploadConfirmed)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var footer: String {
        switch provider {
        case .off:
            String(localized: "No suggestions. Nothing about your code leaves your Mac.")
        case .onDevice:
            String(localized: "Apple's on-device model writes a message from your staged changes. Nothing leaves your Mac. Large changes are summarized from the first files only; GitDesk tells you when that happens.")
        case .claude:
            String(localized: "When you click ✨ in the commit area, GitDesk sends the staged diff and your recent commit titles to Anthropic (api.anthropic.com) with your API key. Nothing is sent otherwise. Your key stays in the macOS Keychain on this Mac. Anthropic's commercial terms apply to API usage.")
        }
    }
}
