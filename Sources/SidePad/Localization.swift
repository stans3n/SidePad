import Foundation
import Observation
import SwiftUI

enum AppLanguage: String, CaseIterable {
    case system, english = "en", simplifiedChinese = "zh-Hans"

    func resolved(preferred: [String]) -> AppLanguage {
        guard self == .system else { return self }
        for identifier in preferred {
            let language = Locale.Language(identifier: identifier)
            switch language.languageCode?.identifier {
            case "en": return .english
            case "zh" where language.script?.identifier == "Hans": return .simplifiedChinese
            default: continue
            }
        }
        return .english
    }

    var name: String {
        switch self {
        case .system: tr("System Default")
        case .english: "English"
        case .simplifiedChinese: "简体中文"
        }
    }
}

/// The packaged bundle must be tried first. SwiftPM's accessor contains an
/// absolute development fallback that is no longer valid after moving an app.
enum SidePadResources {
    static func url(_ name: String, extension ext: String) -> URL? {
        if let directory = Bundle.main.resourceURL,
           let packaged = Bundle(url: directory.appendingPathComponent("SidePad_SidePad.bundle")) {
            return packaged.url(forResource: name, withExtension: ext)
        }
        return Bundle.module.url(forResource: name, withExtension: ext)
    }
}

/// Only UI code reads this preference. Documents, providers and errors use
/// their original identifiers and payloads even while the UI is in Chinese.
@Observable final class Localization {
    static let shared = Localization(defaults: .standard)
    static let key = "SidePad.language"
    static let chinese: [String: String] = {
        guard let url = SidePadResources.url("zh-Hans", extension: "json"),
              let data = try? Data(contentsOf: url),
              let strings = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return strings
    }()

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var didChange: (() -> Void)?
    var choice: AppLanguage {
        didSet {
            defaults.set(choice.rawValue, forKey: Self.key)
            didChange?()
        }
    }
    var preferred = Locale.preferredLanguages {
        didSet { systemLanguage = AppLanguage.system.resolved(preferred: preferred) }
    }
    private var systemLanguage = AppLanguage.system.resolved(preferred: Locale.preferredLanguages)
    var resolved: AppLanguage { choice == .system ? systemLanguage : choice }
    var locale: Locale { Locale(identifier: resolved.rawValue) }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        choice = defaults.string(forKey: Self.key).flatMap(AppLanguage.init) ?? .system
    }

    func updateSystemLanguage() {
        preferred = Locale.preferredLanguages
        if choice == .system { didChange?() }
    }

    func text(_ key: String, values: [String] = []) -> String {
        let pattern = resolved == .simplifiedChinese ? Self.chinese[key] ?? key : Self.interfaceTitle(key)
        guard !values.isEmpty else { return pattern }
        // Task rows have several one-argument accessibility labels. A literal
        // replacement avoids compiling a regex per label on every layout pass.
        if values.count == 1 {
            return pattern.replacingOccurrences(of: "{0}", with: values[0], options: .literal)
        }
        // Replace in a single pass. Values such as a document title containing
        // "{1}" or "%@" must never become another format directive.
        return pattern.replacing(#/\{([0-9])\}/#) { match in
            guard let i = Int(match.1), values.indices.contains(i) else { return String(match.0) }
            return values[i]
        }
    }
}

/// Pass only interface strings and explicit arguments to this function.
func tr(_ key: String, _ values: Any...) -> String {
    Localization.shared.text(key, values: values.map { String(describing: $0) })
}

extension Date {
    func display(date: Date.FormatStyle.DateStyle = .abbreviated,
                 time: Date.FormatStyle.TimeStyle = .shortened) -> String {
        formatted(Date.FormatStyle(date: date, time: time, locale: Localization.shared.locale))
    }
}

struct LanguageControl: View {
    var body: some View {
        @Bindable var language = Localization.shared
        SettingsValueMenu(title: tr("Language"), selection: $language.choice,
                          choices: AppLanguage.allCases.map { ($0, $0.name) }, language: true)
    }
}

extension ProjectResumeStep {
    var displayText: String { isMissing ? tr("Set next step") : text }
}

extension ResumeResource.Action {
    var displayTitle: String {
        if case .reader(_, let app) = self { return tr("Open in ") + app.deletingPathExtension().lastPathComponent }
        return tr(title)
    }
}

extension IntentPreviewItem {
    var displayDetails: String {
        switch kind {
        case .progress: return details // Supplied text, even if it happens to be a UI key.
        case .threadStatus: return details.components(separatedBy: " → ").map { tr($0) }.joined(separator: " → ")
        case .newTask, .completedTask:
            return details.components(separatedBy: " · ").map { part in
                if part.hasPrefix("Due ") { return tr("Due {0}", String(part.dropFirst(4))) }
                if part.hasPrefix("Priority ") { return tr("Priority {0}", String(part.dropFirst(9))) }
                return tr(part)
            }.joined(separator: " · ")
        default: return tr(details)
        }
    }
}

/// Old records and asynchronous operations can carry English diagnostics
/// with interpolated arguments. Match only at diagnostic display boundaries.
/// Values from arbitrary documents, pages and project titles never pass here.
func displayMessage(_ message: String) -> String {
    Localization.shared.message(message)
}

extension Localization {
    private static let formats: [(String, NSRegularExpression)] = {
        chinese.keys.sorted().compactMap { key in
            guard key.contains("{0}") else { return nil }
            let fragments = key.split(separator: #/\{[0-9]\}/#, omittingEmptySubsequences: false)
            let pattern = fragments.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "(.*?)")
            guard let regex = try? NSRegularExpression(pattern: "^" + pattern + "$") else { return nil }
            return (key, regex)
        }
    }()

    /// Only translate known UI templates, before interpolating the user's
    /// project titles, paths or provider responses. Persisted identifiers stay intact.
    private static let projectTitles: [String: String] = {
        var titles = [String: String]()
        for key in chinese.keys where key.contains("Thread") {
            titles[key] = key.replacingOccurrences(of: "Threads Attachments", with: "Attachments")
                .replacingOccurrences(of: "Threads", with: "Projects")
                .replacingOccurrences(of: "Thread", with: "Project")
        }
        return titles
    }()

    static func interfaceTitle(_ key: String) -> String { projectTitles[key] ?? key }

    func message(_ message: String) -> String {
        if let result = Self.chinese[message] {
            return resolved == .simplifiedChinese ? result : Self.interfaceTitle(message)
        }
        guard resolved == .simplifiedChinese || message.contains("Thread") else { return message }
        let original = message as NSString
        let range = NSRange(location: 0, length: original.length)
        for (key, format) in Self.formats {
            guard let match = format.firstMatch(in: message, range: range) else { continue }
            var values = (1..<match.numberOfRanges).map { original.substring(with: match.range(at: $0)) }
            if key.hasPrefix("Task change was not saved") || key.hasPrefix("Codex CLI unavailable")
                || key.hasPrefix("Progress Memory:") || key.hasPrefix("Thread Markdown:") {
                values[0] = self.message(values[0])
            }
            return text(key, values: values)
        }
        return message
    }
}
