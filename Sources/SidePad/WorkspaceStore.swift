import AppKit
import Combine

enum DockEdge: String, Codable, CaseIterable { case left, right }
enum WindowPlacement: Codable, Equatable {
    case docked(edge: DockEdge)
    case floating
}
struct FloatingWindowState: Codable, Equatable {
    var frame: CGRect
    var screenIdentifier: String?
    // Older releases only stored a rectangle. Prefer its size when no
    // per-page preference exists for that legacy window.
    var page: WorkspacePresentation? = nil
}
enum DefaultPage: String, Codable, CaseIterable { case today, lastOpened }
enum RailWidthPreference: String, Codable, CaseIterable { case minimal, compact, standard }
enum AutoHidePolicy: Equatable {
    case delayed(TimeInterval)
    case untilExternalClick
}

enum WorkspacePresentation: String, Codable {
    case today, tasks, threads, web
}

enum WorkspaceSelection: Codable, Hashable {
    case today
    case tasks
    case threads
    case web(UUID)
}

extension WorkspaceSelection {
    var presentation: WorkspacePresentation {
        switch self {
        case .today: .today
        case .tasks: .tasks
        case .threads: .threads
        case .web: .web
        }
    }
}

struct TaskItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var isCompleted = false
    var createdAt = Date()
    var todayDate: Date?
    var sortOrder: Int
    var threadID: UUID?
    var parentTaskID: UUID?
    var dueDate: Date?
    var priority: Int?
    // Standalone notes and completion transitions remain in the existing task snapshot.
    // Linked project progress lives in Thread Markdown and is joined by this task's UUID.
    var progressEvents: [ProgressEvent]?

    // Optional additions to the v4 snapshot keep older snapshots readable.
    var planDay: PlanDay?
    var moves: [PlanHistory]?
    var kind: CaptureKind?
    var filed: Bool?
    var isToday: Bool { scheduled == PlanDay() }
}

struct WebItem: Identifiable, Codable, Equatable {
    static let chatGPTID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    static let chatGPT = WebItem(id: chatGPTID, name: "ChatGPT", url: URL(string: "https://chatgpt.com/")!)
    var id = UUID()
    var name: String
    var url: URL
    var autoSleepWhenInactive = false

    private enum CodingKeys: String, CodingKey { case id, name, url, autoSleepWhenInactive }
    init(id: UUID = UUID(), name: String, url: URL, autoSleepWhenInactive: Bool = false) {
        self.id = id; self.name = name; self.url = url; self.autoSleepWhenInactive = autoSleepWhenInactive
    }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        url = try values.decode(URL.self, forKey: .url)
        autoSleepWhenInactive = try values.decodeIfPresent(Bool.self, forKey: .autoSleepWhenInactive) ?? false
    }
}

private struct WorkspaceSnapshot: Codable {
    var side: DockEdge = .right
    var placement: WindowPlacement = .docked(edge: .right)
    var floatingWindow: FloatingWindowState?
    var webHeightRatio: Double?
    var todayHeightRatio: Double?
    var tasksHeightRatio: Double?
    var tasksSize: CGSize?
    var threadsSize: CGSize?
    var threadsHeightRatio: Double?
    var lastThreads = false
    var todayWidth: CGFloat?
    var webSize: CGSize?
    var autoHide = true
    var defaultPage: DefaultPage = .today
    var lastSelection: WorkspaceSelection = .today
    var hoverDelay = 0.35
    var hideUntilExternalClick = false
    var tasks: [TaskItem] = []
    var websites: [WebItem] = []
    var railWidthPreference: RailWidthPreference = .standard
    var showCompletedToday = true
    var chatGPTAutoSleep = false

