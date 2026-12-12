import SwiftUI

struct AISettingsView: View {
    @ObservedObject var settings: AISettingsStore
    @State private var keyInput = ""
    @State private var credentialError: String?
    @State private var confirmRemoval = false

    var body: some View {
        Section("AI Providers") {
            Picker("Provider", selection: $settings.provider) {
                ForEach(AIProviderKind.allCases) { provider in Text(provider.title).tag(provider) }
            }
            .disabled(settings.isTesting)
            switch settings.provider {
            case .deepSeek:
                TextField("API address", text: $settings.baseURL)
                    .textContentType(.URL)
                TextField("Model ID", text: $settings.model)
                Text("Default model ID is deepseek-flash.")
                    .font(PadStyle.secondary).foregroundStyle(.secondary)
                SecureField("DeepSeek API Key", text: $keyInput)
                    .textContentType(.password)
                HStack {
                    Label(settings.apiKeyConfigured ? "Key saved" : "No key saved", systemImage: settings.apiKeyConfigured ? "key.fill" : "key")
                        .font(PadStyle.secondary).foregroundStyle(.secondary)
                    Spacer()
                    Button("Save Key") {
                        do { try settings.saveAPIKey(keyInput); keyInput = ""; credentialError = nil }
                        catch { credentialError = error.localizedDescription }
                    }
                    .disabled(keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || settings.isTesting)
                    Button("Remove…", role: .destructive) { confirmRemoval = true }
                        .disabled(!settings.apiKeyConfigured || settings.isTesting)
                        .confirmationDialog("Remove the DeepSeek key from macOS Keychain?",
                                            isPresented: $confirmRemoval, titleVisibility: .visible) {
                            Button("Remove Key", role: .destructive) {
                                do { try settings.removeAPIKey(); keyInput = ""; credentialError = nil }
                                catch { credentialError = error.localizedDescription }
                            }
                            Button("Cancel", role: .cancel) {}
                        }
                }
                Text("SidePad stores the key in macOS Keychain.")
                    .font(PadStyle.secondary).foregroundStyle(.secondary)
            case .codexCLI:
                TextField("Executable path", text: $settings.codexPath)
                    .textContentType(.URL)
                Text("Leave blank to detect Codex automatically. SidePad uses your local login and an isolated temporary folder. App Sandbox or missing CLI protections may prevent access.")
                    .font(PadStyle.secondary).foregroundStyle(.secondary)
                Button("Check CLI and Login") { settings.checkCodex() }
                    .disabled(settings.isTesting)
            case .offline:
                Text("Tasks, notes and checkpoints work offline. Choose a provider above to use AI Capture.")
                    .font(PadStyle.secondary).foregroundStyle(.secondary)
            }
            if settings.provider != .offline {
                Text("Submitting shares your typed request, the names and extracted text of selected attachments, date and time zone with your provider. Saved projects, tasks and notebooks stay out of the request. To update an existing item by name, use the local controls. Apply changes only after reviewing the proposal.")
                    .font(PadStyle.secondary).foregroundStyle(.secondary)
                HStack {
                    Text("Timeout")
                    Slider(value: $settings.timeout, in: 5...120, step: 5)
                        .frame(maxWidth: 160)
                        .accessibilityLabel("Timeout").accessibilityValue("\(Int(settings.timeout)) seconds")
                    Text("\(Int(settings.timeout)) s").monospacedDigit()
                }
                HStack {
                    Button("Test Connection") { settings.testConnection() }
                        .disabled(settings.isTesting)
                    if settings.isTesting {
                        ProgressView().controlSize(.small)
                        Button("Cancel") { settings.cancelTest() }
                    }
                }
                Text("The test sends sample text only. It may count toward provider usage. It creates no tasks.")
                    .font(PadStyle.secondary).foregroundStyle(.secondary)
            }
            if settings.provider != .offline {
                Text(settings.captureAvailabilityMessage).font(PadStyle.secondary).foregroundStyle(.secondary)
            }
            if let message = credentialError ?? settings.status {
                Text(message).font(PadStyle.secondary).textSelection(.enabled)
            }
        }
        .onChange(of: settings.provider, initial: true) { _, provider in
            keyInput = ""
            credentialError = nil
            if provider == .deepSeek { settings.refreshCredentialStatus() }
        }
        .onDisappear { keyInput = ""; settings.cancelTest() }
    }
}
