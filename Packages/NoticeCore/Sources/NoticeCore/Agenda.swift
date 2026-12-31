import Foundation

/// 하루 일정에 나오는 한 줄. 안내문 항목이거나 휴대폰 캘린더 일정이다.
public enum AgendaEntry: Hashable, Sendable {
    case item(ChecklistItem, noticeID: UUID, noticeTitle: String)
    case external(ExternalEvent)

    var sortKey: Date {
        switch self {
        case .item(let item, _, _): item.date ?? .distantFuture
        case .external(let event): event.start
        }
    }
}

public struct Agenda: Sendable {
    public var notices: [Notice]
    public var events: [ExternalEvent]
    public var calendar: Calendar

    /// 안내문에서 캘린더로 보낸 일정은 두 번 보이지 않도록 뺀다.
    public init(notices: [Notice], events: [ExternalEvent], calendar: Calendar) {
        let linked = Set(notices.flatMap(\.items).compactMap(\.calendarEventID))
        self.notices = notices
        self.events = events.filter { !linked.contains($0.id) }
        self.calendar = calendar
    }

    public func entries(on day: Date) -> [AgendaEntry] {
        let items = notices.flatMap { notice in
            notice.items.filter { $0.occurs(on: day, calendar: calendar) }
                .map { AgendaEntry.item($0, noticeID: notice.id, noticeTitle: notice.title) }
        }
        return (items + events.filter { $0.occurs(on: day, calendar: calendar) }.map(AgendaEntry.external))
            .sorted { $0.sortKey < $1.sortKey }
    }

    /// 아직 안 끝낸 제출 기한. 지난 것과 앞으로 `days`일 안의 것을 날짜순으로.
    public func openDeadlines(now: Date, within days: Int = 14) -> (overdue: [AgendaEntry], upcoming: [AgendaEntry]) {
        let limit = calendar.date(byAdding: .day, value: days + 1, to: calendar.startOfDay(for: now))!
        var overdue: [AgendaEntry] = [], upcoming: [AgendaEntry] = []
        for notice in notices {
            for item in notice.items where item.kind == .deadline && !item.isDone {
                guard let date = item.date, let expiry = item.expiry(calendar: calendar) else { continue }
                let entry = AgendaEntry.item(item, noticeID: notice.id, noticeTitle: notice.title)
                if expiry <= now { overdue.append(entry) } else if date < limit { upcoming.append(entry) }
            }
        }
        return (overdue.sorted { $0.sortKey < $1.sortKey }, upcoming.sorted { $0.sortKey < $1.sortKey })
    }

    /// 시간이 정해진 항목과 겹치는 캘린더 일정. 끝나는 시각이 없으면 한 시간으로 본다.
    public func conflicts(with item: ChecklistItem) -> [ExternalEvent] {
        guard item.kind == .event, item.hasTime, let start = item.date else { return [] }
        let end = item.endDate ?? start.addingTimeInterval(3600)
        return events.filter { !$0.isAllDay && $0.id != item.calendarEventID && $0.start < end && $0.end > start }
    }

    /// 아침에 보내는 하루 요약. 알릴 일이 없으면 nil.
    public func briefing(for day: Date) -> String? {
        var lines: [String] = []
        for entry in entries(on: day) {
            switch entry {
            case .item(let item, let noticeID, _):
                guard !item.isDone else { continue }
                let time = item.hasTime ? KoreanFormat.time(item.date!, calendar: calendar) + " " : ""
                var line = item.kind == .deadline ? "오늘까지: \(item.title)" : time + item.title
                if item.kind == .event, let supplies = supplies(in: noticeID) { line += " (준비물: \(supplies))" }
                lines.append(line)
            case .external(let event):
                lines.append((event.isAllDay ? "" : KoreanFormat.time(event.start, calendar: calendar) + " ") + event.title)
            }
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    func supplies(in noticeID: UUID) -> String? {
        notices.first { $0.id == noticeID }?.items(of: .supply).filter { !$0.isDone }.map(\.title).joined(separator: ", ").nilIfEmpty
    }
}

public struct PlannedNotification: Equatable, Sendable {
    public var id: String
    public var title: String
    public var body: String
    public var fireDate: Date
    public var noticeID: UUID?
}

/// 어떤 알림을 언제 보낼지 정한다. iOS는 앱마다 예약 알림을 64개까지만 받으므로 가까운 것부터 고른다.
public struct NotificationPlanner: Sendable {
    public var eveningHour = 20
    public var morningHour = 8
    public var limit = 60
    public var briefingDays = 7

    public init() {}

    public func plan(agenda: Agenda, now: Date, includeBriefing: Bool = true) -> [PlannedNotification] {
        let calendar = agenda.calendar
        func at(_ hour: Int, daysFrom day: Date, _ offset: Int) -> Date? {
            calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: day))
                .flatMap { calendar.date(bySettingHour: hour, minute: 0, second: 0, of: $0) }
        }

        var planned: [PlannedNotification] = []
        for notice in agenda.notices {
            for item in notice.items where !item.isDone && item.kind != .supply {
                guard let date = item.date else { continue }
                let when = KoreanFormat.when(item, calendar: calendar) ?? ""
                var body = "\(notice.title) · \(when)"
                if item.kind == .event, let supplies = agenda.supplies(in: notice.id) { body += "\n준비물: \(supplies)" }
                if let fire = at(eveningHour, daysFrom: date, -1) {
                    planned.append(PlannedNotification(
                        id: "item-\(item.id.uuidString)-eve", title: item.kind == .deadline ? "내일 마감: \(item.title)" : "내일: \(item.title)",
                        body: body, fireDate: fire, noticeID: notice.id))
                }
                if item.kind == .deadline, let fire = at(morningHour, daysFrom: date, 0) {
                    planned.append(PlannedNotification(
                        id: "item-\(item.id.uuidString)-day", title: "오늘 마감: \(item.title)", body: body, fireDate: fire, noticeID: notice.id))
                }
            }
        }
        if includeBriefing {
            for offset in 0..<briefingDays {
                guard let fire = at(morningHour, daysFrom: now, offset), let body = agenda.briefing(for: fire) else { continue }
                planned.append(PlannedNotification(
                    id: "briefing-\(AssistantDate.day(fire, calendar))", title: "오늘 챙길 일", body: body, fireDate: fire, noticeID: nil))
            }
        }
        return Array(planned.filter { $0.fireDate > now }.sorted { $0.fireDate < $1.fireDate }.prefix(limit))
    }
}
