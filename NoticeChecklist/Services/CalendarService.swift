import EventKit
import NoticeCore

/// 휴대폰의 캘린더·미리 알림 앱과 주고받는다. 기기에 추가된 iCloud·Google·네이버 등의 캘린더가 모두 대상이다.
@MainActor
final class CalendarService {
    static let shared = CalendarService()

    enum Failure: LocalizedError {
        case calendarDenied, remindersDenied, noCalendar, noDate

        var errorDescription: String? {
            switch self {
            case .calendarDenied: "캘린더 접근이 꺼져 있어요. 설정 앱에서 전체 접근을 허용해 주세요."
            case .remindersDenied: "미리 알림 접근이 꺼져 있어요. 설정 앱에서 허용해 주세요."
            case .noCalendar: "일정을 저장할 캘린더를 찾지 못했어요."
            case .noDate: "날짜를 먼저 정해 주세요."
            }
        }
    }

    let store = EKEventStore()
    let calendar = KoreanFormat.gregorian()

    var canReadEvents: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    var canUseReminders: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }

    func requestCalendarAccess() async throws {
        guard try await store.requestFullAccessToEvents() else { throw Failure.calendarDenied }
    }

    func requestReminderAccess() async throws {
        guard try await store.requestFullAccessToReminders() else { throw Failure.remindersDenied }
    }

    var targetCalendar: EKCalendar? {
        AppSettings.calendarID.flatMap(store.calendar(withIdentifier:)) ?? store.defaultCalendarForNewEvents
    }

    // MARK: - 읽기

    /// `start`부터 `end` 직전까지의 실제 일정.
    func events(from start: Date, to end: Date) -> [ExternalEvent] {
        guard canReadEvents, start < end else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil)).map { event in
            ExternalEvent(id: event.eventIdentifier ?? UUID().uuidString, title: event.title ?? "제목 없음", start: event.startDate, end: event.endDate,
                          isAllDay: event.isAllDay, calendarName: event.calendar?.title ?? "", location: event.location)
        }
    }

    func agenda(from start: Date, to end: Date) -> Agenda {
        Agenda(notices: NoticeStore.shared.notices, events: events(from: start, to: end), calendar: calendar)
    }

    // MARK: - 캘린더에 쓰기

    /// 항목을 캘린더에 넣거나, 이미 연결돼 있으면 바뀐 내용을 반영한다.
    @discardableResult
    func saveEvent(for item: ChecklistItem, notice title: String?) async throws -> String {
        try await requestCalendarAccess()
        guard let date = item.date else { throw Failure.noDate }
        let event = item.calendarEventID.flatMap(store.event(withIdentifier:)) ?? EKEvent(eventStore: store)
        let isNew = event.calendar == nil
        if isNew {
            guard let target = targetCalendar else { throw Failure.noCalendar }
            event.calendar = target
            event.addAlarm(EKAlarm(relativeOffset: item.kind == .deadline ? -86_400 : -3600))
        }
        event.title = item.kind == .deadline ? "[마감] \(item.title)" : item.title
        event.location = item.location
        event.isAllDay = !item.hasTime
        event.startDate = date
        event.endDate = item.endDate.map { max($0, date) } ?? (item.hasTime ? date.addingTimeInterval(item.kind == .deadline ? 1800 : 3600) : date)
        if isNew, let title { event.notes = "\(title)\n\n\(item.sourceText)" }
        try store.save(event, span: .thisEvent, commit: true)
        return event.eventIdentifier
    }

    func removeEvent(_ id: String) throws {
        guard canReadEvents, let event = store.event(withIdentifier: id) else { return }
        try store.remove(event, span: .thisEvent, commit: true)
    }

    // MARK: - 미리 알림에 쓰기

    @discardableResult
    func saveReminder(for item: ChecklistItem, notice title: String?) async throws -> String {
        try await requestReminderAccess()
        let reminder = item.reminderID.flatMap { store.calendarItem(withIdentifier: $0) as? EKReminder } ?? EKReminder(eventStore: store)
        if reminder.calendar == nil {
            guard let target = store.defaultCalendarForNewReminders() else { throw Failure.noCalendar }
            reminder.calendar = target
            reminder.notes = title
        }
        reminder.title = item.title
        reminder.isCompleted = item.isDone
        if let date = item.date {
            reminder.dueDateComponents = calendar.dateComponents(item.hasTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day], from: date)
            if item.hasTime, reminder.alarms?.isEmpty != false { reminder.addAlarm(EKAlarm(absoluteDate: date)) }
        }
        try store.save(reminder, commit: true)
        return reminder.calendarItemIdentifier
    }

    func removeReminder(_ id: String) throws {
        guard canUseReminders, let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { return }
        try store.remove(reminder, commit: true)
    }

    // MARK: - 연결된 항목 맞추기

    /// 체크하거나 고친 항목을 이미 연결된 일정·미리 알림에 반영한다.
    func push(_ item: ChecklistItem, notice title: String) async throws {
        if item.calendarEventID != nil, canReadEvents, item.date != nil { try await saveEvent(for: item, notice: title) }
        if item.reminderID != nil, canUseReminders { try await saveReminder(for: item, notice: title) }
    }

    /// 캘린더·미리 알림 앱에서 바꾼 시간과 완료 표시를 체크리스트로 가져온다.
    func pullLinkedChanges() {
        for var notice in NoticeStore.shared.notices {
            for index in notice.items.indices {
                if let id = notice.items[index].calendarEventID, canReadEvents {
                    if let event = store.event(withIdentifier: id) {
                        let item = notice.items[index]
                        let start: Date = event.isAllDay ? calendar.startOfDay(for: event.startDate) : event.startDate
                        if item.date != start || item.hasTime == event.isAllDay {
                            notice.items[index].date = start
                            notice.items[index].hasTime = !event.isAllDay
                            notice.items[index].endDate = item.endDate == nil && item.kind == .deadline ? nil : event.endDate
                        }
                    } else {
                        notice.items[index].calendarEventID = nil
                    }
                }
                if let id = notice.items[index].reminderID, canUseReminders {
                    if let reminder = store.calendarItem(withIdentifier: id) as? EKReminder {
                        notice.items[index].isDone = reminder.isCompleted
                    } else {
                        notice.items[index].reminderID = nil
                    }
                }
            }
            NoticeStore.shared.update(notice)
        }
    }
}
