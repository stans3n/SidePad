import Foundation
import Combine

@MainActor
final class AISettingsStore: ObservableObject {
    @Published var provider: AIProviderKind { didSet { defaults.set(provider.rawValue, forKey: prefix + "provider") } }
    @Published var baseURL: String { didSet { defaults.set(baseURL, forKey: prefix + "baseURL") } }
    @Published var model: String { didSet { defaults.set(model, forKey: prefix + "model") } }
    @Published var timeout: Double { didSet { defaults.set(timeout, forKey: prefix + "timeout") } }
    @Published var codexPath: String { didSet { defaults.set(codexPath, forKey: prefix + "codexPath") } }
    @Published private(set) var apiKeyConfigured = false
    @Published private(set) var status: String?
    @Published private(set) var isTesting = false
    private let defaults: UserDefaults
    private let credentials = CredentialStore()
    private let prefix = "SidePad.ai."
    private var testTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        provider = defaults.string(forKey: prefix + "provider").flatMap(AIProviderKind.init(rawValue:)) ?? .deepSeek
        baseURL = defaults.string(forKey: prefix + "baseURL") ?? "https://api.deepseek.com"
        model = defaults.string(forKey: prefix + "model") ?? "deepseek-flash"
        let savedTimeout = defaults.double(forKey: prefix + "timeout")
        timeout = savedTimeout.isFinite && savedTimeout >= 5 && savedTimeout <= 120 ? savedTimeout : 30
        codexPath = defaults.string(forKey: prefix + "codexPath") ?? ""
        // Keychain is queried when AI settings open, avoiding a credential prompt at app launch.
    }

    func refreshCredentialStatus() {
        do { apiKeyConfigured = try credentials.hasAPIKey() }
        catch { status = error.localizedDescription }
    }

    func saveAPIKey(_ key: String) throws {
        try credentials.saveAPIKey(key)
        apiKeyConfigured = true
        status = "API Key 已保存到 macOS 钥匙串。"
    }

    func removeAPIKey() throws {
        try credentials.removeAPIKey()
        apiKeyConfigured = false
        status = "API Key 已从 macOS 钥匙串删除。"
    }

    func makeProvider() throws -> any AIProvider {
        switch provider {
        case .deepSeek:
            guard let key = try credentials.readAPIKey(), !key.isEmpty else { throw AIProviderError.missingKey }
            return DeepSeekProvider(apiKey: key, baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                                    model: model.trimmingCharacters(in: .whitespacesAndNewlines), timeout: timeout)
        case .codexCLI: return CodexCLIProvider(executablePath: codexPath, timeout: timeout)
        case .offline: throw AIProviderError.invalidConfiguration("离线解析由 Threads 工作区直接提供。")
        }
    }

    func testConnection() {
        guard !isTesting else { return }
        isTesting = true
        status = nil
        testTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isTesting = false; self.testTask = nil }
            do {
                if self.provider == .offline { self.status = "离线模式无需网络或密钥。"; return }
                let provider = try self.makeProvider()
                let result = try await provider.parse(AIParseRequest(input: "Add a standalone task titled Connection test. Do not use any tools.", contextJSON: "{\"threads\":[],\"tasks\":[]}"))
                _ = try IntentValidator.decode(result)
                self.status = "连接成功，已收到有效的结构化响应；未创建任何任务。"
            } catch is CancellationError { self.status = "连接测试已取消。" }
            catch { self.status = error.localizedDescription }
        }
    }

    func checkCodex() {
        guard !isTesting else { return }
        isTesting = true
        status = nil
        testTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isTesting = false; self.testTask = nil }
            do { self.status = try await CodexCLIProvider(executablePath: codexPath, timeout: timeout).checkAvailability() }
            catch is CancellationError { self.status = "检查已取消。" }
            catch { self.status = error.localizedDescription }
        }
    }

    func cancelTest() { testTask?.cancel() }
}