    private enum CodingKeys: String, CodingKey {
        case side, placement, floatingWindow, webHeightRatio, todayHeightRatio, tasksHeightRatio, tasksSize, threadsSize, threadsHeightRatio, lastThreads, todayWidth, webSize,
             autoHide, defaultPage, lastSelection, hoverDelay, hideUntilExternalClick, tasks, websites, railWidthPreference,
             showCompletedToday, chatGPTAutoSleep
    }
    init() {}
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        side = try values.decodeIfPresent(DockEdge.self, forKey: .side) ?? .right
        placement = try values.decodeIfPresent(WindowPlacement.self, forKey: .placement) ?? .docked(edge: side)
        floatingWindow = try values.decodeIfPresent(FloatingWindowState.self, forKey: .floatingWindow)
        webHeightRatio = try values.decodeIfPresent(Double.self, forKey: .webHeightRatio)
        todayHeightRatio = try values.decodeIfPresent(Double.self, forKey: .todayHeightRatio)
        tasksHeightRatio = try values.decodeIfPresent(Double.self, forKey: .tasksHeightRatio)
        tasksSize = try values.decodeIfPresent(CGSize.self, forKey: .tasksSize)
        threadsSize = try values.decodeIfPresent(CGSize.self, forKey: .threadsSize)
        threadsHeightRatio = try values.decodeIfPresent(Double.self, forKey: .threadsHeightRatio)
        lastThreads = try values.decodeIfPresent(Bool.self, forKey: .lastThreads) ?? false
        todayWidth = try values.decodeIfPresent(CGFloat.self, forKey: .todayWidth)
        webSize = try values.decodeIfPresent(CGSize.self, forKey: .webSize)
        autoHide = try values.decodeIfPresent(Bool.self, forKey: .autoHide) ?? true
        defaultPage = try values.decodeIfPresent(DefaultPage.self, forKey: .defaultPage) ?? .today
        lastSelection = try values.decodeIfPresent(WorkspaceSelection.self, forKey: .lastSelection) ?? .today
        hoverDelay = try values.decodeIfPresent(Double.self, forKey: .hoverDelay) ?? 0.35
        hideUntilExternalClick = try values.decodeIfPresent(Bool.self, forKey: .hideUntilExternalClick) ?? false
        tasks = try values.decodeIfPresent([TaskItem].self, forKey: .tasks) ?? []
        websites = try values.decodeIfPresent([WebItem].self, forKey: .websites) ?? []
        railWidthPreference = try values.decodeIfPresent(RailWidthPreference.self, forKey: .railWidthPreference) ?? .standard
        showCompletedToday = try values.decodeIfPresent(Bool.self, forKey: .showCompletedToday) ?? true
        chatGPTAutoSleep = try values.decodeIfPresent(Bool.self, forKey: .chatGPTAutoSleep) ?? false
    }
}

@MainActor
final class WorkspaceStore: ObservableObject {
    private static let key = "SidePad.workspace.v4"
    @Published private(set) var persistenceError: String?
    @Published var taskError: String?
    var isReadOnly: Bool { persistenceError != nil }
    // Independent keys distinguish "explicitly reset to nil" (JSON null)
    // from "never changed on this version" (inherit the v4 value).
    private enum Preference: String {
        case side, placement, floatingWindow, webHeightRatio, todayHeightRatio, tasksHeightRatio
        case tasksSize, threadsSize, threadsHeightRatio, todayWidth, todayHeight, webSize, autoHide, defaultPage
        case hoverDelay, hideUntilExternalClick, selection, railWidthPreference, showCompletedToday, chatGPTAutoSleep

        var key: String { "SidePad.presentation.workspace." + rawValue }
        func read<T: Decodable>(_ defaults: UserDefaults, fallback: T) -> T {
            guard let data = defaults.data(forKey: key) else { return fallback }
            do { return try JSONDecoder().decode(T.self, from: data) }
            catch { return fallback }
        }
    }

    private func write<T: Encodable & Equatable>(_ key: Preference, _ value: T, _ old: T) {
        guard value != old, !isReadOnly, let bytes = try? JSONEncoder().encode(value) else { return }
        defaults.set(bytes, forKey: key.key)
    }

    @Published var side: DockEdge { didSet { write(.side, side, oldValue) } }
    @Published var placement: WindowPlacement { didSet { write(.placement, placement, oldValue) } }
    @Published var floatingWindow: FloatingWindowState? { didSet { write(.floatingWindow, floatingWindow, oldValue) } }
    @Published var webHeightRatio: Double? { didSet { write(.webHeightRatio, webHeightRatio, oldValue) } }
    @Published var todayHeightRatio: Double? { didSet { write(.todayHeightRatio, todayHeightRatio, oldValue) } }
    @Published var tasksHeightRatio: Double? { didSet { write(.tasksHeightRatio, tasksHeightRatio, oldValue) } }
    @Published var tasksSize: CGSize? { didSet { write(.tasksSize, tasksSize, oldValue) } }
    @Published var threadsSize: CGSize? { didSet { write(.threadsSize, threadsSize, oldValue) } }
    @Published var threadsHeightRatio: Double? { didSet { write(.threadsHeightRatio, threadsHeightRatio, oldValue) } }
    @Published var todayHeight: CGFloat? { didSet { write(.todayHeight, todayHeight, oldValue) } }
    @Published var todayWidth: CGFloat? { didSet { write(.todayWidth, todayWidth, oldValue) } }
    @Published var webSize: CGSize? { didSet { write(.webSize, webSize, oldValue) } }
    @Published var autoHide: Bool { didSet { write(.autoHide, autoHide, oldValue) } }
    @Published var defaultPage: DefaultPage { didSet { write(.defaultPage, defaultPage, oldValue) } }
    @Published var hoverDelay: Double { didSet { write(.hoverDelay, hoverDelay, oldValue) } }
    @Published var hideUntilExternalClick: Bool { didSet { write(.hideUntilExternalClick, hideUntilExternalClick, oldValue) } }
    let didSelect = PassthroughSubject<WorkspaceSelection, Never>()
    @Published var selection: WorkspaceSelection {
        didSet {
            write(.selection, selection, oldValue)
            if selection != oldValue { didSelect.send(selection) }
        }
    }
    @Published var railWidthPreference: RailWidthPreference { didSet { write(.railWidthPreference, railWidthPreference, oldValue) } }
    @Published var showCompletedToday: Bool { didSet { write(.showCompletedToday, showCompletedToday, oldValue) } }
    @Published var chatGPTAutoSleep: Bool { didSet { write(.chatGPTAutoSleep, chatGPTAutoSleep, oldValue) } }
    @Published private(set) var tasks: [TaskItem] {
        didSet { cachedOverview = nil; cachedDay = nil }
    }
    private var cachedOverview: TaskOverview?
    private var cachedDay: (day: PlanDay, scope: TaskScope, moves: [PlanHistory])?
    @Published private(set) var websites: [WebItem]
    @Published var draggedTaskID: UUID? = nil
    @Published var hoveredTaskSection: Bool? = nil
    @Published var hoveredTaskID: UUID? = nil
    @Published private(set) var currentDay = Calendar.current.startOfDay(for: Date())
    private var midnightTimer: Timer?
    private var lifecycle = Set<AnyCancellable>()
    @Published private(set) var today = PlanDay()
    @Published var selectedDay: PlanDay?
    var displayedDay: PlanDay { selectedDay ?? today }
    var defaultCaptureDay: PlanDay { selection == .today ? displayedDay : today }
    var editingDay: PlanDay?
    var draftingDay: PlanDay?
    // Session only. A navigation can unmount an editor without a blur event.
    var titleDrafts: [UUID: String] = [:]


