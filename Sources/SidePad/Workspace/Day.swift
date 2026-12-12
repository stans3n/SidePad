import Foundation

/// A Gregorian wall-calendar day. Its identity never depends on the current
/// locale, preferred calendar, UTC offset, or a midnight Date crossing DST.
struct PlanDay: Hashable, Codable, Comparable, Identifiable {
    let id: String
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.id < rhs.id }

    private static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    init(_ instant: Date = Date(), zone: TimeZone = .current) {
        let parts = Self.calendar(zone).dateComponents([.year, .month, .day], from: instant)
        id = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    init?(id: String) {
        self.id = id
        guard id.utf8.count == 10, let date = date(in: .gmt), Self(date, zone: .gmt).id == id else { return nil }
    }

    func date(in zone: TimeZone) -> Date? {
        let parts = id.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...9999).contains(parts[0]) else { return nil }
        return Self.calendar(zone).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    var localNoon: Date { date(in: .current) ?? Date() }
    func adding(_ days: Int) -> PlanDay {
        guard let date = date(in: .gmt), let next = Self.calendar(.gmt).date(byAdding: .day, value: days, to: date) else { return self }
        let result = PlanDay(next, zone: .gmt)
        return PlanDay(id: result.id) ?? self
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let valid = Self(id: raw) else { throw TaskLinkError.invalid("Invalid scheduled date.") }
        self = valid
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(id)
    }
}

enum CaptureKind: String, Codable, CaseIterable {
    case task = "Task", note = "Note", idea = "Idea", link = "Link", unclassified = "Unsorted"
    var icon: String {
        switch self {
        case .task: "circle"
        case .note: "note.text"
        case .idea: "lightbulb"
        case .link: "link"
        case .unclassified: "tray"
        }
    }
}

struct PlanHistory: Codable, Equatable, Identifiable {
    var id = UUID()
    let from: PlanDay
    let to: PlanDay?
    let title: String
    var changedAt = Date()
}

extension TaskItem {
    var isAction: Bool { kind == nil || kind == .task }
    var scheduled: PlanDay? { planDay ?? todayDate.map { PlanDay($0) } }

    mutating func schedule(_ target: PlanDay?) {
        if let previous = scheduled, previous != target {
            moves = (moves ?? []) + [PlanHistory(from: previous, to: target, title: title)]
        }
        planDay = target
        todayDate = target?.localNoon
        if target != nil { filed = nil }
    }
}

extension PlanDay {
    func relativeTitle(today: PlanDay) -> String? {
        if self == today { return tr("Today") }
        if self == today.adding(1) { return tr("Tomorrow") }
        if self == today.adding(-1) { return tr("Yesterday") }
        return nil
    }

    func destinationLabel(today: PlanDay) -> String {
        let crossYear = id.prefix(4) != today.id.prefix(4)
        let format = Date.FormatStyle(locale: Localization.shared.locale, calendar: Calendar(identifier: .gregorian))
            .month(.abbreviated).day()
        let value = localNoon.formatted(crossYear ? format.year() : format)
        return relativeTitle(today: today).map { $0 + " · " + value } ?? value
    }
}

enum CaptureDestination: Hashable {
    case day(PlanDay), inbox
    var date: PlanDay? {
        if case let .day(day) = self { return day }
        return nil
    }
    func label(today: PlanDay) -> String { date?.destinationLabel(today: today) ?? tr("Inbox") }

    func options(initial: PlanDay, today: PlanDay) -> [(Self, String)] {
        var seen = Set<Self>()
        return [Self.day(initial), .day(today), self, .inbox].filter { seen.insert($0).inserted }
            .map { ($0, $0.label(today: today)) }
    }
}

/// Count actions before applying visibility. Non-action captures remain readable.
struct TaskScope {
    let records: [TaskItem]
    let remaining: Int
    let completed: Int
    var total: Int { remaining + completed }
    var status: String? {
        guard total > 0 else { return nil }
        return remaining == 0 ? tr("All done") : tr("{0} remaining", remaining)
    }

    init(_ all: [TaskItem], on day: PlanDay? = nil) {
        records = day.map { target in all.filter { $0.scheduled == target } } ?? all
        var open = 0, done = 0
        for item in records where item.isAction {
            if item.isCompleted { done += 1 } else { open += 1 }
        }
        remaining = open
        completed = done
    }

    func visible(showCompleted: Bool) -> [TaskItem] {
        records.filter { showCompleted || !$0.isAction || !$0.isCompleted }.sorted {
            if $0.isCompleted != $1.isCompleted { return !$0.isCompleted }
            return $0.sortOrder < $1.sortOrder
        }
    }
}

/// Derived lists are reused while adjusting presentation preferences. Their
/// lifetime is bounded by the next task edit or change of local day.
struct TaskOverview {
    let day: PlanDay
    let scope: TaskScope
    private(set) var today = [TaskItem]()
    private(set) var inbox = [TaskItem]()
    private(set) var other = [TaskItem]()
    private(set) var notes = [TaskItem]()
    private(set) var completed = [TaskItem]()

    init(records: [TaskItem], day: PlanDay) {
        self.day = day
        scope = TaskScope(records)
        for record in records {
            if record.isCompleted && record.isAction {
                completed.append(record)
            } else if let scheduled = record.scheduled {
                if scheduled == day { today.append(record) } else { other.append(record) }
            } else if record.filed != true {
                inbox.append(record)
            } else if record.threadID == nil {
                notes.append(record)
            }
        }
        today.sort { $0.sortOrder < $1.sortOrder }
        inbox.sort { $0.sortOrder < $1.sortOrder }
        completed.sort { $0.sortOrder < $1.sortOrder }
        other.sort { ($0.scheduled!, $0.sortOrder) < ($1.scheduled!, $1.sortOrder) }
    }
}
