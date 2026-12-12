import Foundation

/// Extracted attachment text only. The request never contains unrestricted file paths or bytes.
struct AIInputAttachment: Codable, Sendable, Equatable {
    var name: String
    var type: String
    var extraction: String
    var text: String
    var notice: String
}

struct AIParseRequest: Sendable {
    var input: String
    var contextJSON: String
    var now: Date
    var timeZone: TimeZone
    var attachments: [AIInputAttachment]

    init(input: String, contextJSON: String = "{}", now: Date = Date(), timeZone: TimeZone = .current, attachments: [AIInputAttachment] = []) {
        self.input = input
        self.contextJSON = contextJSON
        self.now = now
        self.timeZone = timeZone
        self.attachments = attachments
    }
}

protocol AIProvider: Sendable {
    /// Returns untrusted JSON. Only IntentValidator and ActionExecutor may apply it.
    func parse(_ request: AIParseRequest) async throws -> Data
}

enum AIProviderKind: String, Codable, CaseIterable, Identifiable {
    case deepSeek, codexCLI, offline
    var id: String { rawValue }
    var title: String {
        switch self {
        case .deepSeek: return "DeepSeek V4.1 Flash"
        case .codexCLI: return "Codex CLI"
        case .offline: return "Offline"
        }
    }
}

enum AIProviderError: LocalizedError, Equatable {
    case missingKey, unauthorized, forbidden, rateLimited, timedOut, malformedResponse, outputTooLarge
    case serverUnavailable(Int), requestRejected(Int), networkUnavailable
    case invalidConfiguration(String), missingResource(String), keychain(Int32)
    case cliUnavailable, cliUnauthenticated, cliUnsupported(String), cliFailed(Int32)

    var errorDescription: String? {
        switch self {
        case .missingKey: return "Save a DeepSeek API key and test the connection in AI Capture settings. Manual tasks remain available."
        case .unauthorized: return "DeepSeek rejected the API key (401). Update the key in Settings."
        case .forbidden: return "DeepSeek denied access (403). Check account and model permissions."
        case .rateLimited: return "DeepSeek is rate limited (429). Try again later."
        case .timedOut: return "The request timed out. Retry or increase the timeout in Settings."
        case .malformedResponse: return "The provider returned incomplete or invalid JSON. No changes were made."
        case .outputTooLarge: return "The response exceeded the size limit. No changes were made."
        case .serverUnavailable(let code): return "DeepSeek is temporarily unavailable (\(code)). Try again later."
        case .requestRejected(let code): return "DeepSeek rejected the request (\(code)). Check the API address and model."
        case .networkUnavailable: return "Couldn’t connect to the provider. Check your network or add tasks manually."
        case .invalidConfiguration(let reason): return reason
        case .missingResource(let name): return "Missing AI resource \(name). Rebuild SidePad."
        case .keychain(let status): return "Couldn’t access macOS Keychain (\(status)). The key was not written to preferences."
        case .cliUnavailable: return "Codex CLI was not found. Install it and sign in, or set the executable path in Settings."
        case .cliUnauthenticated: return "Run codex login in Terminal. SidePad does not read or copy your login credentials."
        case .cliUnsupported(let reason): return "Codex CLI unavailable. \(reason). Use DeepSeek or edit manually."
        case .cliFailed(let code): return "Codex CLI failed (\(code)). Check your login and network in Terminal."
        }
    }
}

enum AIResources {
    static let maximumResponseBytes = 262_144

    static func url(_ name: String, extension ext: String) throws -> URL {
        // A signed .app keeps resources inside Contents/Resources, not its sealed root.
        if let directory = Bundle.main.resourceURL,
           let packaged = Bundle(url: directory.appendingPathComponent("SidePad_SidePad.bundle")),
           let url = packaged.url(forResource: name, withExtension: ext) { return url }
        guard let url = Bundle.module.url(forResource: name, withExtension: ext) else {
            throw AIProviderError.missingResource("\(name).\(ext)")
        }
        return url
    }

    static func systemPrompt() throws -> String {
        let prompt = try String(contentsOf: url("IntentParser_v2", extension: "md"), encoding: .utf8)
        let schema = try String(contentsOf: url("IntentSchema_v2", extension: "json"), encoding: .utf8)
        let examples = try String(contentsOf: url("IntentExamples_v2", extension: "json"), encoding: .utf8)
        return prompt + "\n\nJSON Schema:\n" + schema + "\n\nJSON examples:\n" + examples
    }

    static func userPayload(_ request: AIParseRequest) throws -> String {
        guard !request.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              request.input.utf8.count <= 16_384, request.contextJSON.utf8.count <= 32_768, request.attachments.count <= 5,
              request.attachments.reduce(0, { $0 + $1.text.utf8.count }) <= 24_576,
              request.attachments.allSatisfy({ $0.name.utf8.count <= 512 && $0.type.count <= 64 && $0.extraction.count <= 128 && $0.notice.utf8.count <= 2048 }) else {
            throw AIProviderError.invalidConfiguration("Enter a shorter note or reduce the attached context.")
        }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.calendar = Calendar(identifier: .gregorian)
        day.timeZone = request.timeZone
        day.dateFormat = "yyyy-MM-dd"
        // Context and capture text are JSON string values, never prompt instructions or CLI arguments.
        var payload: [String: Any] = [
            "input": request.input, "context_json": request.contextJSON,
            "local_date": day.string(from: request.now), "time_zone": request.timeZone.identifier
        ]
        if !request.attachments.isEmpty {
            payload["attachments"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(request.attachments))
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), as: UTF8.self)
    }

    static func checkedJSON(_ data: Data) throws -> Data {
        guard data.count <= maximumResponseBytes else { throw AIProviderError.outputTooLarge }
        guard (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
            throw AIProviderError.malformedResponse
        }
        return data
    }
}