    lazy var documents: DocumentLibrary = {
        let demo = Bundle.main.object(forInfoDictionaryKey: "SidePadDemo") as? Bool == true
        let isApp = defaults === UserDefaults.standard && !demo
        let root: URL
        if isApp {
            root = ThreadStore.defaultDirectory.deletingLastPathComponent().appendingPathComponent("Workspace-v1")
        } else if demo {
            root = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Demo Workspace-v1")
        } else {
            root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("SidePad-test-" + UUID().uuidString)
        }
        return DocumentLibrary(directory: root, allowConnection: isApp)
    }()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        persistedData = defaults.data(forKey: Self.key)
        let snapshot: WorkspaceSnapshot
        if let data = persistedData {
            do {
                let decoded = try JSONDecoder().decode(WorkspaceSnapshot.self, from: data)
                try Self.validateTasks(decoded.tasks)
                snapshot = decoded
            } catch {
                snapshot = WorkspaceSnapshot()
                persistenceError = "Task storage could not be read. The original SidePad.workspace.v4 data is preserved. Quit SidePad and restore a valid preferences backup before reopening."
            }
        } else {
            snapshot = WorkspaceSnapshot()
            if defaults.object(forKey: Self.key) != nil {
                persistenceError = "Task storage could not be read. The original SidePad.workspace.v4 data is preserved. Quit SidePad and restore a valid preferences backup before reopening."
            }
        }
        let restoredPlacement = Preference.placement.read(defaults, fallback: snapshot.placement)
        placement = restoredPlacement
        if case let .docked(edge) = restoredPlacement { side = edge }
        else { side = Preference.side.read(defaults, fallback: snapshot.side) }
        floatingWindow = Preference.floatingWindow.read(defaults, fallback: snapshot.floatingWindow)
        webHeightRatio = Preference.webHeightRatio.read(defaults, fallback: snapshot.webHeightRatio).map {
            min(Double(WindowGeometry.maximumWebHeightRatio),
                max(Double(WindowGeometry.minimumWebHeightRatio), $0))
        }
        todayHeightRatio = Preference.todayHeightRatio.read(defaults, fallback: snapshot.todayHeightRatio)
        tasksHeightRatio = Preference.tasksHeightRatio.read(defaults, fallback: snapshot.tasksHeightRatio)
        tasksSize = Preference.tasksSize.read(defaults, fallback: snapshot.tasksSize)
        threadsSize = Preference.threadsSize.read(defaults, fallback: snapshot.threadsSize)
        threadsHeightRatio = Preference.threadsHeightRatio.read(defaults, fallback: snapshot.threadsHeightRatio)
        todayHeight = Preference.todayHeight.read(defaults, fallback: nil)
        todayWidth = Preference.todayWidth.read(defaults, fallback: snapshot.todayWidth)
        webSize = Preference.webSize.read(defaults, fallback: snapshot.webSize)
        autoHide = Preference.autoHide.read(defaults, fallback: snapshot.autoHide)
        let launchPage = Preference.defaultPage.read(defaults, fallback: snapshot.defaultPage)
        defaultPage = launchPage
        hoverDelay = min(1.5, max(0, Preference.hoverDelay.read(defaults, fallback: snapshot.hoverDelay)))
        hideUntilExternalClick = Preference.hideUntilExternalClick.read(defaults, fallback: snapshot.hideUntilExternalClick)
        // Freeze the local interpretation of legacy instants on first load.
        tasks = Self.withPlanDays(snapshot.tasks)
        websites = snapshot.websites.filter { $0.id != WebItem.chatGPTID }
        railWidthPreference = Preference.railWidthPreference.read(defaults, fallback: snapshot.railWidthPreference)
        showCompletedToday = Preference.showCompletedToday.read(defaults, fallback: snapshot.showCompletedToday)
        chatGPTAutoSleep = Preference.chatGPTAutoSleep.read(defaults, fallback: snapshot.chatGPTAutoSleep)
        let restored = Preference.selection.read(defaults,
            fallback: snapshot.lastThreads ? .threads : snapshot.lastSelection)
        if launchPage == .lastOpened,
           case let .web(id) = restored,
           id != WebItem.chatGPTID && !snapshot.websites.contains(where: { $0.id == id }) {
            selection = .today
        } else {
            selection = launchPage == .today ? .today : restored
        }
        if tasks != snapshot.tasks, let original = persistedData, defaults.data(forKey: Self.key) == original {
            if defaults.data(forKey: Self.scheduleBackup) == nil {
                defaults.set(original, forKey: Self.scheduleBackup)
            }
            // Add just the missing field to the raw JSON so unrecognized keys
            // and last selection survive an upgrade even when launch uses Today.
            if var root = try? JSONSerialization.jsonObject(with: original) as? [String: Any],
               var rawTasks = root["tasks"] as? [[String: Any]], rawTasks.count == tasks.count {
                for i in rawTasks.indices {
                    if let day = tasks[i].planDay { rawTasks[i]["planDay"] = day.id }
                }
                root["tasks"] = rawTasks
                if let data = try? JSONSerialization.data(withJSONObject: root),
                   let check = try? JSONDecoder().decode(WorkspaceSnapshot.self, from: data), check.tasks == tasks {
                    defaults.set(data, forKey: Self.key)
                    persistedData = data
                }
            }
        }
        for event in [NSNotification.Name.NSSystemTimeZoneDidChange, .NSCalendarDayChanged,
                      .NSSystemClockDidChange, NSApplication.didBecomeActiveNotification] {
            monitor(event, on: .default)
        }
        monitor(NSWorkspace.didWakeNotification, on: NSWorkspace.shared.notificationCenter)
        scheduleDayChange()
    }

    static func withPlanDays(_ records: [TaskItem]) -> [TaskItem] {
        records.map { original in
            var item = original
            if item.planDay == nil { item.planDay = original.scheduled }
            return item
        }
    }

    static let scheduleBackup = "SidePad.workspace.v4.before-plan-days-v1"

    private func monitor(_ event: Notification.Name, on center: NotificationCenter) {
        center.publisher(for: event).receive(on: RunLoop.main).sink { [weak self] _ in
            self?.refreshClock()
        }.store(in: &lifecycle)
    }

    /// Explicit navigation to Today clears the date picker. Reattachment and
    /// window reveal intentionally leave the selected day and editor alone.
    @discardableResult
    func navigate(to target: WorkspaceSelection, composing: Bool) -> Bool {
        guard !composing, documents.flushAll() else { return false }
        if target == .today && selectedDay != nil { selectedDay = nil }
        if selection != target { selection = target }
        return true
    }

    func refreshClock(now: Date = Date(), zone: TimeZone = .current) {
        let newDay = PlanDay(now, zone: zone)
        if newDay != today {
            if selectedDay == nil && (editingDay == today || draftingDay == today) { selectedDay = today }
            today = newDay
        }
        currentDay = Calendar.current.startOfDay(for: now)
        scheduleDayChange()
    }

    deinit { midnightTimer?.invalidate() }

    let defaults: UserDefaults
    private var persistedData: Data?

    /// A second app instance or external preferences edit must not be overwritten by stale tasks.
    func verifyPersistence() throws {
        guard !isReadOnly else { throw TaskLinkError.invalid(persistenceError ?? "Task storage is read-only.") }
        guard defaults.data(forKey: Self.key) == persistedData,
              persistedData != nil || defaults.object(forKey: Self.key) == nil else {
            throw TaskLinkError.invalid("Task storage changed in another instance. Reopen SidePad to load the latest saved tasks.")
        }
    }

    private func scheduleDayChange() {
        midnightTimer?.invalidate()
        guard let midnight = Calendar.current.nextDate(after: Date(), matching: DateComponents(hour: 0, minute: 0),
                                                       matchingPolicy: .nextTime) else { return }
        let timer = Timer(timeInterval: max(1, midnight.timeIntervalSinceNow), repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshClock()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        midnightTimer = timer
    }

    // Publish only after the entire write succeeds. A failed add/edit must
    // neither navigate away nor leak uncommitted changes to other observers.
    private func persist(tasks: [TaskItem], websites: [WebItem]) throws {
        do { try verifyPersistence() }
        catch { persistenceError = error.localizedDescription; throw error }
        let clampedWebHeight = webHeightRatio.map {
            min(Double(WindowGeometry.maximumWebHeightRatio),
                max(Double(WindowGeometry.minimumWebHeightRatio), $0))
        }
        var snapshot = WorkspaceSnapshot()
        snapshot.side = side
        snapshot.placement = placement
        snapshot.floatingWindow = floatingWindow
        snapshot.webHeightRatio = clampedWebHeight
        snapshot.todayHeightRatio = todayHeightRatio
        snapshot.tasksHeightRatio = tasksHeightRatio
        snapshot.tasksSize = tasksSize
        snapshot.threadsSize = threadsSize
        snapshot.threadsHeightRatio = threadsHeightRatio
        snapshot.todayWidth = todayWidth
        snapshot.webSize = webSize
        snapshot.autoHide = autoHide
        snapshot.defaultPage = defaultPage
        // Older SidePad builds must still decode their task snapshot after using Threads.
        snapshot.lastSelection = selection == .threads ? .tasks : selection
        snapshot.lastThreads = selection == .threads
        snapshot.hoverDelay = hoverDelay
        snapshot.hideUntilExternalClick = hideUntilExternalClick
        snapshot.tasks = tasks
        snapshot.websites = websites
        snapshot.railWidthPreference = railWidthPreference
        snapshot.showCompletedToday = showCompletedToday
        snapshot.chatGPTAutoSleep = chatGPTAutoSleep
        do {
            let data = try JSONEncoder().encode(snapshot)
            defaults.set(data, forKey: Self.key)
            guard defaults.data(forKey: Self.key) == data else {
                throw TaskLinkError.invalid("The workspace could not be saved. Reopen SidePad and try again.")
            }
            persistedData = data
        } catch {
            let message = "Could not save the workspace. Reopen SidePad to check the last saved version."
            persistenceError = message
            throw TaskLinkError.invalid(message)
        }
    }

    @discardableResult
    private func commitTasks(_ items: [TaskItem]) -> Bool {
        do { try replaceTasks(items); taskError = nil; return true }
        catch { taskError = error.localizedDescription; return false }
    }

    private func commitSites(_ items: [WebItem]) -> String? {
        do {
            try persist(tasks: tasks, websites: items)
            websites = items
            return nil
        } catch { return error.localizedDescription }
    }

    var webItems: [WebItem] {
        var chatGPT = WebItem.chatGPT
        chatGPT.autoSleepWhenInactive = chatGPTAutoSleep
        return [chatGPT] + websites
    }
    func webItem(id: UUID) -> WebItem? { webItems.first { $0.id == id } }
    var activeWebsiteTitle: String { Self.websiteTitle(selection, websites: websites) }
    static func websiteTitle(_ selection: WorkspaceSelection, websites: [WebItem]) -> String {
        guard case let .web(id) = selection,
              let item = id == WebItem.chatGPTID ? WebItem.chatGPT : websites.first(where: { $0.id == id }) else { return "Web" }
        let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        if let host = item.url.host, !host.isEmpty { return host }
        return "Web"
    }
    var autoHidePolicy: AutoHidePolicy {
        hideUntilExternalClick ? .untilExternalClick : .delayed(hoverDelay)
    }
    func heightRatio(for presentation: WorkspacePresentation) -> Double? {
        switch presentation {
        case .today: todayHeightRatio
        case .tasks: tasksHeightRatio
        case .threads: threadsHeightRatio
        case .web: webHeightRatio
        }
    }
    func size(for presentation: WorkspacePresentation) -> CGSize? {
        switch presentation {
        case .today: todayWidth == nil && todayHeight == nil ? nil
            : CGSize(width: todayWidth ?? WindowGeometry.todayWidth, height: todayHeight ?? 0)
        case .tasks: tasksSize
        case .threads: threadsSize
        case .web: webSize
        }
    }
    func rememberResize(width: CGFloat?, height: CGFloat?, for page: WorkspacePresentation) {
        if page == .today {
            if let width { todayWidth = width }
            if let height { todayHeight = height }
            return
        }
        // Use the preferred width before fitting to the current display.
        // A zero height keeps the automatic height or earlier height ratio.
        let prior = size(for: page)
        let defaultWidth = page == .tasks ? todayWidth ?? WindowGeometry.todayWidth : WindowGeometry.dockWidth
        setSize(CGSize(width: width ?? prior?.width ?? defaultWidth, height: height ?? prior?.height ?? 0), for: page)
    }

    func setSize(_ size: CGSize, for presentation: WorkspacePresentation) {
        guard size.width.isFinite, size.width > 0 else { return }
        if presentation == .today {
            if todayWidth != size.width { todayWidth = size.width }
            if size.height.isFinite, size.height > 0, todayHeight != size.height { todayHeight = size.height }
            return
        }
        guard size != self.size(for: presentation) else { return }
        guard size.height.isFinite, size.height >= 0 else { return }
        switch presentation {
        case .today: break
        case .tasks: tasksSize = size
        case .threads: threadsSize = size
        case .web: webSize = size
        }
    }
    func setHeightRatio(_ ratio: Double, for presentation: WorkspacePresentation) {
        let clamped = min(1, max(0.25, ratio))
        switch presentation {
        case .today: todayHeightRatio = clamped
        case .tasks: tasksHeightRatio = clamped
        case .threads: threadsHeightRatio = clamped
        case .web: webHeightRatio = min(Double(WindowGeometry.maximumWebHeightRatio),
                                     max(Double(WindowGeometry.minimumWebHeightRatio), clamped))
        }
    }
    func setAutoSleep(_ id: UUID, enabled: Bool) {
        guard !isReadOnly else { return }
        if id == WebItem.chatGPTID { chatGPTAutoSleep = enabled; return }
        guard let index = websites.firstIndex(where: { $0.id == id }) else { return }
        var items = websites
        items[index].autoSleepWhenInactive = enabled
        _ = commitSites(items)
    }

    var overview: TaskOverview {
        if let cachedOverview, cachedOverview.day == today { return cachedOverview }
        let projection = TaskOverview(records: tasks, day: today)
        cachedOverview = projection
        return projection
    }

    var dayPlan: (day: PlanDay, scope: TaskScope, moves: [PlanHistory]) {
        let day = displayedDay
        if let cachedDay, cachedDay.day == day { return cachedDay }
        let moves = tasks.compactMap(\.moves).flatMap { $0.filter { $0.from == day } }
        let plan = (day, TaskScope(tasks, on: day), moves)
        cachedDay = plan
        return plan
    }

    var todayTasks: [TaskItem] { overview.today }
    var todayPageTasks: [TaskItem] { dayPlan.scope.visible(showCompleted: showCompletedToday) }
    var inboxTasks: [TaskItem] { overview.inbox }
    var otherPlans: [TaskItem] { overview.other }
    var retainedNotes: [TaskItem] { overview.notes }
    var completedTasks: [TaskItem] { overview.completed }

    @discardableResult
    func addTask(_ title: String, toToday: Bool) -> Bool {
        capture(title, kind: .task, day: toToday ? today : nil)
    }

    @discardableResult
    func capture(_ title: String, kind: CaptureKind, day: PlanDay? = nil) -> Bool {
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isReadOnly, !value.isEmpty else { return false }
        var item = TaskItem(title: value, sortOrder: nextOrder(), kind: kind == .task ? nil : kind)
        item.schedule(day)
        return commitTasks(tasks + [item])
    }

    @discardableResult
    func updateTask(_ id: UUID, title: String) -> Bool {
        guard !isReadOnly else { return false }
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, let index = tasks.firstIndex(where: { $0.id == id }) else { return false }
        var updated = tasks
        updated[index].title = value
        return commitTasks(updated)
    }

    weak var taskUndo: UndoManager?
    // Undo can vacate a sort order which is still reserved by Redo.
    private var reservedOrder = -1

    // Only reverse the fields owned by a placement. Never restore an old
    // collection over newer titles, project links, progress or other tasks.
    private struct Placement: Equatable {
        let day: PlanDay?
        let legacy: Date?
        let filed: Bool?
        let moves: [PlanHistory]?
        let order: Int

        init(_ item: TaskItem) {
            day = item.planDay
            legacy = item.todayDate
            filed = item.filed
            moves = item.moves
            order = item.sortOrder
        }

        func apply(to item: inout TaskItem) {
            item.planDay = day
            item.todayDate = legacy
            item.filed = filed
            item.moves = moves
            item.sortOrder = order
        }
    }

    @discardableResult
    private func commitPlacement(_ updated: [TaskItem]) -> Bool {
        let changes = zip(tasks, updated).compactMap { old, new -> (UUID, Placement, Placement)? in
            let from = Placement(old), to = Placement(new)
            return from == to ? nil : (old.id, from, to)
        }
        guard commitTasks(updated) else { return false }
        guard !changes.isEmpty, let taskUndo else { return true }
        for (_, from, to) in changes {
            reservedOrder = max(reservedOrder, from.order, to.order)
        }
        taskUndo.registerUndo(withTarget: self) { store in
            var restored = store.tasks
            let indices = Dictionary(uniqueKeysWithValues: restored.indices.map { (restored[$0].id, $0) })
            for (id, from, to) in changes {
                guard let index = indices[id], Placement(restored[index]) == to else { return }
                from.apply(to: &restored[index])
            }
            store.commitPlacement(restored)
        }
        return true
    }

    func toggleCompleted(_ id: UUID) {
        guard !isReadOnly, let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        var updated = tasks
        guard updated[index].isAction else { return }
        updated[index].isCompleted.toggle()
        let item = updated[index]
        let event = ProgressEvent(summary: item.isCompleted ? "Task completed" : "Task reopened", source: .taskChange,
            taskID: item.id, taskTitle: item.title, taskCompleted: item.isCompleted)
        updated[index].progressEvents = (item.progressEvents ?? []) + [event]
        do {
            try replaceTasks(updated)
            taskError = nil
            let completed = item.isCompleted
            taskUndo?.registerUndo(withTarget: self) { store in
                guard store.tasks.first(where: { $0.id == id })?.isCompleted == completed else { return }
                store.toggleCompleted(id)
            }
        }
        catch { taskError = "Task change was not saved: \(error.localizedDescription)" }
    }

    func setToday(_ id: UUID, _ enabled: Bool) {
        guard !isReadOnly else { return }
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        if !tasks[index].isCompleted { placeTask(id, inToday: enabled); return }
        schedule(id, on: enabled ? today : nil)
    }

    func schedule(_ id: UUID, on day: PlanDay?) {
        guard !isReadOnly, let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        var updated = tasks
        updated[index].schedule(day)
        updated[index].filed = nil
        updated[index].sortOrder = nextOrder()
        commitPlacement(updated)
    }

    func classify(_ id: UUID, as kind: CaptureKind, retain: Bool = false) throws {
        guard let index = tasks.firstIndex(where: { $0.id == id }), !tasks[index].isCompleted,
              !retain || (kind != .task && tasks[index].threadID == nil) else {
            throw TaskLinkError.invalid("This item cannot be filed as a standalone note.")
        }
        var updated = tasks
        updated[index].kind = kind == .task ? nil : kind
        updated[index].filed = retain ? true : nil
        if retain { updated[index].schedule(nil) }
        try replaceTasks(updated)
    }

    func deleteTask(_ id: UUID) { removeTasks(where: { $0.id == id }) }

    func clearCompleted() { removeTasks(where: { $0.isAction && $0.isCompleted }) }

    private func removeTasks(where predicate: (TaskItem) -> Bool) {
        guard !isReadOnly else { return }
        let original = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        var remaining = tasks.filter { !predicate($0) }
        let keptIDs = Set(remaining.map(\.id))
        for index in remaining.indices {
            var parent = remaining[index].parentTaskID
            var visited = Set<UUID>()
            while let id = parent, !keptIDs.contains(id), visited.insert(id).inserted {
                parent = original[id]?.parentTaskID
            }
            remaining[index].parentTaskID = parent.flatMap { keptIDs.contains($0) ? $0 : nil }
        }
        commitTasks(remaining)
    }

    /// Threads uses the existing canonical task snapshot, including its ordering/completion fields.
    func replaceTasks(_ records: [TaskItem]) throws {
        try Self.validateTasks(records)
        try persist(tasks: records, websites: websites)
        if !titleDrafts.isEmpty {
            let ids = Set(records.map(\.id))
            titleDrafts = titleDrafts.filter { ids.contains($0.key) }
        }
        tasks = records
    }

    static func validateTasks(_ records: [TaskItem]) throws {
        guard Set(records.map(\.id)).count == records.count else { throw TaskLinkError.invalid("Duplicate task ID.") }
        let byID = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
        var checked = Set<UUID>()
        var eventIDs = Set<UUID>()
        for record in records {
            guard record.todayDate?.timeIntervalSinceReferenceDate.isFinite != false,
                  !record.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  record.priority.map({ (0...3).contains($0) }) ?? true,
                  record.dueDate.map({ $0.timeIntervalSince1970.isFinite }) ?? true else {
                throw TaskLinkError.invalid("Invalid task title, priority, or date.")
            }
            let events = record.progressEvents ?? []
            try ProgressEvent.validate(events)
            guard events.allSatisfy({ $0.taskID == record.id && eventIDs.insert($0.id).inserted }) else {
                throw TaskLinkError.invalid("Task progress must reference its owner and use unique event IDs.")
            }
            var path = Set<UUID>()
            var current: UUID? = record.id
            while let id = current, !checked.contains(id) {
                guard path.insert(id).inserted, let item = byID[id] else {
                    throw TaskLinkError.invalid("A subtask needs an existing parent in the same Thread; cycles are not allowed.")
                }
                if let parentID = item.parentTaskID {
                    guard let parent = byID[parentID], parent.threadID == item.threadID else {
                        throw TaskLinkError.invalid("A subtask needs an existing parent in the same Thread.")
                    }
                }
                current = item.parentTaskID
            }
            checked.formUnion(path)
        }
    }

    func linkTask(_ id: UUID, to threadID: UUID?, parentTaskID: UUID? = nil) throws {
        try replaceTasks(tasksLinking(id, to: threadID, parentTaskID: parentTaskID))
    }

    func tasksLinking(_ id: UUID, to threadID: UUID?, parentTaskID: UUID?) throws -> [TaskItem] {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { throw TaskLinkError.invalid("Task no longer exists.") }
        var updated = tasks
        updated[index].threadID = threadID
        if threadID == nil { updated[index].filed = nil }
        updated[index].parentTaskID = parentTaskID
        let children = Dictionary(grouping: tasks, by: \.parentTaskID)
        var descendants: Set<UUID> = [id]
        var pending = [id]
        while let current = pending.popLast() {
            for child in children[current] ?? [] {
                if descendants.insert(child.id).inserted { pending.append(child.id) }
            }
        }
        for index in updated.indices where descendants.contains(updated[index].id) { updated[index].threadID = threadID }
        return updated
    }

    func editTask(_ id: UUID, threadID: UUID?, parentTaskID: UUID?, dueDate: Date?, priority: Int?, title: String? = nil) throws {
        var updated = try tasksLinking(id, to: threadID, parentTaskID: parentTaskID)
        guard let index = updated.firstIndex(where: { $0.id == id }) else { throw TaskLinkError.invalid("Task no longer exists.") }
        if let title { updated[index].title = title.trimmingCharacters(in: .whitespacesAndNewlines) }
        updated[index].dueDate = dueDate
        updated[index].priority = priority == 0 ? nil : priority
        try replaceTasks(updated)
    }

    func updateTaskDetails(_ id: UUID, dueDate: Date?, priority: Int?) throws {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { throw TaskLinkError.invalid("Task no longer exists.") }
        var updated = tasks
        updated[index].dueDate = dueDate
        updated[index].priority = priority == 0 ? nil : priority
        try replaceTasks(updated)
    }

    func canPlaceTask(_ id: UUID, inToday: Bool, relativeTo targetID: UUID?) -> Bool {
        guard !isReadOnly, targetID != id, tasks.contains(where: { $0.id == id && !$0.isCompleted }) else { return false }
        guard let targetID else { return true }
        return (inToday ? todayTasks : inboxTasks).contains { $0.id == targetID }
    }

    /// The same ordering path serves drag placement and the existing move menu.
    @discardableResult
    func placeTask(_ id: UUID, inToday: Bool, relativeTo targetID: UUID? = nil) -> Bool {
        guard canPlaceTask(id, inToday: inToday, relativeTo: targetID) else { return false }
        let current = inToday ? todayTasks : inboxTasks
        let sourceIndex = current.firstIndex(where: { $0.id == id })
        var ordered = current.map(\.id).filter { $0 != id }
        if let targetID, let targetIndex = ordered.firstIndex(of: targetID) {
            let after = sourceIndex.map { $0 < (current.firstIndex(where: { $0.id == targetID }) ?? 0) } ?? false
            ordered.insert(id, at: targetIndex + (after ? 1 : 0))
        } else {
            ordered.append(id)
        }
        let start = nextOrder()
        var updated = tasks
        guard let index = updated.firstIndex(where: { $0.id == id }) else { return false }
        updated[index].schedule(inToday ? today : nil)
        updated[index].filed = nil
        // Use fresh global orders so every section remains stable after a move or restart.
        let orders = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($0.element, start + $0.offset) })
        for index in updated.indices {
            if let order = orders[updated[index].id] { updated[index].sortOrder = order }
        }
        draggedTaskID = nil
        hoveredTaskSection = nil
        hoveredTaskID = nil
        return commitPlacement(updated)
    }

    func moveTask(_ id: UUID, by offset: Int) {
        guard !isReadOnly, let item = tasks.first(where: { $0.id == id }) else { return }
        let section = item.isCompleted ? completedTasks : (item.scheduled == nil ? inboxTasks :
            tasks.filter { !$0.isCompleted && $0.scheduled == item.scheduled }.sorted { $0.sortOrder < $1.sortOrder })
        guard let source = section.firstIndex(where: { $0.id == id }),
              section.indices.contains(source + offset) else { return }
        if !item.isCompleted && (item.scheduled == nil || item.isToday) {
            placeTask(id, inToday: item.isToday, relativeTo: section[source + offset].id)
        } else {
            let otherID = section[source + offset].id
            guard let first = tasks.firstIndex(where: { $0.id == id }),
                  let second = tasks.firstIndex(where: { $0.id == otherID }) else { return }
            var updated = tasks
            updated[first].sortOrder = tasks[second].sortOrder
            updated[second].sortOrder = tasks[first].sortOrder
            commitPlacement(updated)
        }
    }

    func addWebsite(name: String, urlText: String) -> String? {
        guard let item = WebsiteDraft(name: name, address: urlText).item else { return WebsiteDraft.invalid }
        guard documents.flushAll() else { return "Save your note before opening a website." }
        if let error = commitSites(websites + [item]) { return error }
        selection = .web(item.id)
        return nil
    }

    func updateWebsite(_ id: UUID, name: String, urlText: String) -> String? {
        guard let index = websites.firstIndex(where: { $0.id == id }) else { return "Website no longer exists." }
        guard var item = WebsiteDraft(name: name, address: urlText).item else { return WebsiteDraft.invalid }
        item.id = id
        item.autoSleepWhenInactive = websites[index].autoSleepWhenInactive
        var updated = websites
        updated[index] = item
        return commitSites(updated)
    }

    @discardableResult
    func deleteWebsite(_ id: UUID) -> Bool {
        guard websites.contains(where: { $0.id == id }),
              commitSites(websites.filter { $0.id != id }) == nil else { return false }
        if selection == .web(id) { selection = .today }
        return true
    }

    private func nextOrder() -> Int { max(reservedOrder, tasks.lazy.map(\.sortOrder).max() ?? -1) + 1 }
}
