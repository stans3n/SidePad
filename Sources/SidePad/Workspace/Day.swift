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
