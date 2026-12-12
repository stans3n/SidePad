import Foundation
import Testing
@testable import SidePad

@Suite(.serialized)
struct LocalizationTests {
    @Test func systemFallbackNamesAndIndependentPreferences() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let lang = Localization(defaults: defaults)
        #expect(lang.choice == .system)
        lang.preferred = ["fr-FR", "zh-Hans-CN", "en-AU"]
        #expect(lang.resolved == .simplifiedChinese && lang.text("Settings") == "设置")
        #expect(AppLanguage.system.resolved(preferred: ["zh-CN"]) == .simplifiedChinese)
        #expect(AppLanguage.system.resolved(preferred: ["zh-TW", "de"]) == .english)
        #expect(AppLanguage.system.resolved(preferred: []) == .english)
        #expect(AppLanguage.english.name == "English" && AppLanguage.simplifiedChinese.name == "简体中文")
        lang.choice = .english
        #expect(lang.text("Settings") == "Settings")
        let second = Localization(defaults: defaults)
        #expect(second.choice == .english)
        second.choice = .simplifiedChinese
        #expect(Localization(defaults: defaults).choice == .simplifiedChinese)
        #expect(defaults.object(forKey: "SidePad.workspace.v4") == nil)
    }

    @Test func resourcesAndArgumentsStaySeparateFromSavedContent() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let lang = Localization(defaults: defaults)
        let prompt = try AIResources.systemPrompt()
        lang.choice = .simplifiedChinese
        #expect(try AIResources.systemPrompt() == prompt)
        #expect(SidePadResources.url("zh-Hans", extension: "json") != nil)
        #expect(lang.text("Open {0}. {1}Next: {2}", values: ["Tasks {1} %@", "", "Next Step"]) == "打开“Tasks {1} %@”。下一步是Next Step")
        #expect(lang.message("Notion rejected the request (HTTP 403).") == "Notion 拒绝了请求 (HTTP 403)。")
        #expect(lang.message("Task change was not saved: Task storage is read-only.") == "任务更改未保存。任务存储为只读。")
        #expect(lang.text("{0} remaining", values: ["5"]) == "还剩 5 项")
        #expect(lang.text("{0} remaining", values: ["{0} %@"]) == "还剩 {0} %@ 项")
        #expect(lang.text("Unknown fallback") == "Unknown fallback")
        for key in ["Today", "Tasks", "Projects", "Threads", "General", "AI Capture", "Attachments", "Language",
                    "About SidePad", "Quit SidePad", "Show Sidebar", "Hide Sidebar", "Hide when",
                    "On outside click", "After pointer leaves", "Website controls", "Sleep Now",
                    "Settings…", "Offline", "Sync paused", "Choose a day", "Undo", "Add Task or Website"] {
            #expect(lang.text(key) != key)
        }
        let day = try #require(PlanDay(id: "2026-12-12"))
        #expect(NotebookID.day(day).id == "day-2026-12-12")
        #expect(CaptureKind.unclassified.rawValue == "Unsorted")
    }
}
